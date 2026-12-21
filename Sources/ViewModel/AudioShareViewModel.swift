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

    // 5-Band EQ persistent settings
    @AppStorage("as_eq_enabled") var eqEnabled: Bool = false {
        didSet { audioEngine.setEQEnabled(eqEnabled) }
    }
    @AppStorage("as_eq_b0") var eqBand0: Double = 0.0 { didSet { audioEngine.setEQBand(index: 0, gainDB: Float(eqBand0)) } }
    @AppStorage("as_eq_b1") var eqBand1: Double = 0.0 { didSet { audioEngine.setEQBand(index: 1, gainDB: Float(eqBand1)) } }
    @AppStorage("as_eq_b2") var eqBand2: Double = 0.0 { didSet { audioEngine.setEQBand(index: 2, gainDB: Float(eqBand2)) } }
    @AppStorage("as_eq_b3") var eqBand3: Double = 0.0 { didSet { audioEngine.setEQBand(index: 3, gainDB: Float(eqBand3)) } }
    @AppStorage("as_eq_b4") var eqBand4: Double = 0.0 { didSet { audioEngine.setEQBand(index: 4, gainDB: Float(eqBand4)) } }

    // 5G LAN Proxy persistent port
    @AppStorage("as_proxy_port") var proxyPortText: String = "8080"

    @Published private(set) var state: ConnectionState = .disconnected {
        didSet { updateIdleTimer() }
    }
    @Published private(set) var activeFormat: AudioShareFormat?
    @Published private(set) var statusMessage: String = "Ready to connect"
    @Published private(set) var bufferFillMs: Double = 0
    @Published private(set) var kbps: Double = 0
    @Published private(set) var logs: [LogEntry] = []

    // LAN Discovery state
    @Published private(set) var isScanningLAN: Bool = false
    @Published private(set) var discoveredServers: [DiscoveredServer] = []
    @Published private(set) var scanMessage: String?

    // 5G LAN Proxy state
    @Published private(set) var isProxyRunning: Bool = false {
        didSet { updateIdleTimer() }
    }
    @Published private(set) var proxyStatusText: String = "Off"
    @Published private(set) var localWiFiIP: String = LANServerScanner.wifiIPv4Address() ?? "Unavailable"
    @Published private(set) var proxyActiveConns: Int = 0
    @Published private(set) var proxyTotalMB: Double = 0
    @Published private(set) var proxySpeedMbps: Double = 0

    private let netClient = AudioShareNetClient()
    private let audioEngine = AudioStreamEngine()
    private let lanScanner = LANServerScanner()
    private let cellularProxy = CellularLANProxy()

    private var retryTask: Task<Void, Never>?
    private var statsTask: Task<Void, Never>?
    private var scanTask: Task<Void, Never>?
    private var proxyStatsTask: Task<Void, Never>?

    private let bytesCounter = BytesCounter()

    init() {
        audioEngine.setVolume(Float(volume))
        audioEngine.setBoostDB(Float(boostDB))
        audioEngine.setEQEnabled(eqEnabled)
        audioEngine.setEQGains([Float(eqBand0), Float(eqBand1), Float(eqBand2), Float(eqBand3), Float(eqBand4)])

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

        cellularProxy.onStatusChange = { [weak self] running, msg in
            Task { @MainActor in
                self?.isProxyRunning = running
                self?.proxyStatusText = msg
                self?.appendLog("5G Proxy: \(msg)")
            }
        }
    }

    func toggleProxy() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        if isProxyRunning {
            stopProxy()
        } else {
            startProxy()
        }
    }

    func startProxy() {
        localWiFiIP = LANServerScanner.wifiIPv4Address(preferringHost: host) ?? "Unavailable"
        let port = UInt16(proxyPortText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 8080
        do {
            try cellularProxy.start(port: port, preferredHost: host)
            startProxyStatsTimer()
        } catch {
            proxyStatusText = error.localizedDescription
            appendLog("5G Proxy error: \(error.localizedDescription)")
        }
    }

    func stopProxy() {
        proxyStatsTask?.cancel()
        proxyStatsTask = nil
        cellularProxy.stop()
        isProxyRunning = false
        proxyActiveConns = 0
        proxySpeedMbps = 0
    }

    private func startProxyStatsTimer() {
        proxyStatsTask?.cancel()
        var lastTotal: UInt64 = 0
        proxyStatsTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self, !Task.isCancelled else { return }
                let snap = self.cellularProxy.snapshotBytes()
                let total = snap.inBytes + snap.outBytes
                let delta = total >= lastTotal ? (total - lastTotal) : 0
                lastTotal = total
                self.proxyActiveConns = self.cellularProxy.activeConnectionCount
                self.proxyTotalMB = Double(total) / (1024.0 * 1024.0)
                self.proxySpeedMbps = (Double(delta) * 8.0) / 1_000_000.0
                self.localWiFiIP = LANServerScanner.wifiIPv4Address(preferringHost: self.host) ?? self.localWiFiIP
            }
        }
    }

    func eqBinding(for index: Int) -> Binding<Double> {
        switch index {
        case 0: return Binding(get: { self.eqBand0 }, set: { self.eqBand0 = $0 })
        case 1: return Binding(get: { self.eqBand1 }, set: { self.eqBand1 = $0 })
        case 2: return Binding(get: { self.eqBand2 }, set: { self.eqBand2 = $0 })
        case 3: return Binding(get: { self.eqBand3 }, set: { self.eqBand3 = $0 })
        default: return Binding(get: { self.eqBand4 }, set: { self.eqBand4 = $0 })
        }
    }

    func applyEQPreset(_ preset: EQPreset) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        eqEnabled = true
        eqBand0 = Double(preset.gains[0])
        eqBand1 = Double(preset.gains[1])
        eqBand2 = Double(preset.gains[2])
        eqBand3 = Double(preset.gains[3])
        eqBand4 = Double(preset.gains[4])
    }

    func scanLAN() {
        scanTask?.cancel()
        let port = UInt16(portText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 65530
        isScanningLAN = true
        scanMessage = "Scanning local Wi-Fi on port \(port)…"
        discoveredServers = []
        appendLog("LAN scan started (port \(port))")

        let currentHost = host
        scanTask = Task { [weak self] in
            guard let self else { return }
            let results = await self.lanScanner.scan(port: port, priorityHost: currentHost)
            guard !Task.isCancelled else { return }
            self.discoveredServers = results
            self.isScanningLAN = false
            if results.isEmpty {
                self.scanMessage = "No Audio Share servers found on port \(port)."
                self.appendLog("LAN scan: 0 servers found")
            } else {
                self.scanMessage = "Found \(results.count) server\(results.count == 1 ? "" : "s"). Tap to connect."
                self.appendLog("LAN scan: found \(results.map(\.host).joined(separator: ", "))")
            }
        }
    }

    func selectDiscoveredServer(_ server: DiscoveredServer) {
        host = server.host
        portText = String(server.port)
        start()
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
        UIApplication.shared.isIdleTimerDisabled = keepScreenAwake && (state.isActive || isProxyRunning)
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
