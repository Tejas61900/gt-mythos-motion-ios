import Foundation
import Network

/// High-throughput HTTP / HTTPS (`CONNECT`) proxy server listening on the iPhone's local Wi-Fi IP
/// and forcing all outbound traffic over iOS Cellular (5G/4G) via `requiredInterfaceType = .cellular`.
///
/// Uses a pipelined credit-based relay (256 KB reads, up to 1 MB in flight per direction per session)
/// to saturate 5G+ links instead of stop-and-wait 64 KB ping-pong.
final class CellularLANProxy: @unchecked Sendable {
    private let poolQueue = DispatchQueue(label: "com.audioshare.cellularproxy.pool", qos: .userInitiated, attributes: .concurrent)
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

    func start(port: UInt16 = 8080, preferredHost: String? = nil) throws {
        stop(silent: true)

        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            throw NSError(domain: "CellularLANProxy", code: -1, userInfo: [
                NSLocalizedDescriptionKey: "Invalid proxy port \(port)."
            ])
        }

        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.noDelay = true
        tcpOptions.enableKeepalive = true
        tcpOptions.keepaliveIdle = 15

        let params = NWParameters(tls: nil, tcp: tcpOptions)
        params.allowLocalEndpointReuse = true
        params.serviceClass = .responsiveData

        let newListener = try NWListener(using: params, on: nwPort)

        newListener.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.lock.lock()
                self._isRunning = true
                self.lock.unlock()
                let ip = LANServerScanner.wifiIPv4Address(preferringHost: preferredHost) ?? "Wi-Fi IP"
                self.onStatusChange?(true, "Listening on \(ip):\(port) → 5G/4G")
            case .failed(let err):
                self.lock.lock()
                let wasRunning = self._isRunning
                self._isRunning = false
                self.lock.unlock()
                if wasRunning || self.listener != nil {
                    self.onStatusChange?(false, "Proxy error: \(err.localizedDescription)")
                }
            case .cancelled:
                self.lock.lock()
                let wasRunning = self._isRunning
                self._isRunning = false
                self.lock.unlock()
                if wasRunning {
                    self.onStatusChange?(false, "Proxy stopped")
                }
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

