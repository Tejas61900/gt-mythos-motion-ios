import Foundation
import AVFoundation
import AudioToolbox
import CoreMedia

/// 4-Bus Offline Audio Mixer (Hindi VO + Lookahead Auto-Ducked BGM + Timed SFX + Native iOS Peak Limiter)
/// Renders 48 kHz stereo PCM chunks via AVAudioEngine manual offline mode directly into AVAssetWriter.
final class OfflineAudioMixer {
    let sampleRate: Double = 48_000.0
    let format: AVAudioFormat
    private let engine = AVAudioEngine()
    private let voPlayer = AVAudioPlayerNode()
    private let voPreMixer = AVAudioMixerNode()
    private let bgmPlayer = AVAudioPlayerNode()
    private var sfxPlayers: [AVAudioPlayerNode] = []
    private var duckingEnvelope: [Float] = []
    private let hasAudioSources: Bool

    init?(project: LoadedDirectorProject) {
        guard let fmt = AVAudioFormat(standardFormatWithSampleRate: 48_000.0, channels: 2) else { return nil }
        self.format = fmt

        let audioSpec = project.script.audio
        let voURL = project.resolveURL(audioSpec?.voFile)
        let bgmURL = project.resolveURL(audioSpec?.bgmFile)
        let sfxSpecs = audioSpec?.sfxEvents ?? []

        guard voURL != nil || bgmURL != nil || !sfxSpecs.isEmpty else {
            self.hasAudioSources = false
            return nil
        }
        self.hasAudioSources = true

        // Master peak limiter using iOS-native Apple PeakLimiter AudioUnit
        let limiterDesc = AudioComponentDescription(
            componentType: kAudioUnitType_Effect,
            componentSubType: kAudioUnitSubType_PeakLimiter,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0
        )
        let limiter = AVAudioUnitEffect(audioComponentDescription: limiterDesc)
        engine.attach(limiter)
        engine.connect(engine.mainMixerNode, to: limiter, format: fmt)
        engine.connect(limiter, to: engine.outputNode, format: fmt)

        // Bus 1: Hindi VO (80 Hz HPF + 3.2 kHz clarity boost)
        // Insert AVAudioMixerNode before AVAudioUnitEQ so mono / 24 kHz VO is safely
        // upmixed & resampled to 48 kHz stereo without triggering an ObjC AVAudioEngine exception.
        var hasVO = false
        if let voURL = voURL, let voFile = try? AVAudioFile(forReading: voURL) {
            let eq = AVAudioUnitEQ(numberOfBands: 2)
            eq.bands[0].filterType = .highPass
            eq.bands[0].frequency = 80.0
            eq.bands[0].bypass = false
            eq.bands[1].filterType = .parametric
            eq.bands[1].frequency = 3200.0
            eq.bands[1].bandwidth = 1.1
            eq.bands[1].gain = 2.5
            eq.bands[1].bypass = false

            engine.attach(voPlayer)
            engine.attach(voPreMixer)
            engine.attach(eq)
            engine.connect(voPlayer, to: voPreMixer, format: voFile.processingFormat)
            engine.connect(voPreMixer, to: eq, format: fmt)
            engine.connect(eq, to: engine.mainMixerNode, format: fmt)
            voPlayer.scheduleFile(voFile, at: nil)
            hasVO = true

            // Precompute 20 ms lookahead ducking curve
            self.duckingEnvelope = Self.buildDuckingEnvelope(
                voFile: voFile,
                baseDb: audioSpec?.bgmBaseDb ?? -11.0,
                duckDb: audioSpec?.bgmDuckDb ?? -22.0
            )
        }

        // Bus 2: Auto-Ducked BGM
        var hasBGM = false
        if let bgmURL = bgmURL, let bgmFile = try? AVAudioFile(forReading: bgmURL) {
            engine.attach(bgmPlayer)
            engine.connect(bgmPlayer, to: engine.mainMixerNode, format: bgmFile.processingFormat)
            let baseLinear = powf(10.0, (audioSpec?.bgmBaseDb ?? -11.0) / 20.0)
            bgmPlayer.volume = baseLinear
            bgmPlayer.scheduleFile(bgmFile, at: nil)
            hasBGM = true
        }

        // Bus 3: Timed SFX Pool
        for sfx in sfxSpecs {
            guard let sfxURL = project.resolveURL(sfx.file),
                  let sfxFile = try? AVAudioFile(forReading: sfxURL) else { continue }
            let node = AVAudioPlayerNode()
            engine.attach(node)
            engine.connect(node, to: engine.mainMixerNode, format: sfxFile.processingFormat)
            node.volume = powf(10.0, sfx.gainDb / 20.0)
            if sfx.startMs <= 0 {
                node.scheduleFile(sfxFile, at: nil)
            } else {
                let sfxRate = sfxFile.processingFormat.sampleRate
                let sampleOffset = AVAudioFramePosition((Double(sfx.startMs) / 1000.0) * sfxRate)
                node.scheduleFile(sfxFile, at: AVAudioTime(sampleTime: sampleOffset, atRate: sfxRate))
            }
            sfxPlayers.append(node)
        }

        guard hasVO || hasBGM || !sfxPlayers.isEmpty else {
            return nil
        }

        do {
            try engine.enableManualRenderingMode(.offline, format: fmt, maximumFrameCount: 1024)
            try engine.start()
            if hasVO { voPlayer.play() }
            if hasBGM { bgmPlayer.play() }
            for p in sfxPlayers { p.play() }
        } catch {
            return nil
        }
    }

