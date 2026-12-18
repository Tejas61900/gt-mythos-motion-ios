import Foundation
import Metal
import MetalKit
import UIKit
import simd

struct MetalLayerUniforms {
    var geom: SIMD4<Float>
    var transform: SIMD4<Float>
    var camera: SIMD4<Float>
    var parallax: SIMD4<Float>
}

struct MetalAuraUniforms {
    var colorAndIntensity: SIMD4<Float>
    var params: SIMD4<Float>
    var view: SIMD4<Float>
}

struct MetalEmberUniforms {
    var params: SIMD4<Float>
    var view: SIMD4<Float>
}

struct MetalMistUniforms {
    var params: SIMD4<Float>
    var view: SIMD4<Float>
}

struct MetalGradeUniforms {
    var grade: SIMD4<Float>
    var finish: SIMD4<Float>
}

final class MetalSceneRenderer {
    let device: MTLDevice
    let commandQueue: MTLCommandQueue

    private let layerPipelineNormal: MTLRenderPipelineState
    private let layerPipelineScreen: MTLRenderPipelineState
    private let layerPipelineAdd: MTLRenderPipelineState
    private let auraPipeline: MTLRenderPipelineState
    private let emberPipeline: MTLRenderPipelineState
    private let mistPipeline: MTLRenderPipelineState
    private let gradePipeline: MTLRenderPipelineState

    private let lock = NSLock()
    private var layerTextures: [LayerSlot: MTLTexture] = [:]
    private var intermediateTexture: MTLTexture?
    private var intermediateSize: (Int, Int) = (0, 0)

    init?(device: MTLDevice? = MTLCreateSystemDefaultDevice()) {
        guard let device = device,
              let queue = device.makeCommandQueue(),
              let library = device.makeDefaultLibrary() else {
            return nil
        }
        self.device = device
        self.commandQueue = queue

        do {
            guard let fullVert = library.makeFunction(name: "fullscreenVertex"),
                  let layerVert = library.makeFunction(name: "layerVertex"),
                  let layerFrag = library.makeFunction(name: "layerFragment"),
                  let auraFrag = library.makeFunction(name: "divineAuraFragment"),
                  let emberFrag = library.makeFunction(name: "embersFragment"),
                  let mistFrag = library.makeFunction(name: "mistFragment"),
                  let gradeFrag = library.makeFunction(name: "gradeAndVignetteFragment") else {
                return nil
            }

            self.layerPipelineNormal = try Self.makePipeline(
                device: device, vertex: layerVert, fragment: layerFrag,
                blend: .normal
            )
            self.layerPipelineScreen = try Self.makePipeline(
                device: device, vertex: layerVert, fragment: layerFrag,
                blend: .screen
            )
            self.layerPipelineAdd = try Self.makePipeline(
                device: device, vertex: layerVert, fragment: layerFrag,
                blend: .add
            )
            self.auraPipeline = try Self.makePipeline(
                device: device, vertex: fullVert, fragment: auraFrag,
                blend: .add
            )
            self.emberPipeline = try Self.makePipeline(
                device: device, vertex: fullVert, fragment: emberFrag,
                blend: .add
            )
            self.mistPipeline = try Self.makePipeline(
                device: device, vertex: fullVert, fragment: mistFrag,
                blend: .normal
            )
            self.gradePipeline = try Self.makePipeline(
                device: device, vertex: fullVert, fragment: gradeFrag,
                blend: .opaque
            )
        } catch {
            return nil
        }
    }

    private enum PipelineBlend {
        case opaque
        case normal
        case screen
        case add
    }

