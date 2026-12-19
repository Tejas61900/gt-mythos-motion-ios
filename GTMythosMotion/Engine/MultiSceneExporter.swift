import Foundation
import AVFoundation
import CoreVideo
import Metal

enum MultiSceneExportError: LocalizedError {
    case metalUnavailable
    case writerSetupFailed(String)
    case pixelBufferPoolUnavailable
    case textureCreationFailed
    case cancelled
    case writingFailed(String)

    var errorDescription: String? {
        switch self {
        case .metalUnavailable: return "Metal GPU is unavailable."
        case .writerSetupFailed(let m): return "Video writer setup failed: \(m)"
        case .pixelBufferPoolUnavailable: return "Failed creating CVPixelBufferPool."
        case .textureCreationFailed: return "Failed creating Metal texture from CVPixelBuffer."
        case .cancelled: return "Render cancelled."
        case .writingFailed(let m): return "Export failed: \(m)"
        }
    }
}

/// Deterministic streaming offline multi-scene exporter for iPhone 14 (A15 Bionic, 6 GB RAM).
/// Streams all scenes + GPU transitions + CoreText Devanagari subtitles + 4-bus offline mixed audio
/// straight into ONE 1080x1920 Rec.709 MP4 with zero intermediate files and <500 MB peak RAM.
final class MultiSceneExporter {
    private let renderer: MythosRendererV2

    init(renderer: MythosRendererV2) {
        self.renderer = renderer
    }

    func exportShort(
        project: LoadedDirectorProject,
        fps: Int = 30,
        useHEVC: Bool = false,
        progressHandler: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        let width = 1080
        let height = 1920
        let totalDuration = max(1.0, project.totalDuration)
        let totalFrames = max(1, Int((totalDuration * Double(fps)).rounded()))

        let safeTitle = project.script.title
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: "_")
        let filename = "\(safeTitle.isEmpty ? "GTMythosShort" : safeTitle)_\(Int(Date().timeIntervalSince1970)).mp4"
        let outputURL = FileManager.default.temporaryDirectory.appendingPathComponent(filename)
        try? FileManager.default.removeItem(at: outputURL)

        let writer: AVAssetWriter
        do {
            writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
        } catch {
            throw MultiSceneExportError.writerSetupFailed(error.localizedDescription)
        }
        writer.shouldOptimizeForNetworkUse = true

