import AVFoundation
import MediaPlayer
import os

/// Manages iOS `AVAudioSession` (background audio), `AVAudioEngine` + `AVAudioSourceNode`,
/// audio route changes, and Lock Screen / Control Center Now Playing controls.
final class AudioStreamEngine: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private var sourceNode: AVAudioSourceNode?
    private var ringBuffer: PCMRingBuffer?
    private var currentFormat: AudioShareFormat?

    private let gainLock = OSAllocatedUnfairLock()
    private var _volume: Float = 1.0
    private var _boostDB: Float = 0.0

    var onRemotePlayPause: (() -> Void)?
    var onRemoteStop: (() -> Void)?
    var onInterruptionEnded: (() -> Void)?

    private var interruptionObserver: NSObjectProtocol?
    private var routeChangeObserver: NSObjectProtocol?

    init() {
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

    func configureAndStart(format: AudioShareFormat, targetBufferMs: Double, hostLabel: String) throws {
        stop()

        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .default, options: [.allowBluetooth, .allowBluetoothA2DP, .allowAirPlay])
        try session.setPreferredIOBufferDuration(0.010)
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
        engine.connect(node, to: engine.mainMixerNode, format: streamFormat)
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
