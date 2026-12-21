import Darwin
import Foundation
import Network
import os

struct DiscoveredServer: Identifiable, Equatable, Sendable {
    var id: String { "\(host):\(port)" }
    let host: String
    let port: UInt16
    let format: AudioShareFormat
}

/// Discovers running `mkckr0/audio-share` servers on the local Wi-Fi `/24` subnet by
/// probing TCP connections in bounded parallel waves and verifying `CMD_GET_FORMAT`.
final class LANServerScanner: Sendable {
    func scan(port: UInt16, priorityHost: String? = nil) async -> [DiscoveredServer] {
        guard let localIP = Self.wifiIPv4Address() else { return [] }
        let parts = localIP.split(separator: ".")
        guard parts.count == 4 else { return [] }
        let prefix = "\(parts[0]).\(parts[1]).\(parts[2])"

        var candidates: [String] = []
        if let priority = priorityHost?.trimmingCharacters(in: .whitespacesAndNewlines),
           !priority.isEmpty, priority != localIP {
            candidates.append(priority)
        }
        for lastOctet in 1...254 {
            let ip = "\(prefix).\(lastOctet)"
            if ip != localIP && !candidates.contains(ip) {
                candidates.append(ip)
            }
        }

        var found: [DiscoveredServer] = []
        let batchSize = 32
        var idx = 0

        while idx < candidates.count && !Task.isCancelled {
            let end = min(idx + batchSize, candidates.count)
            let batch = Array(candidates[idx..<end])
            idx = end

            let batchResults = await withTaskGroup(of: DiscoveredServer?.self) { group in
                for ip in batch {
                    group.addTask {
                        await Self.probe(host: ip, port: port)
                    }
                }
                var hits: [DiscoveredServer] = []
                for await item in group {
                    if let item {
                        hits.append(item)
                    }
                }
                return hits
            }
            found.append(contentsOf: batchResults)
        }

        return found.sorted { $0.host < $1.host }
    }

    private static func probe(host: String, port: UInt16) async -> DiscoveredServer? {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { return nil }
        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.noDelay = true
        tcpOptions.connectionTimeout = 1
        let params = NWParameters(tls: nil, tcp: tcpOptions)
        let conn = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: params)
        defer { conn.cancel() }

        let q = DispatchQueue(label: "com.audioshare.probe.\(host)", qos: .utility)

        do {
            try await withThrowingTaskGroup(of: Void.self) { group in
                group.addTask {
                    let once = OSAllocatedUnfairLock(initialState: false)
                    try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                        conn.stateUpdateHandler = { state in
                            let resumeNow = once.withLock { flag -> Bool in
                                guard !flag else { return false }
                                switch state {
                                case .ready, .failed, .cancelled:
                                    flag = true
                                    return true
                                default:
                                    return false
                                }
                            }
                            guard resumeNow else { return }
                            conn.stateUpdateHandler = nil
                            switch state {
                            case .ready: cont.resume()
                            case .failed(let e): cont.resume(throwing: e)
                            case .cancelled: cont.resume(throwing: CancellationError())
                            default: break
                            }
                        }
                        conn.start(queue: q)
                    }
                }
                group.addTask {
                    try await Task.sleep(nanoseconds: 350_000_000)
                    throw CancellationError()
                }
                _ = try await group.next()
                group.cancelAll()
            }

            // Send CMD_GET_FORMAT (1) and validate response
            var cmdLE = AudioShareCommand.getFormat.rawValue.littleEndian
            let req = Data(bytes: &cmdLE, count: 4)
            try await sendData(req, on: conn)

            let respCmd = try await readUInt32LE(on: conn, timeoutNs: 350_000_000)
            guard respCmd == AudioShareCommand.getFormat.rawValue else { return nil }

            let size = Int(try await readUInt32LE(on: conn, timeoutNs: 350_000_000))
            guard size > 0 && size < 1024 else { return nil }

            let protoData = try await readExact(size, on: conn, timeoutNs: 350_000_000)
            let format = try AudioShareFormat.decode(from: protoData)
            return DiscoveredServer(host: host, port: port, format: format)
        } catch {
            return nil
        }
    }

    private static func sendData(_ data: Data, on conn: NWConnection) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            conn.send(content: data, completion: .contentProcessed { err in
                if let err { cont.resume(throwing: err) } else { cont.resume() }
            })
        }
    }

    private static func readExact(_ length: Int, on conn: NWConnection, timeoutNs: UInt64) async throws -> Data {
        try await withThrowingTaskGroup(of: Data.self) { group in
            group.addTask {
                var acc = Data()
                acc.reserveCapacity(length)
                while acc.count < length {
                    let rem = length - acc.count
                    let chunk: Data = try await withCheckedThrowingContinuation { cont in
                        conn.receive(minimumIncompleteLength: 1, maximumLength: rem) { data, _, _, err in
                            if let err {
                                cont.resume(throwing: err)
                            } else if let data, !data.isEmpty {
                                cont.resume(returning: data)
                            } else {
                                cont.resume(throwing: CancellationError())
                            }
                        }
                    }
                    acc.append(chunk)
                }
                return acc
            }
            group.addTask {
                try await Task.sleep(nanoseconds: timeoutNs)
                throw CancellationError()
            }
            guard let result = try await group.next() else { throw CancellationError() }
            group.cancelAll()
            return result
        }
    }

    private static func readUInt32LE(on conn: NWConnection, timeoutNs: UInt64) async throws -> UInt32 {
        let data = try await readExact(4, on: conn, timeoutNs: timeoutNs)
        let bytes = [UInt8](data)
        let b0 = UInt32(bytes[0])
        let b1 = UInt32(bytes[1]) << 8
        let b2 = UInt32(bytes[2]) << 16
        let b3 = UInt32(bytes[3]) << 24
        return b0 | b1 | b2 | b3
    }

    /// Returns the iPhone's current Wi-Fi IPv4 address (`en0`), if connected.
    static func wifiIPv4Address() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }

        var ptr: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let current = ptr {
            let interface = current.pointee
            let addrFamily = interface.ifa_addr.pointee.sa_family
            if addrFamily == UInt8(AF_INET) {
                let name = String(cString: interface.ifa_name)
                if name == "en0" {
                    var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    let result = getnameinfo(
                        interface.ifa_addr,
                        socklen_t(interface.ifa_addr.pointee.sa_len),
                        &hostname,
                        socklen_t(hostname.count),
                        nil,
                        0,
                        NI_NUMERICHOST
                    )
                    if result == 0 {
                        return String(cString: hostname)
                    }
                }
            }
            ptr = interface.ifa_next
        }
        return nil
    }
}
