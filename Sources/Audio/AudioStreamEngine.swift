import AVFoundation
import MediaPlayer
import os

struct EQPreset: Identifiable, Equatable {
    let id: String
    let name: String
    let gains: [Float] // 5 bands: 60Hz, 230Hz, 910Hz, 3.6kHz, 14kHz

    static let all: [EQPreset] = [
        EQPreset(id: "flat", name: "Flat", gains: [0, 0, 0, 0, 0]),
        EQPreset(id: "bass", name: "Bass", gains: [6, 3, 0, 0, 1]),
        EQPreset(id: "vocal", name: "Vocal", gains: [-2, -1, 4, 5, 2]),
        EQPreset(id: "cinema", name: "Cinema", gains: [4, 2, 0, 3, 4]),
        EQPreset(id: "treble", name: "Treble", gains: [0, 0, 1, 4, 6])
    ]
}

/// Manages iOS `AVAudioSession` (background audio), `AVAudioEngine` + `AVAudioSourceNode`,
/// 5-Band `AVAudioUnitEQ`, route changes, and Lock Screen / Control Center Now Playing controls.
final class AudioStreamEngine: @unchecked Sendable {
    static let eqFrequencies: [Float] = [60, 230, 910, 3600, 14000]
    static let eqLabels: [String] = ["60Hz", "230Hz", "910Hz", "3.6k", "14k"]

    private let engine = AVAudioEngine()
    private let preEQMixer = AVAudioMixerNode()
    private let eqNode = AVAudioUnitEQ(numberOfBands: 5)
    private var isEQAttached = false

    private var sourceNode: AVAudioSourceNode?
    private var ringBuffer: PCMRingBuffer?
    private var currentFormat: AudioShareFormat?

    private let gainLock = OSAllocatedUnfairLock()
    private var _volume: Float = 1.0
    private var _boostDB: Float = 0.0
    private var _eqEnabled: Bool = false
    private var _eqGains: [Float] = [0, 0, 0, 0, 0]

    var onRemotePlayPause: (() -> Void)?
    var onRemoteStop: (() -> Void)?
    var onInterruptionEnded: (() -> Void)?

    private var interruptionObserver: NSObjectProtocol?
    private var routeChangeObserver: NSObjectProtocol?

    init() {
        configureEQBands()
        setupRemoteCommands()
        observeSessionNotifications()
    }

    deinit {
        if let obs = interruptionObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        if let obs = routeChangeObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        stop()
    }

    var bufferedMilliseconds: Double {
        ringBuffer?.bufferedMilliseconds ?? 0
    }

    func setVolume(_ volume: Float) {
        gainLock.withLock { _volume = max(0, min(volume, 1.0)) }
    }

    func setBoostDB(_ db: Float) {
        gainLock.withLock { _boostDB = max(0, min(db, 18.0)) }
    }

    func setTargetBuffer(ms: Double) {
        ringBuffer?.updateTargetBuffer(ms: ms)
    }

    func setEQEnabled(_ enabled: Bool) {
        gainLock.withLock { _eqEnabled = enabled }
        eqNode.bypass = !enabled
    }

    func setEQBand(index: Int, gainDB: Float) {
        guard index >= 0 && index < eqNode.bands.count else { return }
        let clamped = max(-12.0, min(gainDB, 12.0))
        gainLock.withLock { _eqGains[index] = clamped }
        eqNode.bands[index].gain = clamped
    }

    func setEQGains(_ gains: [Float]) {
        for i in 0..<min(gains.count, eqNode.bands.count) {
            setEQBand(index: i, gainDB: gains[i])
        }
    }

    private func configureEQBands() {
        for (i, freq) in Self.eqFrequencies.enumerated() {
            let band = eqNode.bands[i]
            if i == 0 {
                band.filterType = .lowShelf
            } else if i == Self.eqFrequencies.count - 1 {
                band.filterType = .highShelf
            } else {
                band.filterType = .parametric
            }
            band.frequency = freq
            band.bandwidth = 1.0
            band.gain = 0.0
            band.bypass = false
        }
        eqNode.bypass = true
    }

    func configureAndStart(format: AudioShareFormat, targetBufferMs: Double, hostLabel: String) throws {
        stop()

        // NOTE: With `.playback`, iOS natively routes to Bluetooth A2DP (AirPods) and AirPlay.
        // Passing `.allowBluetooth` or `.allowAirPlay` with `.playback` throws OSStatus -50 (paramErr).
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .default, options: [])
        try? session.setPreferredIOBufferDuration(0.010)
        try session.setActive(true)