    private static func makePipeline(
        device: MTLDevice,
        vertex: MTLFunction,
        fragment: MTLFunction,
        blend: PipelineBlend
    ) throws -> MTLRenderPipelineState {
        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = vertex
        desc.fragmentFunction = fragment
        let att = desc.colorAttachments[0]!
        att.pixelFormat = .bgra8Unorm

        switch blend {
        case .opaque:
            att.isBlendingEnabled = false
        case .normal:
            att.isBlendingEnabled = true
            att.rgbBlendOperation = .add
            att.alphaBlendOperation = .add
            att.sourceRGBBlendFactor = .one
            att.destinationRGBBlendFactor = .oneMinusSourceAlpha
            att.sourceAlphaBlendFactor = .one
            att.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        case .screen:
            att.isBlendingEnabled = true
            att.rgbBlendOperation = .add
            att.alphaBlendOperation = .add
            att.sourceRGBBlendFactor = .one
            att.destinationRGBBlendFactor = .oneMinusSourceColor
            att.sourceAlphaBlendFactor = .one
            att.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        case .add:
            att.isBlendingEnabled = true
            att.rgbBlendOperation = .add
            att.alphaBlendOperation = .add
            att.sourceRGBBlendFactor = .one
            att.destinationRGBBlendFactor = .one
            att.sourceAlphaBlendFactor = .one
            att.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        }

        return try device.makeRenderPipelineState(descriptor: desc)
    }

    // MARK: - Texture Management

    func setImage(_ image: UIImage?, for slot: LayerSlot) {
        let texture = image.flatMap { makePremultipliedTexture(from: $0, maxDimension: 2048) }
        lock.lock()
        if let texture {
            layerTextures[slot] = texture
        } else {
            layerTextures.removeValue(forKey: slot)
        }
        lock.unlock()
    }

    func clearAllTextures() {
        lock.lock()
        layerTextures.removeAll()
        lock.unlock()
    }

