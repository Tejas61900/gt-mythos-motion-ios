import UIKit

enum DemoSceneGenerator {
    /// Generates a 4-layer procedural mythological demo scene (9:16) so users can test motion & VFX immediately.
    static func generateDemoLayers() -> [LayerSlot: UIImage] {
        return [
            .background: makeBackground(),
            .midground: makeMidground(),
            .subject: makeSubject(),
            .foreground: makeForeground()
        ]
    }

    private static func makeBackground() -> UIImage {
        let size = CGSize(width: 720, height: 1280)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { ctx in
            let cg = ctx.cgContext
            let colors = [
                UIColor(red: 0.05, green: 0.03, blue: 0.14, alpha: 1.0).cgColor,
                UIColor(red: 0.16, green: 0.07, blue: 0.18, alpha: 1.0).cgColor,
                UIColor(red: 0.34, green: 0.13, blue: 0.08, alpha: 1.0).cgColor,
                UIColor(red: 0.08, green: 0.04, blue: 0.06, alpha: 1.0).cgColor
            ] as CFArray
            let locations: [CGFloat] = [0.0, 0.45, 0.78, 1.0]
            if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: locations) {
                cg.drawLinearGradient(grad, start: CGPoint(x: 360, y: 0), end: CGPoint(x: 360, y: 1280), options: [])
            }

            // Starfield
            UIColor(white: 1.0, alpha: 0.7).setFill()
            for i in 0..<75 {
                let fx = CGFloat((i * 97 + 31) % 720)
                let fy = CGFloat((i * 151 + 19) % 620)
                let r = CGFloat((i % 3) + 1)
                cg.fillEllipse(in: CGRect(x: fx, y: fy, width: r, height: r))
            }

            // Distant Himalayan mountain silhouette
            let mtn = UIBezierPath()
            mtn.move(to: CGPoint(x: 0, y: 1020))
            mtn.addLine(to: CGPoint(x: 130, y: 760))
            mtn.addLine(to: CGPoint(x: 260, y: 890))
            mtn.addLine(to: CGPoint(x: 380, y: 690))
            mtn.addLine(to: CGPoint(x: 520, y: 860))
            mtn.addLine(to: CGPoint(x: 640, y: 740))
            mtn.addLine(to: CGPoint(x: 720, y: 920))
            mtn.addLine(to: CGPoint(x: 720, y: 1280))
            mtn.addLine(to: CGPoint(x: 0, y: 1280))
            mtn.close()
            UIColor(red: 0.08, green: 0.04, blue: 0.11, alpha: 0.92).setFill()
            mtn.fill()
        }
    }

    private static func makeMidground() -> UIImage {
        let size = CGSize(width: 720, height: 1280)
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { ctx in
            let cg = ctx.cgContext
            // Ancient carved stone temple pillars flanking the center
            let pillarColor = UIColor(red: 0.14, green: 0.08, blue: 0.10, alpha: 0.95)
            pillarColor.setFill()
            cg.fill(CGRect(x: 42, y: 260, width: 78, height: 960))
            cg.fill(CGRect(x: 600, y: 260, width: 78, height: 960))
            // Capitals & stone arch
            cg.fill(CGRect(x: 24, y: 230, width: 114, height: 38))
            cg.fill(CGRect(x: 582, y: 230, width: 114, height: 38))
            cg.fill(CGRect(x: 0, y: 1090, width: 720, height: 190))

            // Subtle golden carved accents
            UIColor(red: 0.85, green: 0.58, blue: 0.22, alpha: 0.45).setStroke()
            cg.setLineWidth(3)
            cg.stroke(CGRect(x: 56, y: 310, width: 50, height: 740))
            cg.stroke(CGRect(x: 614, y: 310, width: 50, height: 740))
        }
    }

    private static func makeSubject() -> UIImage {
        let size = CGSize(width: 720, height: 1280)
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { ctx in
            let cg = ctx.cgContext

            // Ornate sacred halo ring
            UIColor(red: 1.0, green: 0.82, blue: 0.34, alpha: 0.72).setStroke()
            cg.setLineWidth(8)
            cg.strokeEllipse(in: CGRect(x: 215, y: 340, width: 290, height: 290))
            cg.setLineWidth(2.5)
            cg.strokeEllipse(in: CGRect(x: 235, y: 360, width: 250, height: 250))

            // Meditating divine warrior/yogi silhouette
            let silhouette = UIBezierPath()
            // Crown / Jata
            silhouette.move(to: CGPoint(x: 360, y: 390))
            silhouette.addQuadCurve(to: CGPoint(x: 392, y: 455), controlPoint: CGPoint(x: 395, y: 415))
            // Head & Neck
            silhouette.addQuadCurve(to: CGPoint(x: 395, y: 525), controlPoint: CGPoint(x: 405, y: 492))
            // Right shoulder & torso
            silhouette.addCurve(to: CGPoint(x: 485, y: 690), controlPoint1: CGPoint(x: 455, y: 555), controlPoint2: CGPoint(x: 485, y: 620))
            // Crossed legs (Padmasana)
            silhouette.addCurve(to: CGPoint(x: 560, y: 920), controlPoint1: CGPoint(x: 520, y: 785), controlPoint2: CGPoint(x: 575, y: 865))
            silhouette.addLine(to: CGPoint(x: 160, y: 920))
            silhouette.addCurve(to: CGPoint(x: 235, y: 690), controlPoint1: CGPoint(x: 145, y: 865), controlPoint2: CGPoint(x: 200, y: 785))
            // Left shoulder
            silhouette.addCurve(to: CGPoint(x: 325, y: 525), controlPoint1: CGPoint(x: 235, y: 620), controlPoint2: CGPoint(x: 265, y: 555))
            silhouette.addQuadCurve(to: CGPoint(x: 328, y: 455), controlPoint: CGPoint(x: 315, y: 492))
            silhouette.addQuadCurve(to: CGPoint(x: 360, y: 390), controlPoint: CGPoint(x: 325, y: 415))
            silhouette.close()

            UIColor(red: 0.09, green: 0.06, blue: 0.14, alpha: 1.0).setFill()
            silhouette.fill()

            // Golden rim highlight
            UIColor(red: 1.0, green: 0.78, blue: 0.30, alpha: 0.85).setStroke()
            silhouette.lineWidth = 4
            silhouette.stroke()

            // Glowing third-eye tilak accent
            UIColor(red: 1.0, green: 0.90, blue: 0.55, alpha: 0.95).setFill()
            cg.fillEllipse(in: CGRect(x: 353, y: 468, width: 14, height: 22))
        }
    }

    private static func makeForeground() -> UIImage {
        let size = CGSize(width: 720, height: 1280)
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { ctx in
            let cg = ctx.cgContext
            // Foreground dark framing rocks / temple diyas glow at bottom corners
            let leftRock = UIBezierPath()
            leftRock.move(to: CGPoint(x: 0, y: 1020))
            leftRock.addQuadCurve(to: CGPoint(x: 210, y: 1280), controlPoint: CGPoint(x: 130, y: 1080))
            leftRock.addLine(to: CGPoint(x: 0, y: 1280))
            leftRock.close()
            UIColor(red: 0.05, green: 0.03, blue: 0.06, alpha: 0.92).setFill()
            leftRock.fill()

            let rightRock = UIBezierPath()
            rightRock.move(to: CGPoint(x: 720, y: 1030))
            rightRock.addQuadCurve(to: CGPoint(x: 500, y: 1280), controlPoint: CGPoint(x: 590, y: 1090))
            rightRock.addLine(to: CGPoint(x: 720, y: 1280))
            rightRock.close()
            rightRock.fill()

            // Warm golden diya glow orbs at foreground corners
            let colors = [
                UIColor(red: 1.0, green: 0.65, blue: 0.15, alpha: 0.65).cgColor,
                UIColor(red: 1.0, green: 0.40, blue: 0.05, alpha: 0.0).cgColor
            ] as CFArray
            if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0.0, 1.0]) {
                cg.drawRadialGradient(grad, startCenter: CGPoint(x: 90, y: 1120), startRadius: 4, endCenter: CGPoint(x: 90, y: 1120), endRadius: 110, options: [])
                cg.drawRadialGradient(grad, startCenter: CGPoint(x: 630, y: 1130), startRadius: 4, endCenter: CGPoint(x: 630, y: 1130), endRadius: 110, options: [])
            }
        }
    }
}
