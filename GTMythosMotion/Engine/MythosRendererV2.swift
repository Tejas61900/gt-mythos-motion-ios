import Foundation
import Metal
import MetalKit
import UIKit
import simd

struct MetalScene25DUniforms {
    var camera: SIMD4<Float>
    var timing: SIMD4<Float>
    var bodyA: SIMD4<Float>
    var eyes: SIMD4<Float>
    var face: SIMD4<Float>
    var puppet: SIMD4<Float>
    var fireAndRays: SIMD4<Float>
    var rimAndEmbers: SIMD4<Float>
    var grade: SIMD4<Float>
    var reactive: SIMD4<Float>
}

struct MetalTransitionUniforms {
    var params: SIMD4<Float>
    var style: SIMD4<Float>
}

struct LoadedSceneTextures {
    let color: MTLTexture
    let depth: MTLTexture
}

/// Unified Metal 2.5D Multi-Scene Renderer with 2-scene sliding texture window,
/// subdivided 48x64 living mesh, dynamic depth-to-normal relighting, 5 GPU transitions, and Devanagari subtitles.
final class MythosRendererV2 {
    let device: MTLDevice
    let commandQueue: MTLCommandQueue

    private let scenePipeline: MTLRenderPipelineState
    private let transitionPipelines: [TransitionKind: MTLRenderPipelineState]
    private let subtitlePipeline: MTLRenderPipelineState
    private let subtitleRenderer: DevanagariSubtitleRenderer

    private let meshVertexBuffer: MTLBuffer
    private let meshIndexBuffer: MTLBuffer
    private let meshIndexCount: Int

    private let lock = NSLock()
    private var sceneCache: [String: LoadedSceneTextures] = [:]
    private var offscreenA: MTLTexture?
    private var offscreenB: MTLTexture?
    private var offscreenSize: (Int, Int) = (0, 0)

    init?(device: MTLDevice? = MTLCreateSystemDefaultDevice()) {
        guard let device = device,
              let queue = device.makeCommandQueue(),
              let lib = device.makeDefaultLibrary() else {
            return nil
        }
        self.device = device
        self.commandQueue = queue
        self.subtitleRenderer = DevanagariSubtitleRenderer(device: device)

        do {
            guard let fullVert = lib.makeFunction(name: "fullscreenVertexV2"),
                  let sceneVert = lib.makeFunction(name: "scene25DVertex"),
                  let sceneFrag = lib.makeFunction(name: "scene25DFragment"),
                  let whipFrag = lib.makeFunction(name: "transitionWhipPan"),
                  let flashFrag = lib.makeFunction(name: "transitionGoldenFlash"),
                  let portalFrag = lib.makeFunction(name: "transitionZoomPortal"),
                  let smokeFrag = lib.makeFunction(name: "transitionSmokeWipe"),
                  let dissolveFrag = lib.makeFunction(name: "transitionCrossDissolve"),
                  let subVert = lib.makeFunction(name: "subtitleVertex"),
                  let subFrag = lib.makeFunction(name: "subtitleFragment") else {
                return nil
            }

            self.scenePipeline = try Self.makePipeline(device: device, vertex: sceneVert, fragment: sceneFrag, alphaBlend: false)
            self.transitionPipelines = [
                .whipPan: try Self.makePipeline(device: device, vertex: fullVert, fragment: whipFrag, alphaBlend: false),
                .goldenFlash: try Self.makePipeline(device: device, vertex: fullVert, fragment: flashFrag, alphaBlend: false),
                .zoomPortal: try Self.makePipeline(device: device, vertex: fullVert, fragment: portalFrag, alphaBlend: false),
                .smokeWipe: try Self.makePipeline(device: device, vertex: fullVert, fragment: smokeFrag, alphaBlend: false),
                .crossDissolve: try Self.makePipeline(device: device, vertex: fullVert, fragment: dissolveFrag, alphaBlend: false)
            ]
            self.subtitlePipeline = try Self.makePipeline(device: device, vertex: subVert, fragment: subFrag, alphaBlend: true)
        } catch {
            return nil
        }

        // Build reusable 48x64 subdivided 2D mesh grid
        let cols = 48
        let rows = 64
        var verts: [SIMD2<Float>] = []
        verts.reserveCapacity((cols + 1) * (rows + 1))
        for r in 0...rows {
            let v = Float(r) / Float(rows)
            for c in 0...cols {
                let u = Float(c) / Float(cols)
                verts.append(SIMD2<Float>(u, v))
            }
        }
        var indices: [UInt32] = []
        indices.reserveCapacity(cols * rows * 6)
        for r in 0..<rows {
            for c in 0..<cols {
                let tl = UInt32(r * (cols + 1) + c)
                let tr = tl + 1
                let bl = UInt32((r + 1) * (cols + 1) + c)
                let br = bl + 1
                indices.append(contentsOf: [tl, bl, tr, tr, bl, br])
            }
        }

        guard let vBuf = device.makeBuffer(bytes: verts, length: verts.count * MemoryLayout<SIMD2<Float>>.stride, options: .storageModeShared),
              let iBuf = device.makeBuffer(bytes: indices, length: indices.count * MemoryLayout<UInt32>.stride, options: .storageModeShared) else {
            return nil
        }
        self.meshVertexBuffer = vBuf
        self.meshIndexBuffer = iBuf
        self.meshIndexCount = indices.count
    }

