import Foundation
import CoreText
import CoreGraphics
import Metal
import UIKit
import simd

struct MetalWordInstance {
    var screenRect: SIMD4<Float>
    var uvRect: SIMD4<Float>
    var timing: SIMD4<Float>
}

struct MetalSubtitleUniforms {
    var frame: SIMD4<Float>
    var shadow: SIMD4<Float>
}

struct RasterizedCue {
    let cacheKey: String
    let startTime: Double
    let endTime: Double
    let texture: MTLTexture
    let wordInstances: [MetalWordInstance]
}

/// Shapes complete Hindi Devanagari & Hinglish phrases via CoreText (preserving conjuncts, matras, and continuous shirorekha),
/// slices word UV quads strictly between word spaces, and packs (R=fill, G=stroke) into a compact RG8Unorm Metal texture.
final class DevanagariSubtitleRenderer {
    private let device: MTLDevice
    private var cachedCue: RasterizedCue?
    private var cachedHook: RasterizedCue?
    private let font: CTFont

    init(device: MTLDevice) {
        self.device = device
        // Kohinoor Devanagari Semibold is built into iOS 16+ and renders Devanagari conjuncts & shirorekha cleanly
        if let devaFont = UIFont(name: "KohinoorDevanagari-Semibold", size: 68) {
            self.font = devaFont as CTFont
        } else {
            self.font = UIFont.systemFont(ofSize: 68, weight: .heavy) as CTFont
        }
    }

    func clearCache() {
        cachedCue = nil
        cachedHook = nil
    }

    private func makeCacheKey(id: String, canvasSize: CGSize) -> String {
        "\(id)@\(Int(canvasSize.width.rounded()))x\(Int(canvasSize.height.rounded()))"
    }

    func activeCue(for track: SubtitleTrack?, at time: Double, canvasSize: CGSize) -> RasterizedCue? {
        guard let track = track else { return nil }
        let timeMs = Int((time * 1000.0).rounded())
        guard let cue = track.cues.first(where: { timeMs >= $0.startMs && timeMs <= $0.endMs }) else {
            return nil
        }
        let key = makeCacheKey(id: cue.id, canvasSize: canvasSize)
        if let cached = cachedCue, cached.cacheKey == key {
            return cached
        }
        let rasterized = rasterize(
            cacheKey: key,
            text: cue.fullText,
            words: cue.words,
            startTime: Double(cue.startMs) / 1000.0,
            endTime: Double(cue.endMs) / 1000.0,
            yNormalized: 0.76,
            canvasSize: canvasSize
        )
        cachedCue = rasterized
        return rasterized
    }

    func activeHook(for track: SubtitleTrack?, at time: Double, canvasSize: CGSize) -> RasterizedCue? {
        guard let track = track,
              let hookText = track.hookText, !hookText.isEmpty else { return nil }
        let hookDur = track.hookDurationSec ?? 3.5
        guard time >= 0.0 && time <= hookDur else { return nil }

        let key = makeCacheKey(id: "hook_\(hookText)", canvasSize: canvasSize)
        if let cached = cachedHook, cached.cacheKey == key {
            return cached
        }
        let word = SubtitleWord(text: hookText, startMs: 0, endMs: Int(hookDur * 1000.0), emphasis: true)
        let rasterized = rasterize(
            cacheKey: key,
            text: hookText,
            words: [word],
            startTime: 0.0,
            endTime: hookDur,
            yNormalized: 0.16,
            canvasSize: canvasSize
        )
        cachedHook = rasterized
        return rasterized
    }