        let codec: AVVideoCodecType = useHEVC ? .hevc : .h264
        let bitRate = fps >= 60 ? 18_000_000 : 14_000_000
        var compProps: [String: Any] = [
            AVVideoAverageBitRateKey: bitRate,
            AVVideoExpectedSourceFrameRateKey: fps,
            AVVideoMaxKeyFrameIntervalKey: fps
        ]
        if codec == .h264 {
            compProps[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel
        }

        let colorProps: [String: Any] = [
            AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
            AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
            AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
        ]

        let videoSettings: [String: Any] = [
            AVVideoCodecKey: codec,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: colorProps,
            AVVideoCompressionPropertiesKey: compProps
        ]
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        videoInput.expectsMediaDataInRealTime = false

        let pbAttrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferMetalCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:]
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: videoInput,
            sourcePixelBufferAttributes: pbAttrs
        )
        guard writer.canAdd(videoInput) else {
            throw MultiSceneExportError.writerSetupFailed("Cannot add video input.")
        }
        writer.add(videoInput)

        // Optional 4-bus offline audio mixer
        let audioMixer = OfflineAudioMixer(project: project)
        var audioInput: AVAssetWriterInput?
        if audioMixer != nil {
            let aacSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: 192_000
            ]
            let aIn = AVAssetWriterInput(mediaType: .audio, outputSettings: aacSettings)
            aIn.expectsMediaDataInRealTime = false
            if writer.canAdd(aIn) {
                writer.add(aIn)
                audioInput = aIn
            }
        }

        var cacheRef: CVMetalTextureCache?
        guard CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, renderer.device, nil, &cacheRef) == kCVReturnSuccess,
              let textureCache = cacheRef else {
            audioMixer?.stop()
            throw MultiSceneExportError.textureCreationFailed
        }

        guard writer.startWriting() else {
            audioMixer?.stop()
            throw MultiSceneExportError.writingFailed(writer.error?.localizedDescription ?? "startWriting failed")
        }
        writer.startSession(atSourceTime: .zero)

        guard let pool = adaptor.pixelBufferPool else {
            audioMixer?.stop()
            writer.cancelWriting()
            throw MultiSceneExportError.pixelBufferPoolUnavailable
        }

        var currentAudioSample: Int64 = 0
        let totalAudioSamples = Int64(totalDuration * 48_000.0)

        for frameIdx in 0..<totalFrames {
            if Task.isCancelled {
                audioMixer?.stop()
                writer.cancelWriting()
                try? FileManager.default.removeItem(at: outputURL)
                throw MultiSceneExportError.cancelled
            }

            if writer.status != .writing {
                audioMixer?.stop()
                throw MultiSceneExportError.writingFailed(writer.error?.localizedDescription ?? "Writer stopped unexpectedly at frame \(frameIdx)")
            }

            while !videoInput.isReadyForMoreMediaData {
                if Task.isCancelled {
                    audioMixer?.stop()
                    writer.cancelWriting()
                    try? FileManager.default.removeItem(at: outputURL)
                    throw MultiSceneExportError.cancelled
                }
                if writer.status != .writing {
                    audioMixer?.stop()
                    throw MultiSceneExportError.writingFailed(writer.error?.localizedDescription ?? "Writer failed while waiting for video input")
                }
                try await Task.sleep(nanoseconds: 2_000_000)
            }

            let elapsed = Double(frameIdx) / Double(fps)
            let pts = CMTime(value: CMTimeValue(frameIdx), timescale: CMTimeScale(fps))

            try autoreleasepool {
                var pbOut: CVPixelBuffer?
                guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &pbOut) == kCVReturnSuccess,
                      let pb = pbOut else {
                    throw MultiSceneExportError.pixelBufferPoolUnavailable
                }

                var cvTexOut: CVMetalTexture?
                guard CVMetalTextureCacheCreateTextureFromImage(
                    kCFAllocatorDefault, textureCache, pb, nil,
                    .bgra8Unorm, width, height, 0, &cvTexOut
                ) == kCVReturnSuccess,
                      let cvTex = cvTexOut,
                      let targetTex = CVMetalTextureGetTexture(cvTex) else {
                    throw MultiSceneExportError.textureCreationFailed
                }

                guard let cmd = renderer.commandQueue.makeCommandBuffer() else {
                    throw MultiSceneExportError.metalUnavailable
                }

                renderer.encodeFrame(
                    project: project,
                    globalTime: elapsed,
                    targetTexture: targetTex,
                    commandBuffer: cmd
                )
                cmd.commit()
                cmd.waitUntilCompleted()

                if !adaptor.append(pb, withPresentationTime: pts) {
                    throw MultiSceneExportError.writingFailed(writer.error?.localizedDescription ?? "Frame append failed at \(frameIdx)")
                }
            }

            // Interleave matching 4-bus offline audio chunks to keep muxer buffer tiny
            if let mixer = audioMixer, let aIn = audioInput {
                let targetSample = min(totalAudioSamples, Int64(elapsed * 48_000.0))
                while currentAudioSample < targetSample {
                    if Task.isCancelled {
                        mixer.stop()
                        writer.cancelWriting()
                        try? FileManager.default.removeItem(at: outputURL)
                        throw MultiSceneExportError.cancelled
                    }
                    if writer.status != .writing {
                        mixer.stop()
                        throw MultiSceneExportError.writingFailed(writer.error?.localizedDescription ?? "Writer failed during audio interleave")
                    }
                    if aIn.isReadyForMoreMediaData {
                        if let sb = mixer.renderChunk(atSample: currentAudioSample, frameCount: 1024) {
                            if !aIn.append(sb) {
                                mixer.stop()
                                throw MultiSceneExportError.writingFailed(writer.error?.localizedDescription ?? "Audio sample append failed")
                            }
                            currentAudioSample += 1024
                        } else {
                            break
                        }
                    } else {
                        try await Task.sleep(nanoseconds: 1_500_000)
                    }
                }
            }

            if frameIdx % 30 == 0 {
                CVMetalTextureCacheFlush(textureCache, 0)
            }

            progressHandler(Double(frameIdx + 1) / Double(totalFrames))
        }

        // Drain any remaining audio tail
        if let mixer = audioMixer, let aIn = audioInput {
            while currentAudioSample < totalAudioSamples {
                if Task.isCancelled {
                    mixer.stop()
                    writer.cancelWriting()
                    try? FileManager.default.removeItem(at: outputURL)
                    throw MultiSceneExportError.cancelled
                }
                if writer.status != .writing {
                    mixer.stop()
                    throw MultiSceneExportError.writingFailed(writer.error?.localizedDescription ?? "Writer failed during audio tail drain")
                }
                if aIn.isReadyForMoreMediaData {
                    let rem = AVAudioFrameCount(min(1024, totalAudioSamples - currentAudioSample))
                    if let sb = mixer.renderChunk(atSample: currentAudioSample, frameCount: rem) {
                        if !aIn.append(sb) {
                            mixer.stop()
                            throw MultiSceneExportError.writingFailed(writer.error?.localizedDescription ?? "Audio tail append failed")
                        }
                        currentAudioSample += Int64(rem)
                    } else {
                        break
                    }
                } else {
                    try await Task.sleep(nanoseconds: 2_000_000)
                }
            }
            aIn.markAsFinished()
            mixer.stop()
        }

        videoInput.markAsFinished()

        await withCheckedContinuation { cont in
            writer.finishWriting { cont.resume() }
        }

        if writer.status != .completed {
            throw MultiSceneExportError.writingFailed(writer.error?.localizedDescription ?? "Writer failed")
        }

        progressHandler(1.0)
        return outputURL
    }
}