    private static func makePipeline(
        device: MTLDevice,
        vertex: MTLFunction,
        fragment: MTLFunction,
        alphaBlend: Bool
    ) throws -> MTLRenderPipelineState {
        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = vertex
        desc.fragmentFunction = fragment
        let att = desc.colorAttachments[0]!
        att.pixelFormat = .bgra8Unorm
        if alphaBlend {
            att.isBlendingEnabled = true
            att.rgbBlendOperation = .add
            att.alphaBlendOperation = .add
            att.sourceRGBBlendFactor = .one
            att.destinationRGBBlendFactor = .oneMinusSourceAlpha
            att.sourceAlphaBlendFactor = .one
            att.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        } else {
            att.isBlendingEnabled = false
        }
        return try device.makeRenderPipelineState(descriptor: desc)
    }

    func clearCache() {
        lock.lock()
        sceneCache.removeAll()
        lock.unlock()
        subtitleRenderer.clearCache()
    }

    func invalidateScene(id: String) {
        lock.lock()
        sceneCache.removeValue(forKey: id)
        lock.unlock()
    }

    // MARK: - 2-Scene Sliding Window Texture Management (<500 MB Peak RAM)

    private func textures(for scene: SceneSpec, project: LoadedDirectorProject, keepIDs: Set<String>) -> LoadedSceneTextures? {
        lock.lock()
        // Evict scenes outside the 2-scene window
        for key in sceneCache.keys where !keepIDs.contains(key) {
            sceneCache.removeValue(forKey: key)
        }
        if let cached = sceneCache[scene.id] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        guard let imgURL = project.resolveURL(scene.imageFile),
              let colorImg = UIImage(contentsOfFile: imgURL.path),
              let colorTex = makeTexture(from: colorImg, maxDimension: 1920, isGrayscale: false) else {
            return nil
        }

        let depthTex: MTLTexture
        if let depthURL = project.resolveURL(scene.depthFile),
           let depthImg = UIImage(contentsOfFile: depthURL.path),
           let dTex = makeTexture(from: depthImg, maxDimension: 640, isGrayscale: true) {
            depthTex = dTex
        } else if let fallback = makeNeutralDepthTexture() {
            depthTex = fallback
        } else {
            return nil
        }

        let loaded = LoadedSceneTextures(color: colorTex, depth: depthTex)
        lock.lock()
        sceneCache[scene.id] = loaded
        lock.unlock()
        return loaded
    }