    private func rasterize(
        cacheKey: String,
        text: String,
        words: [SubtitleWord],
        startTime: Double,
        endTime: Double,
        yNormalized: CGFloat,
        canvasSize: CGSize
    ) -> RasterizedCue? {
        let texW = 960
        let texH = 220
        let padX: CGFloat = 28

        let fillAttrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): UIColor.white.cgColor
        ]
        let strokeAttrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): UIColor.white.cgColor,
            NSAttributedString.Key(kCTStrokeColorAttributeName as String): UIColor.white.cgColor,
            NSAttributedString.Key(kCTStrokeWidthAttributeName as String): 14.0
        ]

        let fillAttrStr = NSAttributedString(string: text, attributes: fillAttrs)
        let strokeAttrStr = NSAttributedString(string: text, attributes: strokeAttrs)

        let fillLine = CTLineCreateWithAttributedString(fillAttrStr)
        let strokeLine = CTLineCreateWithAttributedString(strokeAttrStr)

        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let lineWidth = CGFloat(CTLineGetTypographicBounds(fillLine, &ascent, &descent, &leading))

        let availW = CGFloat(texW) - padX * 2.0
        let drawScale = lineWidth > availW ? (availW / max(1.0, lineWidth)) : 1.0
        let scaledWidth = lineWidth * drawScale
        let originX = (CGFloat(texW) - scaledWidth) * 0.5
        let baselineY = (CGFloat(texH) - (ascent + descent) * drawScale) * 0.5 + descent * drawScale

        guard let fillBytes = renderGrayscaleMask(width: texW, height: texH, line: fillLine, originX: originX, baselineY: baselineY, scale: drawScale),
              let strokeBytes = renderGrayscaleMask(width: texW, height: texH, line: strokeLine, originX: originX, baselineY: baselineY, scale: drawScale) else {
            return nil
        }

        // Pack (R = fill, G = stroke) into compact RG8Unorm texture
        let pixelCount = texW * texH
        var rgBytes = [UInt8](repeating: 0, count: pixelCount * 2)
        for i in 0..<pixelCount {
            rgBytes[i * 2] = fillBytes[i]
            rgBytes[i * 2 + 1] = strokeBytes[i]
        }

        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rg8Unorm, width: texW, height: texH, mipmapped: false)
        desc.usage = [.shaderRead]
        desc.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: desc) else { return nil }
        texture.replace(region: MTLRegionMake2D(0, 0, texW, texH), mipmapLevel: 0, withBytes: rgBytes, bytesPerRow: texW * 2)

        // Compute per-word UV slices strictly at word boundaries (zero Devanagari ligature breakage)
        let nsText = text as NSString
        var searchLoc = 0
        var instances: [MetalWordInstance] = []

        let canvasScale = Float(canvasSize.width) / 1080.0
        let destTotalW = Float(texW) * canvasScale
        let destTotalH = Float(texH) * canvasScale
        let destOriginX = (Float(canvasSize.width) - destTotalW) * 0.5
        let destOriginY = Float(canvasSize.height) * Float(yNormalized) - destTotalH * 0.5

        for word in words {
            let searchRange = NSRange(location: searchLoc, length: max(0, nsText.length - searchLoc))
            let found = nsText.range(of: word.text, options: [], range: searchRange)
            if found.location != NSNotFound {
                searchLoc = NSMaxRange(found)
                let startOff = CTLineGetOffsetForStringIndex(fillLine, found.location, nil)
                let endOff = CTLineGetOffsetForStringIndex(fillLine, NSMaxRange(found), nil)
                let x0 = max(0.0, originX + startOff * drawScale - 6.0)
                let x1 = min(CGFloat(texW), originX + endOff * drawScale + 6.0)
                let u0 = Float(x0 / CGFloat(texW))
                let u1 = Float(x1 / CGFloat(texW))

                let sx = destOriginX + u0 * destTotalW
                let sw = max(4.0, (u1 - u0) * destTotalW)

                instances.append(MetalWordInstance(
                    screenRect: SIMD4<Float>(sx, destOriginY, sw, destTotalH),
                    uvRect: SIMD4<Float>(u0, 0.0, u1, 1.0),
                    timing: SIMD4<Float>(
                        Float(word.startMs) / 1000.0,
                        Float(word.endMs) / 1000.0,
                        (word.emphasis == true) ? 1.0 : 0.0,
                        0.0
                    )
                ))
            }
        }

        if instances.isEmpty {
            instances.append(MetalWordInstance(
                screenRect: SIMD4<Float>(destOriginX, destOriginY, destTotalW, destTotalH),
                uvRect: SIMD4<Float>(0, 0, 1, 1),
                timing: SIMD4<Float>(Float(startTime), Float(endTime), 1.0, 0.0)
            ))
        }

        return RasterizedCue(
            cacheKey: cacheKey,
            startTime: startTime,
            endTime: endTime,
            texture: texture,
            wordInstances: instances
        )
    }

    private func renderGrayscaleMask(
        width: Int,
        height: Int,
        line: CTLine,
        originX: CGFloat,
        baselineY: CGFloat,
        scale: CGFloat
    ) -> [UInt8]? {
        var bytes = [UInt8](repeating: 0, count: width * height)
        let colorSpace = CGColorSpaceCreateDeviceGray()
        guard let ctx = CGContext(
            data: &bytes,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            return nil
        }
        ctx.clear(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.setLineJoin(.round)
        ctx.translateBy(x: originX, y: baselineY)
        ctx.scaleBy(x: scale, y: scale)
        ctx.textPosition = .zero
        CTLineDraw(line, ctx)
        return bytes
    }
}
