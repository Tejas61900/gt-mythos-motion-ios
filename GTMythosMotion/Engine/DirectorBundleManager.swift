import Foundation
import UIKit

enum BundleLoadError: LocalizedError {
    case missingDirectorScript
    case emptyScenes

    var errorDescription: String? {
        switch self {
        case .missingDirectorScript: return "Bundle is missing director_script.json."
        case .emptyScenes: return "No scenes found in bundle."
        }
    }
}

/// Handles 3 zero-effort project creation sources:
/// 1. Mode 1: Unpacking & hydrating `.gtmythos` Director Bundles from Gemini / Files / AirDrop
/// 2. Mode 2: Auto-Magic Reel creation from 1–8 Photos + optional audio + Vibe preset
/// 3. Instant 4-Scene Mythological Demo Reel (with Hindi Devanagari karaoke subtitles & depth maps)
enum DirectorBundleManager {
    private static var bundlesRoot: URL {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("DirectorWorkspaces", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    // MARK: - Mode 1: .gtmythos Director Bundle Ingestion

    static func loadBundle(from externalURL: URL) async throws -> LoadedDirectorProject {
        let accessing = externalURL.startAccessingSecurityScopedResource()
        defer { if accessing { externalURL.stopAccessingSecurityScopedResource() } }

        let workDir = bundlesRoot.appendingPathComponent("bundle_\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)

        let localArchive = workDir.appendingPathComponent(externalURL.lastPathComponent.isEmpty ? "bundle.gtmythos" : externalURL.lastPathComponent)
        do {
            try FileManager.default.copyItem(at: externalURL, to: localArchive)
        } catch {
            // Fallback for iCloud / Files provider items that prefer coordinated Data read
            let rawData = try Data(contentsOf: externalURL)
            try rawData.write(to: localArchive, options: .atomic)
        }

        let unpackedDir = workDir.appendingPathComponent("unpacked", isDirectory: true)
        try MiniZipReader.unzip(archiveURL: localArchive, to: unpackedDir)

        let scriptURL = unpackedDir.appendingPathComponent("director_script.json")
        guard FileManager.default.fileExists(atPath: scriptURL.path) else {
            throw BundleLoadError.missingDirectorScript
        }

        let data = try Data(contentsOf: scriptURL)
        var script = try JSONDecoder().decode(DirectorScript.self, from: data)
        guard !script.scenes.isEmpty else { throw BundleLoadError.emptyScenes }

        // Auto-generate missing depth maps & Vision anchors on-device
        for i in script.scenes.indices {
            let scene = script.scenes[i]
            let imgURL = unpackedDir.appendingPathComponent(scene.imageFile)
            guard let img = UIImage(contentsOfFile: imgURL.path) else { continue }

            let needsDepth = (scene.depthFile == nil) || !FileManager.default.fileExists(atPath: unpackedDir.appendingPathComponent(scene.depthFile ?? "").path)
            if needsDepth || !scene.anchors.hasFace {
                let analysis = SmartSceneAnalyzer.analyze(image: img)
                script.scenes[i].anchors = analysis.anchors
                if needsDepth, let depthData = analysis.depthImage.pngData() {
                    let depthRel = "auto_depth_\(scene.id).png"
                    try? depthData.write(to: unpackedDir.appendingPathComponent(depthRel), options: .atomic)
                    script.scenes[i].depthFile = depthRel
                }
            }
        }

        // Analyze audio track for beat-synced impulses
        var audioPlan = AudioChoreographyPlan.empty
        if let audioFile = script.audio?.voFile ?? script.audio?.bgmFile {
            let aURL = unpackedDir.appendingPathComponent(audioFile)
            if FileManager.default.fileExists(atPath: aURL.path) {
                let analyzed = await AudioChoreographer.analyze(audioURL: aURL)
                audioPlan = analyzed.plan
            }
        }

        return LoadedDirectorProject(script: script, workingDirectory: unpackedDir, audioPlan: audioPlan)
    }


    static func loadBundle(fromRemoteURL remoteURL: URL) async throws -> LoadedDirectorProject {
        let (tempURL, _) = try await URLSession.shared.download(from: remoteURL)
        return try await loadBundle(from: tempURL)
    }

    // MARK: - Mode 2: Auto-Magic Reel (Pick 1–8 Photos + Vibe -> Done)

    static func buildAutoMagicReel(
        images: [UIImage],
        vibe: VibePreset,
        audioURL: URL?
    ) async -> LoadedDirectorProject {
        let workDir = bundlesRoot.appendingPathComponent("automagic_\(UUID().uuidString.prefix(8))", isDirectory: true)
        try? FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)

        var audioPlan = AudioChoreographyPlan.empty
        var audioSpec: AudioTimelineSpec? = nil
        var targetTotalDuration = Double(max(1, images.count)) * 4.5

        if let srcAudio = audioURL {
            let accessing = srcAudio.startAccessingSecurityScopedResource()
            defer { if accessing { srcAudio.stopAccessingSecurityScopedResource() } }

            let ext = srcAudio.pathExtension.isEmpty ? "m4a" : srcAudio.pathExtension.lowercased()
            let audioRel = "guide_audio.\(ext)"
            let destAudio = workDir.appendingPathComponent(audioRel)
            if (try? FileManager.default.copyItem(at: srcAudio, to: destAudio)) != nil {
                let analyzed = await AudioChoreographer.analyze(audioURL: destAudio)
                audioPlan = analyzed.plan
                if analyzed.duration >= 3.0 {
                    targetTotalDuration = min(max(analyzed.duration, 4.0), 60.0)
                }
                audioSpec = AudioTimelineSpec(voFile: audioRel, bgmFile: nil, sfxEvents: [])
            }
        }

        let perSceneDur = max(2.2, (targetTotalDuration + Double(max(0, images.count - 1)) * 0.45) / Double(max(1, images.count)))
        let choreoCycle: [CameraChoreography]
        switch vibe {
        case .divineEpic:
            choreoCycle = [.heroOrbit, .slowPushIn, .lowAngleTiltUp, .vertigoDolly]
        case .wrathTandav:
            choreoCycle = [.dramaticPunch, .heroOrbit, .vertigoDolly, .parallaxDrift]
        case .calmBhakti:
            choreoCycle = [.parallaxDrift, .slowPushIn, .lowAngleTiltUp, .heroOrbit]
        }

        let transitions: [TransitionKind] = [vibe.defaultTransition, .zoomPortal, .smokeWipe, .goldenFlash, .whipPan]
        var scenes: [SceneSpec] = []

        for (idx, img) in images.enumerated() {
            let imgRel = "scene_\(idx + 1).jpg"
            let depthRel = "depth_\(idx + 1).png"
            if let jpg = img.jpegData(compressionQuality: 0.92) {
                try? jpg.write(to: workDir.appendingPathComponent(imgRel), options: .atomic)
            }
            let analysis = SmartSceneAnalyzer.analyze(image: img)
            if let png = analysis.depthImage.pngData() {
                try? png.write(to: workDir.appendingPathComponent(depthRel), options: .atomic)
            }

            scenes.append(SceneSpec(
                id: "s\(idx + 1)",
                imageFile: imgRel,
                depthFile: depthRel,
                duration: perSceneDur,
                choreography: choreoCycle[idx % choreoCycle.count],
                vibe: vibe,
                intensity: .balanced,
                depthStrength: 0.045,
                transitionOut: transitions[idx % transitions.count],
                transitionDuration: 0.45,
                anchors: analysis.anchors
            ))
        }

        let script = DirectorScript(
            title: "\(vibe.displayName) Auto-Reel",
            fps: 30,
            vibe: vibe,
            scenes: scenes,
            subtitles: nil,
            audio: audioSpec
        )
        return LoadedDirectorProject(script: script, workingDirectory: workDir, audioPlan: audioPlan)
    }

    // MARK: - Instant 4-Scene Mythological Showcase Demo

    static func buildMythologyShowcaseDemo() -> LoadedDirectorProject {
        let workDir = bundlesRoot.appendingPathComponent("demo_\(UUID().uuidString.prefix(8))", isDirectory: true)
        try? FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)

        let configs: [(title: String, top: UIColor, mid: UIColor, bot: UIColor, vibe: VibePreset, move: CameraChoreography, trans: TransitionKind)] = [
            ("Kailash Awakening", UIColor(red: 0.05, green: 0.03, blue: 0.16, alpha: 1), UIColor(red: 0.18, green: 0.08, blue: 0.24, alpha: 1), UIColor(red: 0.42, green: 0.16, blue: 0.08, alpha: 1), .divineEpic, .heroOrbit, .goldenFlash),
            ("Rudra Tandav", UIColor(red: 0.14, green: 0.02, blue: 0.04, alpha: 1), UIColor(red: 0.44, green: 0.10, blue: 0.04, alpha: 1), UIColor(red: 0.85, green: 0.34, blue: 0.05, alpha: 1), .wrathTandav, .dramaticPunch, .whipPan),
            ("Cosmic Dhyana", UIColor(red: 0.02, green: 0.08, blue: 0.18, alpha: 1), UIColor(red: 0.06, green: 0.22, blue: 0.32, alpha: 1), UIColor(red: 0.12, green: 0.08, blue: 0.20, alpha: 1), .calmBhakti, .parallaxDrift, .smokeWipe),
            ("Eternal Jyotirlinga", UIColor(red: 0.08, green: 0.04, blue: 0.12, alpha: 1), UIColor(red: 0.38, green: 0.20, blue: 0.06, alpha: 1), UIColor(red: 0.88, green: 0.58, blue: 0.14, alpha: 1), .divineEpic, .vertigoDolly, .crossDissolve)
        ]

        var scenes: [SceneSpec] = []
        for (i, cfg) in configs.enumerated() {
            let (colorImg, depthImg) = renderProceduralMythScene(top: cfg.top, mid: cfg.mid, bot: cfg.bot, variant: i)
            let imgRel = "demo_\(i + 1).jpg"
            let depthRel = "demo_depth_\(i + 1).png"
            if let jpg = colorImg.jpegData(compressionQuality: 0.90) {
                try? jpg.write(to: workDir.appendingPathComponent(imgRel), options: .atomic)
            }
            if let png = depthImg.pngData() {
                try? png.write(to: workDir.appendingPathComponent(depthRel), options: .atomic)
            }
            var anchors = CharacterAnchors()
            anchors.hasFace = true
            anchors.leftEye = SIMD2<Float>(0.47, 0.36)
            anchors.rightEye = SIMD2<Float>(0.53, 0.36)
            anchors.tilakCenter = SIMD2<Float>(0.50, 0.335)
            anchors.faceCenter = SIMD2<Float>(0.50, 0.36)
            anchors.chestCenter = SIMD2<Float>(0.50, 0.54)
            anchors.hipPivot = SIMD2<Float>(0.50, 0.82)

            scenes.append(SceneSpec(
                id: "demo_\(i + 1)",
                imageFile: imgRel,
                depthFile: depthRel,
                duration: 3.6,
                choreography: cfg.move,
                vibe: cfg.vibe,
                intensity: .balanced,
                depthStrength: 0.048,
                transitionOut: cfg.trans,
                transitionDuration: 0.45,
                anchors: anchors
            ))
        }

        let subtitles = SubtitleTrack(
            hookText: "जब महाकाल ने रोका कालचक्र",
            hookDurationSec: 3.4,
            cues: [
                SubtitleCue(id: "c1", startMs: 400, endMs: 3200, fullText: "कैलाश पर गूंजा महादेव का नाद", words: [
                    SubtitleWord(text: "कैलाश", startMs: 400, endMs: 1050, emphasis: true),
                    SubtitleWord(text: "पर", startMs: 1050, endMs: 1400, emphasis: false),
                    SubtitleWord(text: "गूंजा", startMs: 1400, endMs: 2050, emphasis: false),
                    SubtitleWord(text: "महादेव", startMs: 2050, endMs: 2750, emphasis: true),
                    SubtitleWord(text: "का", startMs: 2750, endMs: 2950, emphasis: false),
                    SubtitleWord(text: "नाद", startMs: 2950, endMs: 3200, emphasis: true)
                ]),
                SubtitleCue(id: "c2", startMs: 3500, endMs: 6600, fullText: "अधर्म के अंत का समय आया", words: [
                    SubtitleWord(text: "अधर्म", startMs: 3500, endMs: 4200, emphasis: true),
                    SubtitleWord(text: "के", startMs: 4200, endMs: 4500, emphasis: false),
                    SubtitleWord(text: "अंत", startMs: 4500, endMs: 5150, emphasis: true),
                    SubtitleWord(text: "का", startMs: 5150, endMs: 5450, emphasis: false),
                    SubtitleWord(text: "समय", startMs: 5450, endMs: 6050, emphasis: false),
                    SubtitleWord(text: "आया", startMs: 6050, endMs: 6600, emphasis: true)
                ]),
                SubtitleCue(id: "c3", startMs: 7000, endMs: 10000, fullText: "मौन ध्यान में ब्रह्मांड की शक्ति", words: [
                    SubtitleWord(text: "मौन", startMs: 7000, endMs: 7600, emphasis: false),
                    SubtitleWord(text: "ध्यान", startMs: 7600, endMs: 8250, emphasis: true),
                    SubtitleWord(text: "में", startMs: 8250, endMs: 8550, emphasis: false),
                    SubtitleWord(text: "ब्रह्मांड", startMs: 8550, endMs: 9300, emphasis: true),
                    SubtitleWord(text: "की", startMs: 9300, endMs: 9550, emphasis: false),
                    SubtitleWord(text: "शक्ति", startMs: 9550, endMs: 10000, emphasis: true)
                ]),
                SubtitleCue(id: "c4", startMs: 10400, endMs: 13000, fullText: "हर हर महादेव", words: [
                    SubtitleWord(text: "हर", startMs: 10400, endMs: 11100, emphasis: false),
                    SubtitleWord(text: "हर", startMs: 11100, endMs: 11800, emphasis: false),
                    SubtitleWord(text: "महादेव", startMs: 11800, endMs: 13000, emphasis: true)
                ])
            ]
        )

        let beats = AudioChoreographyPlan(
            events: [
                AudioBeatEvent(kind: .impact, time: 3.35, intensity: 0.9),
                AudioBeatEvent(kind: .impact, time: 6.75, intensity: 0.75),
                AudioBeatEvent(kind: .impact, time: 10.15, intensity: 0.95)
            ],
            sentenceBoundaries: [3.35, 6.75, 10.15]
        )

        let script = DirectorScript(
            title: "Mahakal 2.5D Showcase",
            fps: 30,
            vibe: .divineEpic,
            scenes: scenes,
            subtitles: subtitles,
            audio: nil
        )
        return LoadedDirectorProject(script: script, workingDirectory: workDir, audioPlan: beats)
    }

    private static func renderProceduralMythScene(top: UIColor, mid: UIColor, bot: UIColor, variant: Int) -> (UIImage, UIImage) {
        let size = CGSize(width: 720, height: 1280)
        let colorImg = UIGraphicsImageRenderer(size: size).image { ctx in
            let cg = ctx.cgContext
            let cols = [top.cgColor, mid.cgColor, bot.cgColor] as CFArray
            if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: cols, locations: [0.0, 0.55, 1.0]) {
                cg.drawLinearGradient(g, start: CGPoint(x: 360, y: 0), end: CGPoint(x: 360, y: 1280), options: [])
            }

            // Sacred halo
            UIColor(red: 1.0, green: 0.84, blue: 0.36, alpha: 0.75).setStroke()
            cg.setLineWidth(7)
            cg.strokeEllipse(in: CGRect(x: 205, y: 310, width: 310, height: 310))

            // Temple pillars
            UIColor(white: 0.06, alpha: 0.82).setFill()
            cg.fill(CGRect(x: 28, y: 220, width: 64, height: 1060))
            cg.fill(CGRect(x: 628, y: 220, width: 64, height: 1060))

            // Meditating deity silhouette
            let sil = UIBezierPath()
            sil.move(to: CGPoint(x: 360, y: 380))
            sil.addQuadCurve(to: CGPoint(x: 398, y: 458), controlPoint: CGPoint(x: 402, y: 410))
            sil.addQuadCurve(to: CGPoint(x: 400, y: 525), controlPoint: CGPoint(x: 410, y: 492))
            sil.addCurve(to: CGPoint(x: 500, y: 710), controlPoint1: CGPoint(x: 465, y: 558), controlPoint2: CGPoint(x: 500, y: 635))
            sil.addCurve(to: CGPoint(x: 575, y: 950), controlPoint1: CGPoint(x: 540, y: 810), controlPoint2: CGPoint(x: 590, y: 890))
            sil.addLine(to: CGPoint(x: 145, y: 950))
            sil.addCurve(to: CGPoint(x: 220, y: 710), controlPoint1: CGPoint(x: 130, y: 890), controlPoint2: CGPoint(x: 180, y: 810))
            sil.addCurve(to: CGPoint(x: 320, y: 525), controlPoint1: CGPoint(x: 220, y: 635), controlPoint2: CGPoint(x: 255, y: 558))
            sil.addQuadCurve(to: CGPoint(x: 322, y: 458), controlPoint: CGPoint(x: 310, y: 492))
            sil.addQuadCurve(to: CGPoint(x: 360, y: 380), controlPoint: CGPoint(x: 318, y: 410))
            sil.close()

            UIColor(red: 0.08, green: 0.05, blue: 0.12, alpha: 1.0).setFill()
            sil.fill()
            UIColor(red: 1.0, green: 0.78, blue: 0.28, alpha: 0.85).setStroke()
            sil.lineWidth = 4
            sil.stroke()
        }

        // Matching clean 2.5D depth map (sky dark=0.12, pillars mid=0.45, deity bright=0.88)
        let depthSize = CGSize(width: 360, height: 640)
        let depthImg = UIGraphicsImageRenderer(size: depthSize).image { ctx in
            let cg = ctx.cgContext
            let cols = [UIColor(white: 0.10, alpha: 1).cgColor, UIColor(white: 0.35, alpha: 1).cgColor] as CFArray
            if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceGray(), colors: cols, locations: [0.0, 1.0]) {
                cg.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: 640), options: [])
            }
            UIColor(white: 0.55, alpha: 1).setFill()
            cg.fill(CGRect(x: 14, y: 110, width: 32, height: 530))
            cg.fill(CGRect(x: 314, y: 110, width: 32, height: 530))

            UIColor(white: 0.90, alpha: 1).setFill()
            cg.fillEllipse(in: CGRect(x: 142, y: 185, width: 76, height: 90))
            cg.fillEllipse(in: CGRect(x: 78, y: 260, width: 204, height: 225))
        }

        return (colorImg, depthImg)
    }
}
