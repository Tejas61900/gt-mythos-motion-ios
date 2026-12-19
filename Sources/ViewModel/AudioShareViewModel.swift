import Foundation
import SwiftUI
import UIKit

struct LogEntry: Identifiable, Equatable {
    let id = UUID()
    let text: String
}

@MainActor
final class AudioShareViewModel: ObservableObject {
    enum ConnectionState: Equatable {
        case disconnected
        case connecting
        case streaming
        case retrying(secondsLeft: Int, reason: String)

        var isActive: Bool {
            switch self {
            case .disconnected: return false
            case .connecting, .streaming, .retrying: return true
            }
        }

        var badgeTitle: String {
            switch self {
            case .disconnected: return "Disconnected"
            case .connecting: return "Connecting…"
            case .streaming: return "Streaming Live"
            case .retrying(let s, _): return "Retrying in \(s)s"
            }
        }
    }

    @AppStorage("as_host") var host: String = "192.168.1.105"
    @AppStorage("as_port") var portText: String = "65530"
    @AppStorage("as_volume") var volume: Double = 1.0 {
        didSet { audioEngine.setVolume(Float(volume)) }
    }
    @AppStorage("as_boost_db") var boostDB: Double = 0.0 {
        didSet { audioEngine.setBoostDB(Float(boostDB)) }
    }
    @AppStorage("as_buffer_ms") var targetBufferMs: Double = 40.0 {
        didSet { audioEngine.setTargetBuffer(ms: targetBufferMs) }
    }
    @AppStorage("as_auto_reconnect") var autoReconnect: Bool = true
    @AppStorage("as_keep_awake") var keepScreenAwake: Bool = false {
        didSet { updateIdleTimer() }
    }

    @Published private(set) var state: ConnectionState = .disconnected {
        didSet { updateIdleTimer() }
    }
    @Published private(set) var activeFormat: AudioShareFormat?
    @Published private(set) var statusMessage: String = "Ready to connect"
    @Published private(set) var bufferFillMs: Double = 0
    @Published private(set) var kbps: Double = 0
    @Published private(set) var logs: [LogEntry] = []

    private let netClient = AudioShareNetClient()
    private let audioEngine = AudioStreamEngine()
    private var retryTask: Task<Void, Never>?
    private var statsTask: Task<Void, Never>?

    private let bytesCounter = BytesCounter()

    init() {
        audioEngine.setVolume(Float(volume))
        audioEngine.setBoostDB(Float(boostDB))

        audioEngine.onRemotePlayPause = { [weak self] in
            Task { @MainActor in self?.togglePlayback() }
        }
        audioEngine.onRemoteStop = { [weak self] in
            Task { @MainActor in self?.stop() }
        }
        audioEngine.onInterruptionEnded = { [weak self] in
            Task { @MainActor in
                guard let self, self.state == .streaming else { return }
                self.start()
            }
        }
    }

    func togglePlayback() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        if state.isActive {
            stop()
        } else {
            start()
        }
    }

    func start() {
        let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedHost.isEmpty, let port = UInt16(portText.trimmingCharacters(in: .whitespacesAndNewlines)), port > 0 else {
            statusMessage = "Enter a valid IP address and port (1–65535)."
            appendLog(statusMessage)
            return
        }

        retryTask?.cancel()
        retryTask = nil
        state = .connecting
        statusMessage = "Connecting to \(trimmedHost):\(port)…"
        appendLog(statusMessage)

        let targetMs = targetBufferMs
        let hostLabel = "\(trimmedHost):\(port)"

        netClient.start(
            host: trimmedHost,
            port: port,
            callbacks: .init(
                onLog: { [weak self] msg in
                    Task { @MainActor in
                        self?.statusMessage = msg
                        self?.appendLog(msg)
                    }
                },
                onAudioFormat: { [weak self] fmt in
                    guard let self else { return }
                    try self.audioEngine.configureAndStart(format: fmt, targetBufferMs: targetMs, hostLabel: hostLabel)
                    Task { @MainActor in
                        self.activeFormat = fmt
                    }
                },
                onPlaybackStarted: { [weak self] _ in
                    Task { @MainActor in
                        self?.state = .streaming
                        self?.statusMessage = "Streaming from \(hostLabel)"
                        self?.startStatsTimer()
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                    }
                },
                onAudioData: { [weak self] data in
                    guard let self else { return }
                    self.audioEngine.enqueue(pcmData: data)
                    self.bytesCounter.add(data.count)
                },
                onError: { [weak self] error in
                    Task { @MainActor in
                        self?.handleConnectionError(error)
                    }
                }
            )
        )
    }

    func stop() {
        retryTask?.cancel()
        retryTask = nil
        statsTask?.cancel()
        statsTask = nil
        netClient.stop()
        audioEngine.stop()
        state = .disconnected
        activeFormat = nil
        bufferFillMs = 0
        kbps = 0
        statusMessage = "Stopped"
        appendLog("Stopped")
    }

    private func updateIdleTimer() {
        UIApplication.shared.isIdleTimerDisabled = keepScreenAwake && state.isActive
    }

    private func handleConnectionError(_ error: Error) {
        statsTask?.cancel()
        statsTask = nil
        netClient.stop()
        audioEngine.stop()
        activeFormat = nil
        bufferFillMs = 0
        kbps = 0

        let reason = error.localizedDescription
        appendLog("Error: \(reason)")

        guard autoReconnect else {
            state = .disconnected
            statusMessage = reason
            return
        }

        retryTask?.cancel()
        retryTask = Task { [weak self] in
            guard let self else { return }
            for sec in stride(from: 3, through: 1, by: -1) {
                guard !Task.isCancelled else { return }
                self.state = .retrying(secondsLeft: sec, reason: reason)
                self.statusMessage = "\(reason) — retrying in \(sec)s"
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
            guard !Task.isCancelled else { return }
            self.start()
        }
    }

    private func startStatsTimer() {
        statsTask?.cancel()
        _ = bytesCounter.takeBytes()
        statsTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard let self, !Task.isCancelled else { return }
                let bytes = self.bytesCounter.takeBytes()
                self.kbps = (Double(bytes) * 8.0 / 1000.0) * 2.0
                self.bufferFillMs = self.audioEngine.bufferedMilliseconds
            }
        }
    }

    private func appendLog(_ text: String) {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss"
        logs.insert(LogEntry(text: "[\(df.string(from: Date()))] \(text)"), at: 0)
        if logs.count > 40 {
            logs.removeLast(logs.count - 40)
        }
    }
}

private final class BytesCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var total: Int = 0

    func add(_ n: Int) {
        lock.lock()
        total += n
        lock.unlock()
    }

    func takeBytes() -> Int {
        lock.lock()
        let v = total
        total = 0
        lock.unlock()
        return v
    }
}
