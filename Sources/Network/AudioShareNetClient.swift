import Foundation
import Network
import os

/// Protocol-compatible TCP + UDP client for `mkckr0/audio-share` (`AudioShareServer.exe` & `as-cmd`).
///
/// Wire handshake:
/// 1. TCP connect (TCP_NODELAY) to `host:port`
/// 2. Send `CMD_GET_FORMAT` (uint32 LE = 1) -> Read `CMD_GET_FORMAT`, `uint32 LE size`, `size` bytes proto3 `AudioFormat`
/// 3. Send `CMD_START_PLAY` (uint32 LE = 2) -> Read `CMD_START_PLAY`, `int32 LE peerId`
/// 4. Open UDP to `host:port`, send `int32 LE peerId` -> Receive raw PCM datagrams
/// 5. Echo `CMD_HEARTBEAT` (uint32 LE = 3) over TCP; timeout if silent > 6.5s
final class AudioShareNetClient: @unchecked Sendable {
    enum ClientError: LocalizedError {
        case invalidEndpoint
        case connectionTimeout
        case unexpectedCommand(UInt32)
        case invalidPeerId(Int32)
        case heartbeatTimeout
        case connectionClosed

        var errorDescription: String? {
            switch self {
            case .invalidEndpoint: return "Invalid host or port."
            case .connectionTimeout: return "Connection timed out. Check IP, Wi-Fi, and Windows Firewall."
            case .unexpectedCommand(let c): return "Unexpected server command: \(c)."
            case .invalidPeerId(let id): return "Server returned invalid session ID: \(id)."
            case .heartbeatTimeout: return "Connection lost (heartbeat timeout)."
            case .connectionClosed: return "Server closed the connection."
            }
        }
    }

    struct Callbacks: Sendable {
        let onLog: @Sendable (String) -> Void
        let onAudioFormat: @Sendable (AudioShareFormat) throws -> Void
        let onPlaybackStarted: @Sendable (Int32) -> Void
        let onAudioData: @Sendable (Data) -> Void
        let onError: @Sendable (Error) -> Void
    }

    private let queue = DispatchQueue(label: "com.audioshare.netclient", qos: .userInteractive)
    private var tcpConnection: NWConnection?
    private var udpConnection: NWConnection?
    private var mainTask: Task<Void, Never>?
    private var isStopped = false

