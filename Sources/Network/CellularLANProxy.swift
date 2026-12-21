import Foundation
import Network

/// Lightweight HTTP / HTTPS (`CONNECT`) proxy server listening on the iPhone's local Wi-Fi IP
/// and forcing all outbound traffic over iOS Cellular (5G/4G) via `requiredInterfaceType = .cellular`.
final class CellularLANProxy: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.audioshare.cellularproxy", qos: .userInitiated, attributes: .concurrent)
    private let lock = NSLock()
    private var listener: NWListener?
    private var sessions: [UUID: ProxySession] = [:]

    private var _bytesIn: UInt64 = 0
    private var _bytesOut: UInt64 = 0
    private var _isRunning = false

    var onStatusChange: (@Sendable (Bool, String) -> Void)?

    var isRunning: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _isRunning
    }

    var activeConnectionCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return sessions.count
    }

    func snapshotBytes() -> (inBytes: UInt64, outBytes: UInt64) {
        lock.lock()
        defer { lock.unlock() }
        return (_bytesIn, _bytesOut)
    }

    func start(port: UInt16 = 8080) throws {
        stop()

        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            throw NSError(domain: "CellularLANProxy", code: -1, userInfo: [
                NSLocalizedDescriptionKey: "Invalid proxy port \(port)."
            ])
        }

        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.noDelay = true
        let params = NWParameters(tls: nil, tcp: tcpOptions)
        params.allowLocalEndpointReuse = true

        let newListener = try NWListener(using: params, on: nwPort)

        newListener.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.lock.lock()
                self._isRunning = true
                self.lock.unlock()
                let ip = LANServerScanner.wifiIPv4Address() ?? "Wi-Fi IP"
                self.onStatusChange?(true, "Listening on \(ip):\(port) → 5G/4G")
            case .failed(let err):
                self.lock.lock()
                self._isRunning = false
                self.lock.unlock()
                self.onStatusChange?(false, "Proxy error: \(err.localizedDescription)")
            case .cancelled:
                self.lock.lock()
                self._isRunning = false
                self.lock.unlock()
                self.onStatusChange?(false, "Proxy stopped")
            default:
                break
            }
        }

        newListener.newConnectionHandler = { [weak self] clientConn in
            self?.handleNewClient(clientConn)
        }

        lock.lock()
        listener = newListener
        _bytesIn = 0
        _bytesOut = 0
        lock.unlock()

        newListener.start(queue: queue)
    }

    func stop() {
        lock.lock()
        let currentListener = listener
        listener = nil
        let active = Array(sessions.values)
        sessions.removeAll()
        _isRunning = false
        lock.unlock()

        currentListener?.cancel()
        for s in active {
            s.cancel()
        }
        onStatusChange?(false, "Proxy stopped")
    }

    private func handleNewClient(_ clientConn: NWConnection) {
        let id = UUID()
        let session = ProxySession(
            id: id,
            client: clientConn,
            queue: queue,
            onBytes: { [weak self] inCount, outCount in
                guard let self else { return }
                self.lock.lock()
                self._bytesIn &+= UInt64(inCount)
                self._bytesOut &+= UInt64(outCount)
                self.lock.unlock()
            },
            onClose: { [weak self] closedId in
                guard let self else { return }
                self.lock.lock()
                self.sessions.removeValue(forKey: closedId)
                self.lock.unlock()
            }
        )

        lock.lock()
        sessions[id] = session
        lock.unlock()

        session.start()
    }
}

private final class ProxySession: @unchecked Sendable {
    let id: UUID
    private let client: NWConnection
    private var remote: NWConnection?
    private let queue: DispatchQueue
    private let onBytes: (Int, Int) -> Void
    private let onClose: (UUID) -> Void

    private let lock = NSLock()
    private var closed = false
    private var headerBuffer = Data()

    init(
        id: UUID,
        client: NWConnection,
        queue: DispatchQueue,
        onBytes: @escaping (Int, Int) -> Void,
        onClose: @escaping (UUID) -> Void
    ) {
        self.id = id
        self.client = client
        self.queue = queue
        self.onBytes = onBytes
        self.onClose = onClose
    }

