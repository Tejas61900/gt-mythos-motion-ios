import Foundation
import UIKit
import Vision
import CoreImage
import simd

/// Runs one-time on-device Apple Vision analysis on a flat scene image:
/// 1. Extracts 3-tier character anchors (Face Landmarks -> Anatomical Extrapolation -> Silhouette Fallback)
/// 2. Generates a clean 2.5D hybrid depth map (Foreground Instance / Person Segmentation + Saliency + Vertical Depth Ramp)
enum SmartSceneAnalyzer {
    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    static func analyze(image: UIImage) -> (anchors: CharacterAnchors, depthImage: UIImage) {
        guard let cgImage = normalizedCGImage(from: image, maxDimension: 1024) else {
            return (CharacterAnchors(), fallbackDepthImage())
        }

        let anchors = detectAnchors(in: cgImage)
        let depthImage = generateHybridDepthMap(in: cgImage, anchors: anchors)
        return (anchors, depthImage)
    }

    private static func normalizedCGImage(from image: UIImage, maxDimension: CGFloat) -> CGImage? {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return nil }
        let scale = min(1.0, maxDimension / max(size.width, size.height))
        let target = CGSize(width: max(16, (size.width * scale).rounded()), height: max(16, (size.height * scale).rounded()))
        let renderer = UIGraphicsImageRenderer(size: target)
        let normalized = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        return normalized.cgImage
    }

    // MARK: - 3-Tier Vision Auto-Anchoring

    private static func detectAnchors(in cgImage: CGImage) -> CharacterAnchors {
        var anchors = CharacterAnchors()
        let handler = VNImageRequestHandler(cgImage: cgImage, orientation: .up, options: [:])

        let faceReq = VNDetectFaceLandmarksRequest()
        try? handler.perform([faceReq])

        if let face = faceReq.results?.max(by: { ($0.boundingBox.width * $0.boundingBox.height) < ($1.boundingBox.width * $1.boundingBox.height) }) {
            let box = face.boundingBox
            // Convert Vision bottom-left origin to Metal top-left UV [0..1]
            let faceCenterX = Float(box.midX)
            let faceCenterY = Float(1.0 - box.midY)
            let faceH = Float(box.height)
            let faceW = Float(box.width)

            anchors.hasFace = true
            anchors.faceCenter = SIMD2<Float>(faceCenterX, faceCenterY)
            anchors.faceRadius = max(0.08, max(faceW, faceH) * 0.58)

            if let landmarks = face.landmarks,
               let leftEyePts = landmarks.leftEye?.normalizedPoints, !leftEyePts.isEmpty,
               let rightEyePts = landmarks.rightEye?.normalizedPoints, !rightEyePts.isEmpty {
                let lAvg = averagePoint(leftEyePts)
                let rAvg = averagePoint(rightEyePts)
                let lUV = SIMD2<Float>(Float(box.origin.x + lAvg.x * box.width), Float(1.0 - (box.origin.y + lAvg.y * box.height)))
                let rUV = SIMD2<Float>(Float(box.origin.x + rAvg.x * box.width), Float(1.0 - (box.origin.y + rAvg.y * box.height)))
                anchors.leftEye = lUV
                anchors.rightEye = rUV
                let eyeMid = (lUV + rUV) * 0.5
                let eyeDist = max(0.02, simd_distance(lUV, rUV))
                anchors.tilakCenter = SIMD2<Float>(eyeMid.x, max(0.02, eyeMid.y - eyeDist * 0.55))
            } else {
                anchors.leftEye = SIMD2<Float>(faceCenterX - faceW * 0.22, faceCenterY - faceH * 0.08)
                anchors.rightEye = SIMD2<Float>(faceCenterX + faceW * 0.22, faceCenterY - faceH * 0.08)
                anchors.tilakCenter = SIMD2<Float>(faceCenterX, faceCenterY - faceH * 0.22)
            }

            // Tier 2 anatomical extrapolation from face box
            let chinY = Float(1.0 - box.minY)
            anchors.chestCenter = SIMD2<Float>(faceCenterX, min(0.82, chinY + faceH * 0.95))
            anchors.chestRadii = SIMD2<Float>(max(0.14, faceW * 1.15), max(0.12, faceH * 0.85))
            anchors.hipPivot = SIMD2<Float>(faceCenterX, min(0.96, chinY + faceH * 2.5))
            return anchors
        }

        // Tier 3 Fallback: Attention saliency center (works on Ganesha, Hanuman, silhouettes, temples)
        let salReq = VNGenerateAttentionBasedSaliencyImageRequest()
        try? handler.perform([salReq])
        if let sal = salReq.results?.first, let salientObj = sal.salientObjects?.first {
            let b = salientObj.boundingBox
            let cx = Float(b.midX)
            let topY = Float(1.0 - b.maxY)
            let botY = Float(1.0 - b.minY)
            anchors.hasFace = false
            anchors.chestCenter = SIMD2<Float>(cx, topY + (botY - topY) * 0.42)
            anchors.hipPivot = SIMD2<Float>(cx, min(0.95, botY - 0.06))
            anchors.faceCenter = SIMD2<Float>(cx, topY + (botY - topY) * 0.22)
        }
        return anchors
    }

    private static func averagePoint(_ pts: [CGPoint]) -> CGPoint {
        var sx: CGFloat = 0
        var sy: CGFloat = 0
        for p in pts {
            sx += p.x
            sy += p.y
        }
        let n = CGFloat(max(1, pts.count))
        return CGPoint(x: sx / n, y: sy / n)
    }

    // MARK: - Hybrid On-Device 2.5D Depth Map Generator

    private static func generateHybridDepthMap(in cgImage: CGImage, anchors: CharacterAnchors) -> UIImage {
        let width = 360
        let height = 640
        let handler = VNImageRequestHandler(cgImage: cgImage, orientation: .up, options: [:])

        var fgMaskCI: CIImage?

        if #available(iOS 17.0, *) {
            let fgReq = VNGenerateForegroundInstanceMaskRequest()
            if (try? handler.perform([fgReq])) != nil,
               let obs = fgReq.results?.first,
               !obs.allInstances.isEmpty,
               let maskBuf = try? obs.generateScaledMaskForImage(forInstances: obs.allInstances, from: handler) {
                fgMaskCI = CIImage(cvPixelBuffer: maskBuf)
            }
        }

        if fgMaskCI == nil {
            let personReq = VNGeneratePersonSegmentationRequest()
            personReq.qualityLevel = .balanced
            personReq.outputPixelFormat = kCVPixelFormatType_OneComponent8
            if (try? handler.perform([personReq])) != nil,
               let obs = personReq.results?.first {
                fgMaskCI = CIImage(cvPixelBuffer: obs.pixelBuffer)
            }
        }

        // Render base atmospheric depth ramp (far sky top -> closer ground bottom) + foreground mask blend
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: height))
        return renderer.image { ctx in
            let cg = ctx.cgContext
            let bgColors = [
                UIColor(white: 0.14, alpha: 1.0).cgColor,
                UIColor(white: 0.26, alpha: 1.0).cgColor,
                UIColor(white: 0.48, alpha: 1.0).cgColor
            ] as CFArray
            if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceGray(), colors: bgColors, locations: [0.0, 0.55, 1.0]) {
                cg.drawLinearGradient(grad, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: height), options: [])
            }

            if let maskCI = fgMaskCI {
                // Gently blur mask to prevent hard staircase edges during 2.5D vertex displacement
                let blurred = maskCI
                    .clampedToExtent()
                    .applyingGaussianBlur(sigma: 4.5)
                    .cropped(to: maskCI.extent)
                if let maskCG = ciContext.createCGImage(blurred, from: blurred.extent) {
                    // Use UIImage.draw inside UIGraphicsImageRenderer so the top-left UIKit coordinate
                    // system draws the Vision mask right-side up (CGContext.draw would flip it upside-down).
                    UIImage(cgImage: maskCG).draw(
                        in: CGRect(x: 0, y: 0, width: width, height: height),
                        blendMode: .lighten,
                        alpha: 0.88
                    )
                }
            } else {
                // Soft radial subject depth dome centered on detected anchor
                let cx = CGFloat(anchors.chestCenter.x) * CGFloat(width)
                let cy = CGFloat(anchors.chestCenter.y) * CGFloat(height)
                let domeColors = [
                    UIColor(white: 0.85, alpha: 0.85).cgColor,
                    UIColor(white: 0.45, alpha: 0.35).cgColor,
                    UIColor(white: 0.15, alpha: 0.0).cgColor
                ] as CFArray
                if let rad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceGray(), colors: domeColors, locations: [0.0, 0.55, 1.0]) {
                    cg.drawRadialGradient(
                        rad,
                        startCenter: CGPoint(x: cx, y: cy),
                        startRadius: 20,
                        endCenter: CGPoint(x: cx, y: cy),
                        endRadius: CGFloat(width) * 0.72,
                        options: []
                    )
                }
            }
        }
    }

    private static func fallbackDepthImage() -> UIImage {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 180, height: 320))
        return renderer.image { ctx in
            UIColor(white: 0.4, alpha: 1.0).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 180, height: 320))
        }
    }
}