    func start(host: String, port: UInt16, callbacks: Callbacks) {
        stop()
        isStopped = false

        mainTask = Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            do {
                try await self.runSession(host: host, port: port, callbacks: callbacks)
            } catch is CancellationError {
                return
            } catch {
                if !self.isStopped {
                    callbacks.onError(error)
                }
            }
        }
    }

    func stop() {
        isStopped = true
        mainTask?.cancel()
        mainTask = nil
        tcpConnection?.cancel()
        tcpConnection = nil
        udpConnection?.cancel()
        udpConnection = nil
    }

    private func runSession(host: String, port: UInt16, callbacks: Callbacks) async throws {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            throw ClientError.invalidEndpoint
        }
        let nwHost = NWEndpoint.Host(host)

        callbacks.onLog("Connecting to \(host):\(port)…")

        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.noDelay = true
        tcpOptions.connectionTimeout = 4
        let tcpParams = NWParameters(tls: nil, tcp: tcpOptions)

        let tcp = NWConnection(host: nwHost, port: nwPort, using: tcpParams)
        self.tcpConnection = tcp
        try await waitUntilReady(connection: tcp, timeoutSeconds: 4.0)
        callbacks.onLog("TCP connected")

        // 1. CMD_GET_FORMAT
        try await sendUInt32LE(AudioShareCommand.getFormat.rawValue, on: tcp)
        let formatCmd = try await readUInt32LE(on: tcp)
        guard formatCmd == AudioShareCommand.getFormat.rawValue else {
            throw ClientError.unexpectedCommand(formatCmd)
        }
        let protoSize = Int(try await readUInt32LE(on: tcp))
        guard protoSize > 0 && protoSize < 4096 else {
            throw ClientError.connectionClosed
        }
        let protoBytes = try await readExact(protoSize, on: tcp)
        let format = try AudioShareFormat.decode(from: protoBytes)
        callbacks.onLog("Format: \(format.summaryText)")
        try callbacks.onAudioFormat(format)

        // 2. CMD_START_PLAY
        try await sendUInt32LE(AudioShareCommand.startPlay.rawValue, on: tcp)
        let playCmd = try await readUInt32LE(on: tcp)
        guard playCmd == AudioShareCommand.startPlay.rawValue else {
            throw ClientError.unexpectedCommand(playCmd)
        }
        let peerId = Int32(bitPattern: try await readUInt32LE(on: tcp))
        guard peerId > 0 else {
            throw ClientError.invalidPeerId(peerId)
        }
        callbacks.onLog("Session started (ID \(peerId))")
        callbacks.onPlaybackStarted(peerId)

        // 3. Open UDP and register peerId
        let udp = NWConnection(host: nwHost, port: nwPort, using: .udp)
        self.udpConnection = udp
        try await waitUntilReady(connection: udp, timeoutSeconds: 3.0)

        var idLE = peerId.littleEndian
        let idPacket = Data(bytes: &idLE, count: MemoryLayout<Int32>.size)
        try await sendDatagram(idPacket, on: udp)

        // Re-send registration packet once after 150ms in case the first UDP packet dropped on Wi-Fi
        Task.detached { [weak self] in
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard let self, !self.isStopped else { return }
            try? await self.sendDatagram(idPacket, on: udp)
        }

        // 4. Run TCP heartbeat + UDP audio receive concurrently
        let lastHeartbeat = HeartbeatTracker()

        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                while !Task.isCancelled {
                    try await Task.sleep(nanoseconds: 2_000_000_000)
                    if await lastHeartbeat.secondsSinceLastTick() > 6.5 {
                        throw ClientError.heartbeatTimeout
                    }
                }
            }

            group.addTask { [weak self] in
                guard let self else { return }
                while !Task.isCancelled {
                    let cmd = try await self.readUInt32LE(on: tcp)
                    if cmd == AudioShareCommand.heartbeat.rawValue {
                        await lastHeartbeat.touch()
                        try await self.sendUInt32LE(AudioShareCommand.heartbeat.rawValue, on: tcp)
                    }
                }
            }

            group.addTask { [weak self] in
                guard let self else { return }
                while !Task.isCancelled {
                    let data = try await self.receiveDatagram(on: udp)
                    if !data.isEmpty {
                        callbacks.onAudioData(data)
                    }
                }
            }

            _ = try await group.next()
            group.cancelAll()
        }
    }

    // MARK: - NWConnection Async Helpers

    private func waitUntilReady(connection: NWConnection, timeoutSeconds: Double) async throws {
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask { [queue] in
                let once = OSAllocatedUnfairLock(initialState: false)
                try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                    connection.stateUpdateHandler = { state in
                        let shouldResume = once.withLock { flag -> Bool in
                            guard !flag else { return false }
                            switch state {
                            case .ready, .failed, .cancelled:
                                flag = true
                                return true
                            default:
                                return false
                            }
                        }
                        guard shouldResume else { return }
                        connection.stateUpdateHandler = nil
                        switch state {
                        case .ready:
                            cont.resume()
                        case .failed(let err):
                            cont.resume(throwing: err)
                        case .cancelled:
                            cont.resume(throwing: CancellationError())
                        default:
                            break
                        }
                    }
                    connection.start(queue: queue)
                }
            }

            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(timeoutSeconds * 1_000_000_000))
                throw ClientError.connectionTimeout
            }

            _ = try await group.next()
            group.cancelAll()
        }
    }

    private func sendUInt32LE(_ value: UInt32, on connection: NWConnection) async throws {
        var le = value.littleEndian
        let data = Data(bytes: &le, count: 4)
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { err in
                if let err {
                    cont.resume(throwing: err)
                } else {
                    cont.resume()
                }
            })
        }
    }

    private func readExact(_ length: Int, on connection: NWConnection) async throws -> Data {
        var accumulated = Data()
        accumulated.reserveCapacity(length)

        while accumulated.count < length {
            let remaining = length - accumulated.count
            let chunk: Data = try await withCheckedThrowingContinuation { cont in
                connection.receive(minimumIncompleteLength: 1, maximumLength: remaining) { data, _, _, error in
                    if let error {
                        cont.resume(throwing: error)
                    } else if let data, !data.isEmpty {
                        cont.resume(returning: data)
                    } else {
                        cont.resume(throwing: ClientError.connectionClosed)
                    }
                }
            }
            accumulated.append(chunk)
        }
        return accumulated
    }

    private func readUInt32LE(on connection: NWConnection) async throws -> UInt32 {
        let data = try await readExact(4, on: connection)
        let bytes = [UInt8](data)
        let b0 = UInt32(bytes[0])
        let b1 = UInt32(bytes[1]) << 8
        let b2 = UInt32(bytes[2]) << 16
        let b3 = UInt32(bytes[3]) << 24
        return b0 | b1 | b2 | b3
    }

    private func sendDatagram(_ data: Data, on connection: NWConnection) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { err in
                if let err {
                    cont.resume(throwing: err)
                } else {
                    cont.resume()
                }
            })
        }
    }

    private func receiveDatagram(on connection: NWConnection) async throws -> Data {
        try await withCheckedThrowingContinuation { cont in
            connection.receiveMessage { data, _, _, error in
                if let error {
                    cont.resume(throwing: error)
                } else if let data {
                    cont.resume(returning: data)
                } else {
                    cont.resume(returning: Data())
                }
            }
        }
    }
}

private actor HeartbeatTracker {
    private var lastTick = Date()

    func touch() {
        lastTick = Date()
    }

    func secondsSinceLastTick() -> TimeInterval {
        Date().timeIntervalSince(lastTick)
    }
}