    func renderChunk(atSample samplePosition: Int64, frameCount: AVAudioFrameCount = 1024) -> CMSampleBuffer? {
        guard hasAudioSources else { return nil }
        if !duckingEnvelope.isEmpty {
            let winIdx = Int(samplePosition / 960) // 20 ms windows at 48 kHz
            bgmPlayer.volume = duckingEnvelope[min(max(0, winIdx), duckingEnvelope.count - 1)]
        }

        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount) else { return nil }
        do {
            let status = try engine.renderOffline(frameCount, to: buffer)
            guard status == .success, buffer.frameLength > 0 else { return nil }
            let pts = CMTime(value: samplePosition, timescale: CMTimeScale(sampleRate))
            return Self.makeCMSampleBuffer(from: buffer, pts: pts)
        } catch {
            return nil
        }
    }

    func stop() {
        engine.stop()
    }

    private static func buildDuckingEnvelope(voFile: AVAudioFile, baseDb: Float, duckDb: Float) -> [Float] {
        let baseGain = powf(10.0, baseDb / 20.0)
        let duckGain = powf(10.0, duckDb / 20.0)
        let sr = voFile.processingFormat.sampleRate
        let winFrames = max(1, Int(sr * 0.020))
        let totalWindows = max(1, Int(voFile.length) / winFrames + 1)

        var isSpeech = [Bool](repeating: false, count: totalWindows)
        voFile.framePosition = 0
        if let buf = AVAudioPCMBuffer(pcmFormat: voFile.processingFormat, frameCapacity: AVAudioFrameCount(winFrames)) {
            for w in 0..<totalWindows {
                do {
                    try voFile.read(into: buf, frameCount: AVAudioFrameCount(winFrames))
                } catch {
                    break
                }
                guard buf.frameLength > 0, let ch = buf.floatChannelData?[0] else { continue }
                var sumSq: Float = 0
                for i in 0..<Int(buf.frameLength) { sumSq += ch[i] * ch[i] }
                let rms = sqrtf(sumSq / Float(buf.frameLength))
                let db = 20.0 * log10f(max(rms, 1e-6))
                isSpeech[w] = db > -35.0
            }
        }
        voFile.framePosition = 0

        var env = [Float](repeating: baseGain, count: totalWindows)
        var current = baseGain
        for w in 0..<totalWindows {
            let lookEnd = min(totalWindows - 1, w + 6)
            var active = false
            for k in w...lookEnd {
                if isSpeech[k] { active = true; break }
            }
            let target = active ? duckGain : baseGain
            let coeff: Float = target < current ? 0.35 : 0.08
            current += (target - current) * coeff
            env[w] = current
        }
        return env
    }

    private static func makeCMSampleBuffer(from pcmBuffer: AVAudioPCMBuffer, pts: CMTime) -> CMSampleBuffer? {
        let frameCount = Int(pcmBuffer.frameLength)
        guard frameCount > 0 else { return nil }

        var asbd = pcmBuffer.format.streamDescription.pointee
        var formatDesc: CMAudioFormatDescription?
        let fmtStatus = CMAudioFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            asbd: &asbd,
            layoutSize: 0,
            layout: nil,
            magicCookieSize: 0,
            magicCookie: nil,
            extensions: nil,
            formatDescriptionOut: &formatDesc
        )
        guard fmtStatus == noErr, let desc = formatDesc else { return nil }

        var sampleBuffer: CMSampleBuffer?
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: CMTimeScale(asbd.mSampleRate)),
            presentationTimeStamp: pts,
            decodeTimeStamp: .invalid
        )
        let createStatus = CMSampleBufferCreate(
            allocator: kCFAllocatorDefault,
            dataBuffer: nil,
            dataReady: false,
            makeDataReadyCallback: nil,
            refcon: nil,
            formatDescription: desc,
            sampleCount: frameCount,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 0,
            sampleSizeArray: nil,
            sampleBufferOut: &sampleBuffer
        )
        guard createStatus == noErr, let sb = sampleBuffer else { return nil }

        let setStatus = CMSampleBufferSetDataBufferFromAudioBufferList(
            sb,
            blockBufferAllocator: kCFAllocatorDefault,
            blockBufferMemoryAllocator: kCFAllocatorDefault,
            flags: 0,
            bufferList: pcmBuffer.audioBufferList
        )
        return setStatus == noErr ? sb : nil
    }
}