        let outChannels = max(1, min(format.channels, 2))
        let buffer = PCMRingBuffer(sampleRate: format.sampleRate, outputChannels: outChannels, targetBufferMs: targetBufferMs)
        self.ringBuffer = buffer
        self.currentFormat = format

        guard let streamFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: Double(format.sampleRate),
            channels: AVAudioChannelCount(outChannels),
            interleaved: false
        ) else {
            throw NSError(domain: "AudioStreamEngine", code: -1, userInfo: [
                NSLocalizedDescriptionKey: "Could not initialize AVAudioFormat for \(format.summaryText)."
            ])
        }

        let node = AVAudioSourceNode(format: streamFormat) { [weak self] _, _, frameCount, audioBufferList -> OSStatus in
            guard let self, let rb = self.ringBuffer else { return noErr }
            let ablPointer = UnsafeMutableAudioBufferListPointer(audioBufferList)
            var channelPtrs: [UnsafeMutablePointer<Float>] = []
            channelPtrs.reserveCapacity(outChannels)
            for idx in 0..<min(outChannels, ablPointer.count) {
                if let ptr = ablPointer[idx].mData?.assumingMemoryBound(to: Float.self) {
                    channelPtrs.append(ptr)
                }
            }
            guard channelPtrs.count == outChannels else { return noErr }

            let (vol, boost) = self.gainLock.withLock { (self._volume, self._boostDB) }
            let linearBoost = powf(10.0, boost / 20.0)
            let totalGain = vol * linearBoost
            rb.dequeue(into: channelPtrs, frameCount: Int(frameCount), gain: totalGain, softClip: boost > 0.1)
            return noErr
        }

        self.sourceNode = node
        engine.attach(node)

        if !isEQAttached {
            engine.attach(preEQMixer)
            engine.attach(eqNode)
            isEQAttached = true
        }

        // Apply saved EQ state
        let (eqOn, savedGains) = gainLock.withLock { (_eqEnabled, _eqGains) }
        eqNode.bypass = !eqOn
        for i in 0..<min(savedGains.count, eqNode.bands.count) {
            eqNode.bands[i].gain = savedGains[i]
        }

        // Route: sourceNode -> preEQMixer (resamples/upmixes safely) -> eqNode -> mainMixerNode
        let hwFormat = engine.mainMixerNode.outputFormat(forBus: 0)
        let processingFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: hwFormat.sampleRate > 0 ? hwFormat.sampleRate : 48000,
            channels: 2,
            interleaved: false
        )

        engine.connect(node, to: preEQMixer, format: streamFormat)
        engine.connect(preEQMixer, to: eqNode, format: processingFormat)
        engine.connect(eqNode, to: engine.mainMixerNode, format: processingFormat)

        engine.prepare()
        try engine.start()

        updateNowPlaying(hostLabel: hostLabel, formatSummary: format.summaryText, isPlaying: true)
    }

    func enqueue(pcmData: Data) {
        guard let rb = ringBuffer, let fmt = currentFormat else { return }
        rb.enqueue(pcmData: pcmData, format: fmt)
    }

    func stop() {
        engine.stop()
        if let node = sourceNode {
            engine.detach(node)
            sourceNode = nil
        }
        ringBuffer?.reset()
        ringBuffer = nil
        currentFormat = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func updateNowPlaying(hostLabel: String, formatSummary: String, isPlaying: Bool) {
        let info: [String: Any] = [
            MPMediaItemPropertyTitle: "Audio Share",
            MPMediaItemPropertyArtist: hostLabel,
            MPMediaItemPropertyAlbumTitle: formatSummary,
            MPNowPlayingInfoPropertyIsLiveStream: true,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0
        ]
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func setupRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.togglePlayPauseCommand.isEnabled = true
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            self?.onRemotePlayPause?()
            return .success
        }
        center.pauseCommand.isEnabled = true
        center.pauseCommand.addTarget { [weak self] _ in
            self?.onRemoteStop?()
            return .success
        }
        center.stopCommand.isEnabled = true
        center.stopCommand.addTarget { [weak self] _ in
            self?.onRemoteStop?()
            return .success
        }
    }

    private func observeSessionNotifications() {
        let nc = NotificationCenter.default
        let session = AVAudioSession.sharedInstance()

        interruptionObserver = nc.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: session,
            queue: .main
        ) { [weak self] note in
            guard let info = note.userInfo,
                  let typeValue = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: typeValue) else { return }
            if type == .ended {
                self?.onInterruptionEnded?()
            }
        }

        routeChangeObserver = nc.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: session,
            queue: .main
        ) { [weak self] _ in
            guard let self, self.sourceNode != nil, !self.engine.isRunning else { return }
            try? self.engine.start()
        }
    }
}
