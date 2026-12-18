import Foundation
import AVFoundation
import Accelerate

/// Sub-second on-device audio analyzer using AVAssetReader + Accelerate (vDSP).
/// Extracts impact beats, vocal emphasis peaks, and sentence boundaries for deterministic 2.5D choreography.
enum AudioChoreographer {
    static func analyze(audioURL: URL) async -> (plan: AudioChoreographyPlan, duration: Double) {
        let asset = AVURLAsset(url: audioURL)
        let cmDur = (try? await asset.load(.duration)) ?? .zero
        let duration = CMTimeGetSeconds(cmDur)
        guard duration.isFinite, duration > 0.2 else {
            return (.empty, 0.0)
        }

        guard let samples = try? await decodeMonoFloatSamples(asset: asset, targetSampleRate: 22050) else {
            return (.empty, duration)
        }

        let plan = detectEvents(samples: samples, sampleRate: 22050.0)
        return (plan, duration)
    }

    private static func decodeMonoFloatSamples(asset: AVAsset, targetSampleRate: Double) async throws -> [Float] {
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard let track = tracks.first else { return [] }

        let reader = try AVAssetReader(asset: asset)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: targetSampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return [] }
        reader.add(output)
        guard reader.startReading() else { return [] }

        var allSamples: [Float] = []
        allSamples.reserveCapacity(Int(targetSampleRate * 60.0))

        while let sampleBuffer = output.copyNextSampleBuffer() {
            if let blockBuf = CMSampleBufferGetDataBuffer(sampleBuffer) {
                var length = 0
                var dataPointer: UnsafeMutablePointer<Int8>?
                let status = CMBlockBufferGetDataPointer(blockBuf, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &dataPointer)
                if status == kCMBlockBufferNoErr, let ptr = dataPointer, length > 0 {
                    let floatCount = length / MemoryLayout<Float>.size
                    ptr.withMemoryRebound(to: Float.self, capacity: floatCount) { floatPtr in
                        allSamples.append(contentsOf: UnsafeBufferPointer(start: floatPtr, count: floatCount))
                    }
                }
            }
        }
        return allSamples
    }

    private static func detectEvents(samples: [Float], sampleRate: Double) -> AudioChoreographyPlan {
        let hopSize = 512 // ~23.2 ms per analysis frame
        let frameCount = samples.count / hopSize
        guard frameCount > 10 else { return .empty }

        var rmsValues = [Float](repeating: 0, count: frameCount)
        samples.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return }
            for i in 0..<frameCount {
                var rms: Float = 0
                vDSP_rmsqv(base.advanced(by: i * hopSize), 1, &rms, vDSP_Length(hopSize))
                rmsValues[i] = rms
            }
        }

        // Compute normalized energy & spectral-like flux (positive first-difference of log RMS)
        var maxRMS: Float = 0.0001
        vDSP_maxv(rmsValues, 1, &maxRMS, vDSP_Length(frameCount))
        let normRMS = rmsValues.map { $0 / maxRMS }

        var events: [AudioBeatEvent] = []
        var sentenceBoundaries: [Double] = []

        var lastImpactTime: Double = -2.0
        var lastVocalTime: Double = -2.0
        var silenceStart: Double? = nil

        let hopSec = Double(hopSize) / sampleRate

        for i in 2..<(frameCount - 2) {
            let t = Double(i) * hopSec
            let cur = normRMS[i]
            let prev = normRMS[i - 1]
            let flux = max(0, cur - prev)

            // Local mean over ~1.0s window
            let winStart = max(0, i - 20)
            let winEnd = min(frameCount - 1, i + 20)
            var localSum: Float = 0
            for j in winStart...winEnd { localSum += normRMS[j] }
            let localMean = localSum / Float(winEnd - winStart + 1)

            // Impact beat detection (sharp transient spike above local baseline)
            if flux > 0.22 && cur > localMean * 1.45 && cur > 0.35 && (t - lastImpactTime) >= 1.25 {
                let intensity = min(1.0, (cur - localMean) * 1.8)
                events.append(AudioBeatEvent(kind: .impact, time: t, intensity: intensity))
                lastImpactTime = t
            } else if cur > localMean * 1.35 && cur > 0.30 && (t - lastVocalTime) >= 1.15 && (t - lastImpactTime) >= 0.45 {
                let intensity = min(1.0, cur)
                events.append(AudioBeatEvent(kind: .vocalPeak, time: t, intensity: intensity))
                lastVocalTime = t
            }

            // Pause / Sentence Boundary detection
            if cur < 0.08 {
                if silenceStart == nil { silenceStart = t }
            } else if let sStart = silenceStart {
                let gap = t - sStart
                if gap >= 0.55 {
                    sentenceBoundaries.append(sStart + gap * 0.5)
                }
                silenceStart = nil
            }
        }

        return AudioChoreographyPlan(events: events, sentenceBoundaries: sentenceBoundaries)
    }
}