    func hasTexture(for slot: LayerSlot) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return layerTextures[slot] != nil
    }

    private func textureSnapshot() -> [LayerSlot: MTLTexture] {
        lock.lock()
        defer { lock.unlock() }
        return layerTextures
    }

    /// Normalizes EXIF orientation, caps dimensions for iPhone 14 RAM safety, and uploads premultiplied RGBA8Unorm texture.
    private func makePremultipliedTexture(from image: UIImage, maxDimension: CGFloat) -> MTLTexture? {
        let origSize = image.size
        guard origSize.width > 0, origSize.height > 0 else { return nil }

        let scaleFactor = min(1.0, maxDimension / max(origSize.width, origSize.height))
        let targetWidth = max(2, Int((origSize.width * scaleFactor).rounded()))
        let targetHeight = max(2, Int((origSize.height * scaleFactor).rounded()))

        let bytesPerRow = targetWidth * 4
        var rawData = [UInt8](repeating: 0, count: bytesPerRow * targetHeight)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue

        guard let context = CGContext(
            data: &rawData,
            width: targetWidth,
            height: targetHeight,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }

        // Draw UIImage into CGContext using UIGraphicsPushContext so EXIF orientation is respected cleanly
        context.clear(CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight))
        context.translateBy(x: 0, y: CGFloat(targetHeight))
        context.scaleBy(x: 1.0, y: -1.0)
        UIGraphicsPushContext(context)
        image.draw(in: CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight))
        UIGraphicsPopContext()

        let texDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm,
            width: targetWidth,
            height: targetHeight,
            mipmapped: false
        )
        texDesc.usage = [.shaderRead]
        texDesc.storageMode = .shared

        guard let texture = device.makeTexture(descriptor: texDesc) else { return nil }
        texture.replace(
            region: MTLRegionMake2D(0, 0, targetWidth, targetHeight),
            mipmapLevel: 0,
            withBytes: rawData,
            bytesPerRow: bytesPerRow
        )
        return texture
    }

    private func ensureIntermediateTexture(width: Int, height: Int) -> MTLTexture? {
        if let existing = intermediateTexture, intermediateSize == (width, height) {
            return existing
        }
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: width,
            height: height,
            mipmapped: false
        )
        desc.usage = [.renderTarget, .shaderRead]
        desc.storageMode = .private
        let tex = device.makeTexture(descriptor: desc)
        intermediateTexture = tex
        intermediateSize = (width, height)
        return tex
    }

    // MARK: - Frame Rendering (Shared by Real-Time Preview & Deterministic Offline Export)

    func encodeFrame(
        project: MotionProject,
        elapsedTime: Double,
        targetTexture: MTLTexture,
        commandBuffer: MTLCommandBuffer
    ) {
        let width = targetTexture.width
        let height = targetTexture.height
        guard width > 0, height > 0 else { return }
        guard let sceneTex = ensureIntermediateTexture(width: width, height: height) else { return }

        let canvasAspect = Float(width) / Float(height)
        let duration = max(0.1, project.duration)
        let normalizedT = min(max(elapsedTime / duration, 0.0), 1.0)
        let camEval = project.camera.evaluate(normalizedTime: normalizedT, elapsedSeconds: elapsedTime)
        let camKF = camEval.keyframe

        let textures = textureSnapshot()

        // PASS 1: Render 2.5D Layers + Mythological VFX into intermediate scene texture
        let scenePassDesc = MTLRenderPassDescriptor()
        scenePassDesc.colorAttachments[0].texture = sceneTex
        scenePassDesc.colorAttachments[0].loadAction = .clear
        scenePassDesc.colorAttachments[0].storeAction = .store
        scenePassDesc.colorAttachments[0].clearColor = MTLClearColor(red: 0.03, green: 0.025, blue: 0.04, alpha: 1.0)

        if let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: scenePassDesc) {
            encoder.setViewport(MTLViewport(
                originX: 0, originY: 0,
                width: Double(width), height: Double(height),
                znear: 0, zfar: 1
            ))

            // 1. Background layer
            drawLayer(
                slot: .background, project: project, textures: textures,
                canvasAspect: canvasAspect, elapsedTime: elapsedTime,
                camKF: camKF, shakeX: camEval.shakeX, shakeY: camEval.shakeY,
                encoder: encoder
            )

            // 2. Midground / Prop layer
            drawLayer(
                slot: .midground, project: project, textures: textures,
                canvasAspect: canvasAspect, elapsedTime: elapsedTime,
                camKF: camKF, shakeX: camEval.shakeX, shakeY: camEval.shakeY,
                encoder: encoder
            )

            // 3. Divine Aura behind Subject
            if project.vfx.auraEnabled && project.vfx.auraIntensity > 0.005 {
                let rgb = project.vfx.auraColor.rgb
                var auraU = MetalAuraUniforms(
                    colorAndIntensity: SIMD4<Float>(rgb.x, rgb.y, rgb.z, Float(project.vfx.auraIntensity)),
                    params: SIMD4<Float>(0.0, Float(project.vfx.auraCenterY), Float(project.vfx.auraRadius), Float(elapsedTime)),
                    view: SIMD4<Float>(canvasAspect, Float(camKF.zoom), Float(camKF.panX), Float(camKF.panY))
                )
                encoder.setRenderPipelineState(auraPipeline)
                encoder.setFragmentBytes(&auraU, length: MemoryLayout<MetalAuraUniforms>.stride, index: 0)
                encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            }

            // 4. Subject / Character layer
            drawLayer(
                slot: .subject, project: project, textures: textures,
                canvasAspect: canvasAspect, elapsedTime: elapsedTime,
                camKF: camKF, shakeX: camEval.shakeX, shakeY: camEval.shakeY,
                encoder: encoder
            )

            // 5. Foreground layer
            drawLayer(
                slot: .foreground, project: project, textures: textures,
                canvasAspect: canvasAspect, elapsedTime: elapsedTime,
                camKF: camKF, shakeX: camEval.shakeX, shakeY: camEval.shakeY,
                encoder: encoder
            )

            // 6. Rising Glowing Embers
            if project.vfx.embersEnabled && project.vfx.embersIntensity > 0.005 {
                var emberU = MetalEmberUniforms(
                    params: SIMD4<Float>(Float(elapsedTime), Float(project.vfx.embersIntensity), Float(project.vfx.embersSpeed), canvasAspect),
                    view: SIMD4<Float>(Float(camKF.panX), Float(camKF.panY), Float(camKF.zoom), 0.0)
                )
                encoder.setRenderPipelineState(emberPipeline)
                encoder.setFragmentBytes(&emberU, length: MemoryLayout<MetalEmberUniforms>.stride, index: 0)
                encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            }

            // 7. Volumetric Mist / Smoke Drift
            if project.vfx.mistEnabled && project.vfx.mistOpacity > 0.005 {
                var mistU = MetalMistUniforms(
                    params: SIMD4<Float>(Float(elapsedTime), Float(project.vfx.mistOpacity), Float(project.vfx.mistSpeed), canvasAspect),
                    view: SIMD4<Float>(Float(camKF.panX), Float(camKF.panY), Float(camKF.zoom), 0.0)
                )
                encoder.setRenderPipelineState(mistPipeline)
                encoder.setFragmentBytes(&mistU, length: MemoryLayout<MetalMistUniforms>.stride, index: 0)
                encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            }

            encoder.endEncoding()
        }

        // PASS 2: Final Color Grade & Vignette into destination targetTexture
        let finalPassDesc = MTLRenderPassDescriptor()
        finalPassDesc.colorAttachments[0].texture = targetTexture
        finalPassDesc.colorAttachments[0].loadAction = .dontCare
        finalPassDesc.colorAttachments[0].storeAction = .store

        if let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: finalPassDesc) {
            encoder.setViewport(MTLViewport(
                originX: 0, originY: 0,
                width: Double(width), height: Double(height),
                znear: 0, zfar: 1
            ))
            var gradeU = MetalGradeUniforms(
                grade: SIMD4<Float>(
                    Float(project.vfx.exposure),
                    Float(project.vfx.contrast),
                    Float(project.vfx.saturation),
                    Float(project.vfx.warmth)
                ),
                finish: SIMD4<Float>(
                    Float(project.vfx.vignetteIntensity),
                    canvasAspect,
                    Float(elapsedTime),
                    0.0
                )
            )
            encoder.setRenderPipelineState(gradePipeline)
            encoder.setFragmentTexture(sceneTex, index: 0)
            encoder.setFragmentBytes(&gradeU, length: MemoryLayout<MetalGradeUniforms>.stride, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            encoder.endEncoding()
        }
    }

    private func drawLayer(
        slot: LayerSlot,
        project: MotionProject,
        textures: [LayerSlot: MTLTexture],
        canvasAspect: Float,
        elapsedTime: Double,
        camKF: CameraKeyframe,
        shakeX: Double,
        shakeY: Double,
        encoder: MTLRenderCommandEncoder
    ) {
        let cfg = project.layer(for: slot)
        guard cfg.isVisible, cfg.opacity > 0.005, let tex = textures[slot] else { return }

        let texAspect = Float(tex.width) / Float(max(1, tex.height))
        let halfW: Float
        let halfH: Float
        if slot.usesCoverFit {
            // Cover the 9:16 canvas completely
            if texAspect > canvasAspect {
                halfH = 1.0
                halfW = texAspect
            } else {
                halfW = canvasAspect
                halfH = canvasAspect / max(0.01, texAspect)
            }
        } else {
            // Fit inside 9:16 canvas width cleanly at scale 1.0
            if texAspect > canvasAspect {
                halfW = canvasAspect
                halfH = canvasAspect / max(0.01, texAspect)
            } else {
                halfH = 1.0
                halfW = texAspect
            }
        }

        // Subtle idle breathing / floating oscillation
        let breathWave = sin(elapsedTime * cfg.breathingSpeed * 2.0 * .pi)
        let breathScale = 1.0 + breathWave * cfg.breathingAmplitude
        let breathOffsetY = breathWave * cfg.breathingAmplitude * 0.45

        var uniforms = MetalLayerUniforms(
            geom: SIMD4<Float>(halfW, halfH, canvasAspect, Float(cfg.scale * breathScale)),
            transform: SIMD4<Float>(
                Float(cfg.positionX) * canvasAspect,
                Float(cfg.positionY + breathOffsetY),
                Float(cfg.rotationDegrees * .pi / 180.0),
                Float(cfg.opacity)
            ),
            camera: SIMD4<Float>(
                Float(camKF.panX) * canvasAspect,
                Float(camKF.panY),
                Float(camKF.zoom),
                Float(camKF.tiltDegrees * .pi / 180.0)
            ),
            parallax: SIMD4<Float>(
                Float(cfg.zDepth),
                Float(shakeX) * canvasAspect,
                Float(shakeY),
                0.0
            )
        )

        let pipeline: MTLRenderPipelineState
        switch cfg.blendMode {
        case .normal: pipeline = layerPipelineNormal
        case .screen: pipeline = layerPipelineScreen
        case .add: pipeline = layerPipelineAdd
        }

        encoder.setRenderPipelineState(pipeline)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<MetalLayerUniforms>.stride, index: 0)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<MetalLayerUniforms>.stride, index: 0)
        encoder.setFragmentTexture(tex, index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
    }
}
