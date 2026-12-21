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

    /// Returns the iPhone's current Wi-Fi IPv4 address using a non-sending UDP route lookup
    /// (`getsockname` + `inet_ntop`), falling back to scanning active `en*` IPv4 interfaces.
    static func wifiIPv4Address(preferringHost: String? = nil) -> String? {
        let targets = [preferringHost?.trimmingCharacters(in: .whitespacesAndNewlines), "192.168.1.1", "10.0.0.1", "192.168.0.1"]
            .compactMap { $0 }
            .filter { !$0.isEmpty }

        for target in targets {
            if let ip = routeIPv4Address(to: target), isPrivateLANIPv4(ip) {
                return ip
            }
        }

        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }

        var fallback: String?
        var ptr: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let current = ptr {
            let interface = current.pointee
            let flags = Int32(interface.ifa_flags)
            let isUp = (flags & IFF_UP) != 0
            let isLoopback = (flags & IFF_LOOPBACK) != 0
            if isUp && !isLoopback, let addrPtr = interface.ifa_addr, addrPtr.pointee.sa_family == UInt8(AF_INET) {
                let name = String(cString: interface.ifa_name)
                if name.hasPrefix("en") {
                    var sin = addrPtr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee }
                    var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                    if inet_ntop(AF_INET, &sin.sin_addr, &buf, socklen_t(INET_ADDRSTRLEN)) != nil {
                        let ip = String(cString: buf)
                        if isPrivateLANIPv4(ip) {
                            if name == "en0" { return ip }
                            fallback = fallback ?? ip
                        }
                    }
                }
            }
            ptr = interface.ifa_next
        }
        return fallback
    }

    private static func routeIPv4Address(to host: String) -> String? {
        var dest = sockaddr_in()
        dest.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        dest.sin_family = sa_family_t(AF_INET)
        dest.sin_port = UInt16(80).bigEndian
        guard inet_pton(AF_INET, host, &dest.sin_addr) == 1 else { return nil }

        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }

        let connected = withUnsafePointer(to: &dest) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard connected == 0 else { return nil }

        var local = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let got = withUnsafeMutablePointer(to: &local) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(fd, $0, &len)
            }
        }
        guard got == 0 else { return nil }

        var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        guard inet_ntop(AF_INET, &local.sin_addr, &buf, socklen_t(INET_ADDRSTRLEN)) != nil else { return nil }
        return String(cString: buf)
    }

    private static func isPrivateLANIPv4(_ ip: String) -> Bool {
        if ip.hasPrefix("192.168.") || ip.hasPrefix("10.") { return true }
        if ip.hasPrefix("172.") {
            let parts = ip.split(separator: ".")
            if parts.count >= 2, let second = Int(parts[1]), (16...31).contains(second) {
                return true
            }
        }
        return false
    }
}