        newListener.start(queue: poolQueue)
    }

    func stop(silent: Bool = false) {
        lock.lock()
        let wasRunning = _isRunning
        let currentListener = listener
        listener = nil
        let active = Array(sessions.values)
        sessions.removeAll()
        _isRunning = false
        lock.unlock()

        currentListener?.stateUpdateHandler = nil
        currentListener?.cancel()
        for s in active {
            s.cancel()
        }
        if !silent && wasRunning {
            onStatusChange?(false, "Proxy stopped")
        }
    }

    private func handleNewClient(_ clientConn: NWConnection) {
        let id = UUID()
        let sessionQueue = DispatchQueue(label: "com.audioshare.proxy.\(id.uuidString.prefix(8))", qos: .userInitiated, target: poolQueue)
        let session = ProxySession(
            id: id,
            client: clientConn,
            queue: sessionQueue,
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
    private static let readChunkSize = 262_144          // 256 KB
    private static let maxInFlightBytes = 1_048_576     // 1 MB per direction

    let id: UUID
    private let client: NWConnection
    private var remote: NWConnection?
    private let queue: DispatchQueue
    private let onBytes: (Int, Int) -> Void
    private let onClose: (UUID) -> Void

    private var closed = false
    private var headerBuffer = Data()

    // Pipelined flow control (accessed strictly on `queue`)
    private var c2rInFlight = 0
    private var c2rReading = false
    private var c2rEOF = false

    private var r2cInFlight = 0
    private var r2cReading = false
    private var r2cEOF = false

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
                self.cancelOnQueue()
            default:
                break
            }
        }
        client.start(queue: queue)
    }

    func cancel() {
        queue.async { [weak self] in
            self?.cancelOnQueue()
        }
    }

    private func cancelOnQueue() {
        if closed { return }
        closed = true
        let r = remote
        remote = nil

        client.stateUpdateHandler = nil
        client.cancel()
        r?.stateUpdateHandler = nil
        r?.cancel()
        onClose(id)
    }

    private func readRequestHeaders() {
        guard !closed else { return }
        client.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, isComplete, error in
            guard let self, !self.closed else { return }
            if error != nil {
                self.cancelOnQueue()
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
                    self.cancelOnQueue()
                    return
                }
            }
            if isComplete {
                self.cancelOnQueue()
                return
            }
            self.readRequestHeaders()
        }
    }

    private func processRequest(headerData: Data, leftover: Data) {
        guard let headerString = String(data: headerData, encoding: .utf8)
                ?? String(data: headerData, encoding: .isoLatin1) else {
            cancelOnQueue()
            return
        }

        let lines = headerString.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else {
            cancelOnQueue()
            return
        }
        let parts = requestLine.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
        guard parts.count >= 2 else {
            cancelOnQueue()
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
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 15

        let params = NWParameters(tls: nil, tcp: tcp)
        // Force outbound traffic through iPhone's 5G / 4G cellular interface, bypassing slow Wi-Fi router!
        params.requiredInterfaceType = .cellular
        params.serviceClass = .responsiveData
        params.preferNoProxies = true

        let outbound = NWConnection(host: NWEndpoint.Host(host), port: port, using: params)
        if closed {
            outbound.cancel()
            return
        }
        self.remote = outbound

        outbound.stateUpdateHandler = { [weak self] state in
            guard let self, !self.closed else { return }
            switch state {
            case .ready:
                outbound.stateUpdateHandler = { [weak self] laterState in
                    if case .failed = laterState { self?.cancelOnQueue() }
                    if case .cancelled = laterState { self?.cancelOnQueue() }
                }
                if isConnect {
                    let ok = Data("HTTP/1.1 200 Connection Established\r\n\r\n".utf8)
                    self.client.send(content: ok, completion: .contentProcessed { [weak self] err in
                        guard let self, !self.closed else { return }
                        if err != nil {
                            self.cancelOnQueue()
                            return
                        }
                        if !initialPayload.isEmpty {
                            self.sendClientToRemote(initialPayload, isEOF: false)
                        }
                        self.pumpClientToRemoteIfAllowed()
                        self.pumpRemoteToClientIfAllowed()
                    })
                } else {
                    if !initialPayload.isEmpty {
                        self.sendClientToRemote(initialPayload, isEOF: false)
                    }
                    self.pumpClientToRemoteIfAllowed()
                    self.pumpRemoteToClientIfAllowed()
                }
            case .failed:
                self.sendErrorAndClose("HTTP/1.1 502 Bad Gateway\r\n\r\n")
            case .cancelled:
                self.cancelOnQueue()
            default:
                break
            }
        }
        outbound.start(queue: queue)
    }

    // MARK: - Pipelined Client -> Remote (5G Upload)

    private func sendClientToRemote(_ data: Data, isEOF: Bool) {
        guard let remote, !closed else { return }
        let count = data.count
        c2rInFlight += count
        onBytes(0, count)
        remote.send(content: data, completion: .contentProcessed { [weak self] sendErr in
            guard let self, !self.closed else { return }
            self.c2rInFlight -= count
            if sendErr != nil {
                self.cancelOnQueue()
                return
            }
            if isEOF && self.c2rInFlight <= 0 {
                self.c2rEOF = true
                if self.r2cEOF {
                    self.cancelOnQueue()
                }
                return
            }
            self.pumpClientToRemoteIfAllowed()
        })
    }

    private func pumpClientToRemoteIfAllowed() {
        guard !closed, !c2rReading, !c2rEOF, c2rInFlight < Self.maxInFlightBytes else { return }
        c2rReading = true
        client.receive(minimumIncompleteLength: 1, maximumLength: Self.readChunkSize) { [weak self] data, _, isComplete, error in
            guard let self, !self.closed else { return }
            self.c2rReading = false
            if error != nil {
                self.cancelOnQueue()
                return
            }
            if let data, !data.isEmpty {
                self.sendClientToRemote(data, isEOF: isComplete)
                if !isComplete {
                    // Immediately queue next read while this send is in flight (up to 1 MB window)
                    self.pumpClientToRemoteIfAllowed()
                }
            } else if isComplete {
                self.c2rEOF = true
                if self.c2rInFlight <= 0 && self.r2cEOF {
                    self.cancelOnQueue()
                }
            } else {
                self.pumpClientToRemoteIfAllowed()
            }
        }
    }

    // MARK: - Pipelined Remote (5G Download) -> Client (PC over Wi-Fi)

    private func sendRemoteToClient(_ data: Data, isEOF: Bool) {
        guard !closed else { return }
        let count = data.count
        r2cInFlight += count
        onBytes(count, 0)
        client.send(content: data, completion: .contentProcessed { [weak self] sendErr in
            guard let self, !self.closed else { return }
            self.r2cInFlight -= count
            if sendErr != nil {
                self.cancelOnQueue()
                return
            }
            if isEOF && self.r2cInFlight <= 0 {
                self.r2cEOF = true
                self.cancelOnQueue()
                return
            }
            self.pumpRemoteToClientIfAllowed()
        })
    }

    private func pumpRemoteToClientIfAllowed() {
        guard !closed, !r2cReading, !r2cEOF, r2cInFlight < Self.maxInFlightBytes, let remote else { return }
        r2cReading = true
        remote.receive(minimumIncompleteLength: 1, maximumLength: Self.readChunkSize) { [weak self] data, _, isComplete, error in
            guard let self, !self.closed else { return }
            self.r2cReading = false
            if error != nil {
                self.cancelOnQueue()
                return
            }
            if let data, !data.isEmpty {
                self.sendRemoteToClient(data, isEOF: isComplete)
                if !isComplete {
                    // Immediately queue next read while this send is in flight (up to 1 MB window)
                    self.pumpRemoteToClientIfAllowed()
                }
            } else if isComplete {
                self.r2cEOF = true
                if self.r2cInFlight <= 0 {
                    self.cancelOnQueue()
                }
            } else {
                self.pumpRemoteToClientIfAllowed()
            }
        }
    }

    private func sendErrorAndClose(_ response: String) {
        guard !closed else { return }
        let data = Data(response.utf8)
        client.send(content: data, completion: .contentProcessed { [weak self] _ in
            self?.cancelOnQueue()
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
