import Foundation
import os

/// Thread-safe circular float buffer that decodes all 5 mkckr0/audio-share PCM encodings
/// into interleaved 32-bit float samples (1 or 2 output channels) and feeds `AVAudioSourceNode`.
final class PCMRingBuffer: @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock()
    private var storage: [Float]
    private let capacitySamples: Int
    private var readIndex: Int = 0
    private var writeIndex: Int = 0
    private var availableSamples: Int = 0

    let outputChannels: Int
    let sampleRate: Int
    private var targetBufferSamples: Int
    private var maxBufferSamples: Int

    private(set) var totalDroppedSamples: Int = 0
    private(set) var totalUnderruns: Int = 0

    init(sampleRate: Int, outputChannels: Int, targetBufferMs: Double) {
        self.sampleRate = sampleRate
        self.outputChannels = max(1, min(outputChannels, 2))
        // Allocate 1.5 seconds of headroom so large target buffers never overflow storage
        let cap = max(sampleRate * self.outputChannels * 3 / 2, 16384)
        self.capacitySamples = cap
        self.storage = [Float](repeating: 0, count: cap)
        self.targetBufferSamples = Int(Double(sampleRate) * (targetBufferMs / 1000.0)) * self.outputChannels
        self.maxBufferSamples = max(self.targetBufferSamples * 3, sampleRate * self.outputChannels / 10)
    }

    func updateTargetBuffer(ms: Double) {
        lock.withLock {
            let clamped = max(15.0, min(ms, 300.0))
            targetBufferSamples = Int(Double(sampleRate) * (clamped / 1000.0)) * outputChannels
            maxBufferSamples = max(targetBufferSamples * 3, sampleRate * outputChannels / 10)
        }
    }

    func reset() {
        lock.withLock {
            readIndex = 0
            writeIndex = 0
            availableSamples = 0
        }
    }

    var bufferedMilliseconds: Double {
        lock.withLock {
            let frames = Double(availableSamples) / Double(outputChannels)
            return (frames / Double(sampleRate)) * 1000.0
        }
    }

    /// Decodes raw little-endian PCM bytes from a UDP packet and appends them into the ring buffer.
    func enqueue(pcmData: Data, format: AudioShareFormat) {
        let bytesPerSample = format.encoding.bytesPerSample
        let srcChannels = format.channels
        let frameBytes = bytesPerSample * srcChannels
        guard frameBytes > 0, pcmData.count >= frameBytes else { return }

        let frameCount = pcmData.count / frameBytes
        var decoded = [Float](repeating: 0, count: frameCount * outputChannels)

        pcmData.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            let u8 = base.assumingMemoryBound(to: UInt8.self)

            for f in 0..<frameCount {
                let frameOffset = f * frameBytes
                for ch in 0..<outputChannels {
                    let srcCh = min(ch, srcChannels - 1)
                    let off = frameOffset + srcCh * bytesPerSample
                    let sample: Float

                    switch format.encoding {
                    case .pcmFloat:
                        var bits: UInt32 = 0
                        bits |= UInt32(u8[off])
                        bits |= UInt32(u8[off + 1]) << 8
                        bits |= UInt32(u8[off + 2]) << 16
                        bits |= UInt32(u8[off + 3]) << 24
                        sample = Float(bitPattern: bits)

                    case .pcm8Bit:
                        sample = (Float(u8[off]) - 128.0) / 128.0

                    case .pcm16Bit:
                        let lo = UInt16(u8[off])
                        let hi = UInt16(u8[off + 1]) << 8
                        let signed = Int16(bitPattern: lo | hi)
                        sample = Float(signed) / 32768.0

                    case .pcm24Bit:
                        let b0 = Int32(u8[off])
                        let b1 = Int32(u8[off + 1]) << 8
                        let b2 = Int32(Int8(bitPattern: u8[off + 2])) << 16
                        let signed = b0 | b1 | b2
                        sample = Float(signed) / 8388608.0

                    case .pcm32Bit:
                        var bits: UInt32 = 0
                        bits |= UInt32(u8[off])
                        bits |= UInt32(u8[off + 1]) << 8
                        bits |= UInt32(u8[off + 2]) << 16
                        bits |= UInt32(u8[off + 3]) << 24
                        let signed = Int32(bitPattern: bits)
                        sample = Float(signed) / 2147483648.0

                    case .invalid:
                        sample = 0
                    }

                    decoded[f * outputChannels + ch] = sample
                }
            }
        }

        lock.withLock {
            // Latency drift guard: if buffer grows beyond maxBufferSamples, drop oldest frames
            // back down to targetBufferSamples so audio stays in sync with video on PC.
            let incoming = decoded.count
            if availableSamples + incoming > maxBufferSamples {
                let desired = max(targetBufferSamples, outputChannels)
                let excess = (availableSamples + incoming) - desired
                let alignedDrop = min(availableSamples, (excess / outputChannels) * outputChannels)
                if alignedDrop > 0 {
                    readIndex = (readIndex + alignedDrop) % capacitySamples
                    availableSamples -= alignedDrop
                    totalDroppedSamples += alignedDrop
                }
            }

            let space = capacitySamples - availableSamples
            let toWrite = min(incoming, (space / outputChannels) * outputChannels)
            guard toWrite > 0 else { return }

            let firstChunk = min(toWrite, capacitySamples - writeIndex)
            for i in 0..<firstChunk {
                storage[writeIndex + i] = decoded[i]
            }
            if toWrite > firstChunk {
                let rem = toWrite - firstChunk
                for i in 0..<rem {
                    storage[i] = decoded[firstChunk + i]
                }
            }
            writeIndex = (writeIndex + toWrite) % capacitySamples
            availableSamples += toWrite
        }
    }

    /// Pulls `frameCount` frames into non-interleaved `AudioBufferList` pointers (CoreAudio real-time thread).
    func dequeue(into channelPointers: [UnsafeMutablePointer<Float>], frameCount: Int, gain: Float, softClip: Bool) {
        let neededSamples = frameCount * outputChannels

        lock.withLock {
            let toRead = min(availableSamples, neededSamples)
            let framesAvailable = toRead / outputChannels

            for f in 0..<framesAvailable {
                for ch in 0..<outputChannels {
                    var s = storage[readIndex] * gain
                    if softClip {
                        s = tanhf(s)
                    } else {
                        s = max(-1.0, min(1.0, s))
                    }
                    channelPointers[ch][f] = s
                    readIndex += 1
                    if readIndex == capacitySamples {
                        readIndex = 0
                    }
                }
            }
            availableSamples -= framesAvailable * outputChannels

            if framesAvailable < frameCount {
                totalUnderruns += 1
                for ch in 0..<outputChannels {
                    for f in framesAvailable..<frameCount {
                        channelPointers[ch][f] = 0
                    }
                }
            }
        }
    }
}