    private func makeTexture(from image: UIImage, maxDimension: CGFloat, isGrayscale: Bool) -> MTLTexture? {
        let orig = image.size
        guard orig.width > 0, orig.height > 0 else { return nil }
        let scale = min(1.0, maxDimension / max(orig.width, orig.height))
        let w = max(4, Int((orig.width * scale).rounded()))
        let h = max(4, Int((orig.height * scale).rounded()))

        if isGrayscale {
            var bytes = [UInt8](repeating: 128, count: w * h)
            guard let ctx = CGContext(
                data: &bytes, width: w, height: h,
                bitsPerComponent: 8, bytesPerRow: w,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return nil }
            ctx.translateBy(x: 0, y: CGFloat(h))
            ctx.scaleBy(x: 1.0, y: -1.0)
            UIGraphicsPushContext(ctx)
            image.draw(in: CGRect(x: 0, y: 0, width: w, height: h))
            UIGraphicsPopContext()

            let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: w, height: h, mipmapped: false)
            desc.usage = [.shaderRead]
            desc.storageMode = .shared
            guard let tex = device.makeTexture(descriptor: desc) else { return nil }
            tex.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: bytes, bytesPerRow: w)
            return tex
        } else {
            let bpr = w * 4
            var bytes = [UInt8](repeating: 0, count: bpr * h)
            let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            guard let ctx = CGContext(
                data: &bytes, width: w, height: h,
                bitsPerComponent: 8, bytesPerRow: bpr,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: bitmapInfo
            ) else { return nil }
            ctx.translateBy(x: 0, y: CGFloat(h))
            ctx.scaleBy(x: 1.0, y: -1.0)
            UIGraphicsPushContext(ctx)
            image.draw(in: CGRect(x: 0, y: 0, width: w, height: h))
            UIGraphicsPopContext()

            let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: false)
            desc.usage = [.shaderRead]
            desc.storageMode = .shared
            guard let tex = device.makeTexture(descriptor: desc) else { return nil }
            tex.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: bytes, bytesPerRow: bpr)
            return tex
        }
    }

    private func makeNeutralDepthTexture() -> MTLTexture? {
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: 4, height: 4, mipmapped: false)
        desc.usage = [.shaderRead]
        desc.storageMode = .shared
        guard let tex = device.makeTexture(descriptor: desc) else { return nil }
        let bytes = [UInt8](repeating: 128, count: 16)
        tex.replace(region: MTLRegionMake2D(0, 0, 4, 4), mipmapLevel: 0, withBytes: bytes, bytesPerRow: 4)
        return tex
    }

    private func ensureOffscreenTargets(width: Int, height: Int) -> (MTLTexture, MTLTexture)? {
        if let a = offscreenA, let b = offscreenB, offscreenSize == (width, height) {
            return (a, b)
        }
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        desc.usage = [.renderTarget, .shaderRead]
        desc.storageMode = .private
        guard let a = device.makeTexture(descriptor: desc),
              let b = device.makeTexture(descriptor: desc) else { return nil }
        offscreenA = a
        offscreenB = b
        offscreenSize = (width, height)
        return (a, b)
    }

    // MARK: - Frame Encoding (Single-Scene or Transition + Subtitles)

    func encodeFrame(
        project: LoadedDirectorProject,
        globalTime: Double,
        targetTexture: MTLTexture,
        commandBuffer: MTLCommandBuffer
    ) {
        let width = targetTexture.width
        let height = targetTexture.height
        guard width > 0, height > 0 else { return }

        let timings = project.sceneTimings
        guard !timings.isEmpty else { return }

        // Find active scene(s) at globalTime
        let clampedTime = min(max(globalTime, 0.0), max(0.01, project.totalDuration - 0.001))
        var primaryIdx = timings.count - 1
        var secondaryIdx: Int? = nil
        var transitionProgress: Float = 0.0

        for i in 0..<timings.count {
            let tInfo = timings[i]
            if clampedTime >= tInfo.startTime && clampedTime <= tInfo.endTime {
                primaryIdx = i
                if i + 1 < timings.count && tInfo.transitionOutDuration > 0.01 {
                    let nextStart = timings[i + 1].startTime
                    if clampedTime >= nextStart {
                        secondaryIdx = i + 1
                        transitionProgress = Float(min(max((clampedTime - nextStart) / tInfo.transitionOutDuration, 0.0), 1.0))
                    }
                }
                break
            }
        }

        let sceneA = project.script.scenes[primaryIdx]
        var keepIDs: Set<String> = [sceneA.id]
        if let sec = secondaryIdx {
            keepIDs.insert(project.script.scenes[sec].id)
        } else if primaryIdx + 1 < project.script.scenes.count {
            keepIDs.insert(project.script.scenes[primaryIdx + 1].id)
        }

        let aspect = Float(width) / Float(height)

        if let secIdx = secondaryIdx,
           let (texA, texB) = ensureOffscreenTargets(width: width, height: height) {
            let sceneB = project.script.scenes[secIdx]
            let localTimeA = clampedTime - timings[primaryIdx].startTime
            let localTimeB = clampedTime - timings[secIdx].startTime

            encodeScene(sceneA, project: project, keepIDs: keepIDs, globalTime: clampedTime, localTime: localTimeA, aspect: aspect, into: texA, commandBuffer: commandBuffer)
            encodeScene(sceneB, project: project, keepIDs: keepIDs, globalTime: clampedTime, localTime: localTimeB, aspect: aspect, into: texB, commandBuffer: commandBuffer)

            // Run GPU Transition into targetTexture
            let passDesc = MTLRenderPassDescriptor()
            passDesc.colorAttachments[0].texture = targetTexture
            passDesc.colorAttachments[0].loadAction = .dontCare
            passDesc.colorAttachments[0].storeAction = .store

            if let enc = commandBuffer.makeRenderCommandEncoder(descriptor: passDesc),
               let pipe = transitionPipelines[sceneA.transitionOut] {
                enc.setViewport(MTLViewport(originX: 0, originY: 0, width: Double(width), height: Double(height), znear: 0, zfar: 1))
                var u = MetalTransitionUniforms(
                    params: SIMD4<Float>(transitionProgress, 1.0, 1.0, 0.0),
                    style: SIMD4<Float>(sceneA.vibe.rimColor.x, sceneA.vibe.rimColor.y, sceneA.vibe.rimColor.z, aspect)
                )
                enc.setRenderPipelineState(pipe)
                enc.setFragmentTexture(texA, index: 0)
                enc.setFragmentTexture(texB, index: 1)
                enc.setFragmentBytes(&u, length: MemoryLayout<MetalTransitionUniforms>.stride, index: 0)
                enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
                enc.endEncoding()
            }
        } else {
            let localTimeA = clampedTime - timings[primaryIdx].startTime
            encodeScene(sceneA, project: project, keepIDs: keepIDs, globalTime: clampedTime, localTime: localTimeA, aspect: aspect, into: targetTexture, commandBuffer: commandBuffer)
        }

        // Composite CoreText Devanagari Subtitles & Hook Banner directly onto targetTexture
        let canvasSize = CGSize(width: width, height: height)
        if let hook = subtitleRenderer.activeHook(for: project.script.subtitles, at: clampedTime, canvasSize: canvasSize) {
            encodeSubtitleCue(hook, globalTime: clampedTime, targetTexture: targetTexture, commandBuffer: commandBuffer)
        }
        if let cue = subtitleRenderer.activeCue(for: project.script.subtitles, at: clampedTime, canvasSize: canvasSize) {
            encodeSubtitleCue(cue, globalTime: clampedTime, targetTexture: targetTexture, commandBuffer: commandBuffer)
        }
    }

    private func encodeScene(
        _ scene: SceneSpec,
        project: LoadedDirectorProject,
        keepIDs: Set<String>,
        globalTime: Double,
        localTime: Double,
        aspect: Float,
        into targetTexture: MTLTexture,
        commandBuffer: MTLCommandBuffer
    ) {
        let passDesc = MTLRenderPassDescriptor()
        passDesc.colorAttachments[0].texture = targetTexture
        passDesc.colorAttachments[0].loadAction = .clear
        passDesc.colorAttachments[0].storeAction = .store
        passDesc.colorAttachments[0].clearColor = MTLClearColor(red: 0.03, green: 0.025, blue: 0.04, alpha: 1.0)

        guard let enc = commandBuffer.makeRenderCommandEncoder(descriptor: passDesc) else { return }
        enc.setViewport(MTLViewport(originX: 0, originY: 0, width: Double(targetTexture.width), height: Double(targetTexture.height), znear: 0, zfar: 1))

        if let loaded = textures(for: scene, project: project, keepIDs: keepIDs) {
            let normT = Float(min(max(localTime / max(0.2, scene.duration), 0.0), 1.0))
            let cam = evaluateChoreography(scene.choreography, t: normT, time: Float(globalTime))
            let reactive = project.audioPlan.evaluateImpactImpulse(at: globalTime)
            let intensity = scene.intensity.multiplier

            // Deterministic audio-driven trauma shake
            let shakeX = Float(sin(globalTime * 115.0)) * reactive.shakeAmp * intensity
            let shakeY = Float(cos(globalTime * 137.0 + 0.9)) * reactive.shakeAmp * intensity

            var u = MetalScene25DUniforms(
                camera: SIMD4<Float>(cam.panX, cam.panY, cam.zoom + reactive.punchZoom * intensity, cam.tiltRad),
                timing: SIMD4<Float>(Float(globalTime), Float(localTime), scene.depthStrength, intensity),
                bodyA: SIMD4<Float>(scene.anchors.hipPivot.x, scene.anchors.hipPivot.y, scene.anchors.chestCenter.x, scene.anchors.chestCenter.y),
                eyes: SIMD4<Float>(scene.anchors.leftEye.x, scene.anchors.leftEye.y, scene.anchors.rightEye.x, scene.anchors.rightEye.y),
                face: SIMD4<Float>(scene.anchors.tilakCenter.x, scene.anchors.tilakCenter.y, scene.anchors.faceCenter.x, scene.anchors.faceCenter.y),
                puppet: SIMD4<Float>(scene.anchors.faceRadius, scene.anchors.hasFace ? 1.0 : 0.0, 0.006, 0.007),
                fireAndRays: SIMD4<Float>(scene.vibe.fireColor.x, scene.vibe.fireColor.y, scene.vibe.fireColor.z, scene.vibe.defaultGodRayIntensity),
                rimAndEmbers: SIMD4<Float>(scene.vibe.rimColor.x, scene.vibe.rimColor.y, scene.vibe.rimColor.z, scene.vibe.defaultEmberIntensity),
                grade: SIMD4<Float>(scene.vibe.defaultMistOpacity, scene.vibe.defaultWarmth, scene.vibe.defaultContrast, 0.40),
                reactive: SIMD4<Float>(reactive.auraFlare, shakeX, shakeY, aspect)
            )

            enc.setRenderPipelineState(scenePipeline)
            enc.setVertexBuffer(meshVertexBuffer, offset: 0, index: 0)
            enc.setVertexBytes(&u, length: MemoryLayout<MetalScene25DUniforms>.stride, index: 1)
            enc.setVertexTexture(loaded.depth, index: 0)

            enc.setFragmentBytes(&u, length: MemoryLayout<MetalScene25DUniforms>.stride, index: 1)
            enc.setFragmentTexture(loaded.color, index: 0)
            enc.setFragmentTexture(loaded.depth, index: 1)
            enc.drawIndexedPrimitives(
                type: .triangle,
                indexCount: meshIndexCount,
                indexType: .uint32,
                indexBuffer: meshIndexBuffer,
                indexBufferOffset: 0
            )
        }
        enc.endEncoding()
    }

    private func encodeSubtitleCue(
        _ cue: RasterizedCue,
        globalTime: Double,
        targetTexture: MTLTexture,
        commandBuffer: MTLCommandBuffer
    ) {
        guard !cue.wordInstances.isEmpty else { return }
        let passDesc = MTLRenderPassDescriptor()
        passDesc.colorAttachments[0].texture = targetTexture
        passDesc.colorAttachments[0].loadAction = .load
        passDesc.colorAttachments[0].storeAction = .store

        guard let enc = commandBuffer.makeRenderCommandEncoder(descriptor: passDesc) else { return }
        enc.setViewport(MTLViewport(originX: 0, originY: 0, width: Double(targetTexture.width), height: Double(targetTexture.height), znear: 0, zfar: 1))

        var subU = MetalSubtitleUniforms(
            frame: SIMD4<Float>(Float(globalTime), Float(cue.startTime), 1.0 / Float(targetTexture.width), 1.0 / Float(targetTexture.height)),
            shadow: SIMD4<Float>(0.002, 0.018, 1.0, 0.0)
        )
        var instances = cue.wordInstances
        enc.setRenderPipelineState(subtitlePipeline)
        enc.setVertexBytes(&instances, length: instances.count * MemoryLayout<MetalWordInstance>.stride, index: 0)
        enc.setVertexBytes(&subU, length: MemoryLayout<MetalSubtitleUniforms>.stride, index: 1)
        enc.setFragmentTexture(cue.texture, index: 0)
        enc.setFragmentBytes(&subU, length: MemoryLayout<MetalSubtitleUniforms>.stride, index: 1)
        enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: instances.count)
        enc.endEncoding()
    }

    private func evaluateChoreography(_ mode: CameraChoreography, t: Float, time: Float) -> (panX: Float, panY: Float, zoom: Float, tiltRad: Float) {
        let ease = t < 0.5 ? 4.0 * t * t * t : 1.0 - pow(-2.0 * t + 2.0, 3.0) / 2.0
        switch mode {
        case .slowPushIn:
            return (sin(time * 0.5) * 0.008, -0.015 + ease * 0.025, 1.06 + ease * 0.14, 0.0)
        case .heroOrbit:
            return (-0.045 + ease * 0.09, -0.01 + sin(t * 3.14159) * 0.018, 1.08 + ease * 0.10, (-0.8 + ease * 1.6) * .pi / 180.0)
        case .dramaticPunch:
            let punch = 1.0 - pow(1.0 - t, 4.2)
            return (0.0, -0.01 + punch * 0.02, 1.04 + punch * 0.22, (sin(t * 6.28) * 1.1) * .pi / 180.0)
        case .lowAngleTiltUp:
            return (0.0, 0.045 - ease * 0.085, 1.10 + ease * 0.08, 0.0)
        case .parallaxDrift:
            return (0.045 - ease * 0.09, 0.012 - ease * 0.024, 1.10 + sin(t * 3.14159) * 0.05, (0.6 - ease * 1.2) * .pi / 180.0)
        case .vertigoDolly:
            return (0.0, 0.0, 1.22 - ease * 0.15, (-0.5 + ease * 1.0) * .pi / 180.0)
        }
    }
}