    func start() {
        client.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.readRequestHeaders()
            case .failed, .cancelled:
                self.cancel()
            default:
                break
            }
        }
        client.start(queue: queue)
    }

    func cancel() {
        lock.lock()
        if closed {
            lock.unlock()
            return
        }
        closed = true
        let r = remote
        remote = nil
        lock.unlock()

        client.stateUpdateHandler = nil
        client.cancel()
        r?.stateUpdateHandler = nil
        r?.cancel()
        onClose(id)
    }

    private func readRequestHeaders() {
        client.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if error != nil {
                self.cancel()
                return
            }
            if let data, !data.isEmpty {
                self.headerBuffer.append(data)
                if let range = self.headerBuffer.range(of: Data([13, 10, 13, 10])) {
                    let headerData = self.headerBuffer.subdata(in: self.headerBuffer.startIndex..<range.upperBound)
                    let leftover = self.headerBuffer.subdata(in: range.upperBound..<self.headerBuffer.endIndex)
                    self.headerBuffer.removeAll(keepingCapacity: false)
                    self.processRequest(headerData: headerData, leftover: leftover)
                    return
                }
                if self.headerBuffer.count > 65536 {
                    self.cancel()
                    return
                }
            }
            if isComplete {
                self.cancel()
                return
            }
            self.readRequestHeaders()
        }
    }

    private func processRequest(headerData: Data, leftover: Data) {
        guard let headerString = String(data: headerData, encoding: .utf8)
                ?? String(data: headerData, encoding: .isoLatin1) else {
            cancel()
            return
        }

        let lines = headerString.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else {
            cancel()
            return
        }
        let parts = requestLine.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
        guard parts.count >= 2 else {
            cancel()
            return
        }

        let method = String(parts[0]).uppercased()
        let target = String(parts[1])
        let version = parts.count >= 3 ? String(parts[2]) : "HTTP/1.1"

        if method == "CONNECT" {
            let (host, port) = Self.parseHostPort(target, defaultPort: 443)
            guard !host.isEmpty, let nwPort = NWEndpoint.Port(rawValue: port) else {
                sendErrorAndClose("HTTP/1.1 400 Bad Request\r\n\r\n")
                return
            }
            connectCellular(host: host, port: nwPort, isConnect: true, initialPayload: leftover)
        } else {
            // Standard HTTP proxy request
            guard let (host, port, rewrittenHeader) = Self.rewriteHTTPRequest(
                method: method,
                target: target,
                version: version,
                lines: lines
            ), let nwPort = NWEndpoint.Port(rawValue: port) else {
                sendErrorAndClose("HTTP/1.1 400 Bad Request\r\n\r\n")
                return
            }
            var payload = Data(rewrittenHeader.utf8)
            if !leftover.isEmpty {
                payload.append(leftover)
            }
            connectCellular(host: host, port: nwPort, isConnect: false, initialPayload: payload)
        }
    }

    private func connectCellular(host: String, port: NWEndpoint.Port, isConnect: Bool, initialPayload: Data) {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionTimeout = 10

        let params = NWParameters(tls: nil, tcp: tcp)
        // Force outbound traffic through iPhone's 5G / 4G cellular interface, bypassing slow Wi-Fi router!
        params.requiredInterfaceType = .cellular

        let outbound = NWConnection(host: NWEndpoint.Host(host), port: port, using: params)
        lock.lock()
        if closed {
            lock.unlock()
            outbound.cancel()
            return
        }
        self.remote = outbound
        lock.unlock()

        outbound.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                outbound.stateUpdateHandler = { [weak self] laterState in
                    if case .failed = laterState { self?.cancel() }
                    if case .cancelled = laterState { self?.cancel() }
                }
                if isConnect {
                    let ok = Data("HTTP/1.1 200 Connection Established\r\n\r\n".utf8)
                    self.client.send(content: ok, completion: .contentProcessed { [weak self] err in
                        guard let self else { return }
                        if err != nil {
                            self.cancel()
                            return
                        }
                        if !initialPayload.isEmpty {
                            self.sendToRemote(initialPayload, thenStartClientRead: true)
                        } else {
                            self.pumpClientToRemote()
                        }
                        self.pumpRemoteToClient()
                    })
                } else {
                    self.sendToRemote(initialPayload, thenStartClientRead: true)
                    self.pumpRemoteToClient()
                }
            case .failed:
                self.sendErrorAndClose("HTTP/1.1 502 Bad Gateway\r\n\r\n")
            case .cancelled:
                self.cancel()
            default:
                break
            }
        }
        outbound.start(queue: queue)
    }

    private func sendToRemote(_ data: Data, thenStartClientRead: Bool) {
        guard let remote else {
            cancel()
            return
        }
        onBytes(0, data.count)
        remote.send(content: data, completion: .contentProcessed { [weak self] err in
            guard let self else { return }
            if err != nil {
                self.cancel()
                return
            }
            if thenStartClientRead {
                self.pumpClientToRemote()
            }
        })
    }

    private func pumpClientToRemote() {
        client.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if error != nil {
                self.cancel()
                return
            }
            if let data, !data.isEmpty {
                guard let remote = self.remote else {
                    self.cancel()
                    return
                }
                self.onBytes(0, data.count)
                remote.send(content: data, completion: .contentProcessed { [weak self] sendErr in
                    guard let self else { return }
                    if sendErr != nil || isComplete {
                        self.cancel()
                    } else {
                        self.pumpClientToRemote()
                    }
                })
            } else if isComplete {
                self.cancel()
            } else {
                self.pumpClientToRemote()
            }
        }
    }

    private func pumpRemoteToClient() {
        guard let remote else {
            cancel()
            return
        }
        remote.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if error != nil {
                self.cancel()
                return
            }
            if let data, !data.isEmpty {
                self.onBytes(data.count, 0)
                self.client.send(content: data, completion: .contentProcessed { [weak self] sendErr in
                    guard let self else { return }
                    if sendErr != nil || isComplete {
                        self.cancel()
                    } else {
                        self.pumpRemoteToClient()
                    }
                })
            } else if isComplete {
                self.cancel()
            } else {
                self.pumpRemoteToClient()
            }
        }
    }

    private func sendErrorAndClose(_ response: String) {
        let data = Data(response.utf8)
        client.send(content: data, completion: .contentProcessed { [weak self] _ in
            self?.cancel()
        })
    }

    private static func parseHostPort(_ authority: String, defaultPort: UInt16) -> (String, UInt16) {
        if authority.hasPrefix("[") {
            if let closeBracket = authority.firstIndex(of: "]") {
                let host = String(authority[authority.index(after: authority.startIndex)..<closeBracket])
                let after = authority.index(after: closeBracket)
                if after < authority.endIndex, authority[after] == ":" {
                    let portStr = String(authority[authority.index(after: after)...])
                    return (host, UInt16(portStr) ?? defaultPort)
                }
                return (host, defaultPort)
            }
        }
        if let colon = authority.lastIndex(of: ":") {
            let host = String(authority[..<colon])
            let portStr = String(authority[authority.index(after: colon)...])
            if let port = UInt16(portStr) {
                return (host, port)
            }
        }
        return (authority, defaultPort)
    }

    private static func rewriteHTTPRequest(
        method: String,
        target: String,
        version: String,
        lines: [String]
    ) -> (host: String, port: UInt16, rewritten: String)? {
        var host = ""
        var port: UInt16 = 80
        var path = target

        if target.lowercased().hasPrefix("http://"), let url = URL(string: target), let urlHost = url.host {
            host = urlHost
            port = UInt16(url.port ?? 80)
            var p = url.path.isEmpty ? "/" : url.path
            if let query = url.query {
                p += "?\(query)"
            }
            path = p
        } else {
            for line in lines.dropFirst() {
                if line.lowercased().hasPrefix("host:") {
                    let val = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                    let parsed = parseHostPort(val, defaultPort: 80)
                    host = parsed.0
                    port = parsed.1
                    break
                }
            }
        }

        guard !host.isEmpty else { return nil }

        var outLines: [String] = ["\(method) \(path) \(version)"]
        for line in lines.dropFirst() {
            if line.isEmpty { break }
            let lower = line.lowercased()
            if lower.hasPrefix("proxy-connection:") || lower.hasPrefix("proxy-authorization:") {
                continue
            }
            outLines.append(line)
        }
        outLines.append("")
        outLines.append("")
        return (host, port, outLines.joined(separator: "\r\n"))
    }
}
