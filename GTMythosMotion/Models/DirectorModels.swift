import Foundation
import UniformTypeIdentifiers
import simd

extension UTType {
    static let gtMythosBundle = UTType(filenameExtension: "gtmythos") ?? .data
}

enum VibePreset: String, CaseIterable, Codable, Identifiable {
    case divineEpic = "divine_epic"
    case wrathTandav = "wrath_tandav"
    case calmBhakti = "calm_bhakti"

    var id: String { rawValue }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = (try? container.decode(String.self)) ?? ""
        let normalized = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "-", with: "_")
            .replacingOccurrences(of: " ", with: "_")
        switch normalized {
        case "divine_epic", "divine", "epic":
            self = .divineEpic
        case "wrath_tandav", "wrath", "tandav", "fierce", "rudra":
            self = .wrathTandav
        case "calm_bhakti", "calm", "bhakti", "devotional", "serene":
            self = .calmBhakti
        default:
            self = VibePreset(rawValue: normalized) ?? .divineEpic
        }
    }

    var displayName: String {
        switch self {
        case .divineEpic: return "Divine Epic"
        case .wrathTandav: return "Wrath / Tandav"
        case .calmBhakti: return "Calm Bhakti"
        }
    }

    var subtitle: String {
        switch self {
        case .divineEpic: return "Hero orbits • golden god-rays • warm embers"
        case .wrathTandav: return "Punch zooms • impact shake • fire & crimson"
        case .calmBhakti: return "Gentle parallax • incense mist • soft glow"
        }
    }

    var systemImage: String {
        switch self {
        case .divineEpic: return "sun.max.fill"
        case .wrathTandav: return "flame.fill"
        case .calmBhakti: return "cloud.fog.fill"
        }
    }

    var fireColor: SIMD3<Float> {
        switch self {
        case .divineEpic: return SIMD3<Float>(1.85, 1.15, 0.35)
        case .wrathTandav: return SIMD3<Float>(2.40, 0.72, 0.18)
        case .calmBhakti: return SIMD3<Float>(0.55, 1.25, 1.65)
        }
    }

    var rimColor: SIMD3<Float> {
        switch self {
        case .divineEpic: return SIMD3<Float>(1.65, 1.30, 0.65)
        case .wrathTandav: return SIMD3<Float>(2.10, 0.55, 0.20)
        case .calmBhakti: return SIMD3<Float>(0.75, 1.45, 1.85)
        }
    }

    var defaultGodRayIntensity: Float {
        switch self {
        case .divineEpic: return 0.55
        case .wrathTandav: return 0.42
        case .calmBhakti: return 0.38
        }
    }

    var defaultEmberIntensity: Float {
        switch self {
        case .divineEpic: return 0.65
        case .wrathTandav: return 1.00
        case .calmBhakti: return 0.25
        }
    }

    var defaultMistOpacity: Float {
        switch self {
        case .divineEpic: return 0.25
        case .wrathTandav: return 0.20
        case .calmBhakti: return 0.52
        }
    }

    var defaultWarmth: Float {
        switch self {
        case .divineEpic: return 0.18
        case .wrathTandav: return 0.30
        case .calmBhakti: return -0.06
        }
    }

    var defaultContrast: Float {
        switch self {
        case .divineEpic: return 1.10
        case .wrathTandav: return 1.20
        case .calmBhakti: return 1.04
        }
    }

    var defaultTransition: TransitionKind {
        switch self {
        case .divineEpic: return .goldenFlash
        case .wrathTandav: return .whipPan
        case .calmBhakti: return .smokeWipe
        }
    }
}

enum IntensityLevel: String, CaseIterable, Codable, Identifiable {
    case subtle = "Subtle"
    case balanced = "Balanced"
    case dramatic = "Dramatic"

    var id: String { rawValue }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = (try? container.decode(String.self)) ?? ""
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch normalized {
        case "subtle", "low", "soft", "gentle":
            self = .subtle
        case "balanced", "medium", "normal", "default":
            self = .balanced
        case "dramatic", "high", "intense", "epic":
            self = .dramatic
        default:
            self = .balanced
        }
    }

    var multiplier: Float {
        switch self {
        case .subtle: return 0.62
        case .balanced: return 1.00
        case .dramatic: return 1.42
        }
    }
}

enum CameraChoreography: String, CaseIterable, Codable, Identifiable {
    case slowPushIn = "slow_push_in"
    case heroOrbit = "hero_orbit"
    case dramaticPunch = "dramatic_punch"
    case lowAngleTiltUp = "low_angle_tilt_up"
    case parallaxDrift = "parallax_drift"
    case vertigoDolly = "vertigo_dolly"

    var id: String { rawValue }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = (try? container.decode(String.self)) ?? ""
        let normalized = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "-", with: "_")
            .replacingOccurrences(of: " ", with: "_")
        self = CameraChoreography(rawValue: normalized) ?? .heroOrbit
    }

    var displayName: String {
        switch self {
        case .slowPushIn: return "Slow Push-In"
        case .heroOrbit: return "Hero Orbit"
        case .dramaticPunch: return "Dramatic Punch"
        case .lowAngleTiltUp: return "Low-Angle Tilt Up"
        case .parallaxDrift: return "Parallax Drift"
        case .vertigoDolly: return "Vertigo Dolly"
        }
    }

    func next() -> CameraChoreography {
        let all = Self.allCases
        guard let idx = all.firstIndex(of: self) else { return .slowPushIn }
        return all[(idx + 1) % all.count]
    }
}

enum TransitionKind: String, CaseIterable, Codable, Identifiable {
    case whipPan = "whip_pan"
    case goldenFlash = "golden_flash"
    case zoomPortal = "zoom_portal"
    case smokeWipe = "smoke_wipe"
    case crossDissolve = "cross_dissolve"

    var id: String { rawValue }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = (try? container.decode(String.self)) ?? ""
        let normalized = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "-", with: "_")
            .replacingOccurrences(of: " ", with: "_")
        self = TransitionKind(rawValue: normalized) ?? .goldenFlash
    }

    var displayName: String {
        switch self {
        case .whipPan: return "Whip-Pan"
        case .goldenFlash: return "Golden Flash"
        case .zoomPortal: return "Zoom Portal"
        case .smokeWipe: return "Smoke Wipe"
        case .crossDissolve: return "Cross-Dissolve"
        }
    }
}

struct CharacterAnchors: Codable, Equatable {
    var hasFace: Bool = false
    var leftEye: SIMD2<Float> = SIMD2<Float>(0.45, 0.34)
    var rightEye: SIMD2<Float> = SIMD2<Float>(0.55, 0.34)
    var tilakCenter: SIMD2<Float> = SIMD2<Float>(0.50, 0.31)
    var chestCenter: SIMD2<Float> = SIMD2<Float>(0.50, 0.52)
    var chestRadii: SIMD2<Float> = SIMD2<Float>(0.22, 0.16)
    var hipPivot: SIMD2<Float> = SIMD2<Float>(0.50, 0.86)
    var faceCenter: SIMD2<Float> = SIMD2<Float>(0.50, 0.35)
    var faceRadius: Float = 0.14
}

struct SceneSpec: Codable, Equatable, Identifiable {
    var id: String
    var imageFile: String
    var depthFile: String?
    var duration: Double
    var choreography: CameraChoreography = .heroOrbit
    var vibe: VibePreset = .divineEpic
    var intensity: IntensityLevel = .balanced
    var depthStrength: Float = 0.042
    var transitionOut: TransitionKind = .goldenFlash
    var transitionDuration: Double = 0.45
    var anchors: CharacterAnchors = CharacterAnchors()

    enum CodingKeys: String, CodingKey {
        case id
        case imageFile
        case depthFile
        case duration
        case choreography
        case vibe
        case intensity
        case depthStrength
        case transitionOut
        case transitionDuration
        case anchors
    }

    private enum SnakeCodingKeys: String, CodingKey {
        case image_file
        case depth_file
        case depth_strength
        case transition_out
        case transition_duration
    }

    init(
        id: String,
        imageFile: String,
        depthFile: String? = nil,
        duration: Double,
        choreography: CameraChoreography = .heroOrbit,
        vibe: VibePreset = .divineEpic,
        intensity: IntensityLevel = .balanced,
        depthStrength: Float = 0.042,
        transitionOut: TransitionKind = .goldenFlash,
        transitionDuration: Double = 0.45,
        anchors: CharacterAnchors = CharacterAnchors()
    ) {
        self.id = id
        self.imageFile = imageFile
        self.depthFile = depthFile
        self.duration = duration
        self.choreography = choreography
        self.vibe = vibe
        self.intensity = intensity
        self.depthStrength = depthStrength
        self.transitionOut = transitionOut
        self.transitionDuration = transitionDuration
        self.anchors = anchors
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let s = try decoder.container(keyedBy: SnakeCodingKeys.self)
        self.id = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? "scene_\(UUID().uuidString.prefix(6))"
        if let camelImg = try c.decodeIfPresent(String.self, forKey: .imageFile) {
            self.imageFile = camelImg
        } else if let snakeImg = try s.decodeIfPresent(String.self, forKey: .image_file) {
            self.imageFile = snakeImg
        } else {
            throw DecodingError.keyNotFound(
                CodingKeys.imageFile,
                DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "Scene is missing imageFile / image_file.")
            )
        }
        self.depthFile = (try? c.decodeIfPresent(String.self, forKey: .depthFile))
            ?? (try? s.decodeIfPresent(String.self, forKey: .depth_file))
        self.duration = (try? c.decodeIfPresent(Double.self, forKey: .duration)) ?? 4.5
        self.choreography = (try? c.decodeIfPresent(CameraChoreography.self, forKey: .choreography)) ?? .heroOrbit
        self.vibe = (try? c.decodeIfPresent(VibePreset.self, forKey: .vibe)) ?? .divineEpic
        self.intensity = (try? c.decodeIfPresent(IntensityLevel.self, forKey: .intensity)) ?? .balanced
        self.depthStrength = (try? c.decodeIfPresent(Float.self, forKey: .depthStrength))
            ?? (try? s.decodeIfPresent(Float.self, forKey: .depth_strength))
            ?? 0.042
        self.transitionOut = (try? c.decodeIfPresent(TransitionKind.self, forKey: .transitionOut))
            ?? (try? s.decodeIfPresent(TransitionKind.self, forKey: .transition_out))
            ?? .goldenFlash
        self.transitionDuration = (try? c.decodeIfPresent(Double.self, forKey: .transitionDuration))
            ?? (try? s.decodeIfPresent(Double.self, forKey: .transition_duration))
            ?? 0.45
        self.anchors = (try? c.decodeIfPresent(CharacterAnchors.self, forKey: .anchors)) ?? CharacterAnchors()
    }
}

struct SubtitleWord: Codable, Equatable, Identifiable {
    var id: String { "\(text)_\(startMs)" }
    var text: String
    var startMs: Int
    var endMs: Int
    var emphasis: Bool?

    enum CodingKeys: String, CodingKey {
        case text
        case startMs = "start_ms"
        case endMs = "end_ms"
        case emphasis
    }

    init(text: String, startMs: Int, endMs: Int, emphasis: Bool? = nil) {
        self.text = text
        self.startMs = startMs
        self.endMs = endMs
        self.emphasis = emphasis
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.text = (try? c.decodeIfPresent(String.self, forKey: .text)) ?? ""
        self.startMs = (try? c.decodeIfPresent(Int.self, forKey: .startMs)) ?? 0
        self.endMs = (try? c.decodeIfPresent(Int.self, forKey: .endMs)) ?? self.startMs
        self.emphasis = try? c.decodeIfPresent(Bool.self, forKey: .emphasis)
    }
}

struct SubtitleCue: Codable, Equatable, Identifiable {
    var id: String
    var startMs: Int
    var endMs: Int
    var fullText: String
    var words: [SubtitleWord]

    enum CodingKeys: String, CodingKey {
        case id
        case startMs = "start_ms"
        case endMs = "end_ms"
        case fullText = "full_text"
        case words
    }

    init(id: String, startMs: Int, endMs: Int, fullText: String, words: [SubtitleWord]) {
        self.id = id
        self.startMs = startMs
        self.endMs = endMs
        self.fullText = fullText
        self.words = words
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? UUID().uuidString
        self.startMs = (try? c.decodeIfPresent(Int.self, forKey: .startMs)) ?? 0
        self.endMs = (try? c.decodeIfPresent(Int.self, forKey: .endMs)) ?? self.startMs
        self.fullText = (try? c.decodeIfPresent(String.self, forKey: .fullText)) ?? ""
        self.words = (try? c.decodeIfPresent([SubtitleWord].self, forKey: .words)) ?? []
    }
}

struct SubtitleTrack: Codable, Equatable {
    var hookText: String?
    var hookDurationSec: Double?
    var cues: [SubtitleCue]

    enum CodingKeys: String, CodingKey {
        case hookText = "hook_text"
        case hookDurationSec = "hook_duration_sec"
        case cues
    }

    init(hookText: String? = nil, hookDurationSec: Double? = nil, cues: [SubtitleCue] = []) {
        self.hookText = hookText
        self.hookDurationSec = hookDurationSec
        self.cues = cues
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.hookText = try? c.decodeIfPresent(String.self, forKey: .hookText)
        self.hookDurationSec = try? c.decodeIfPresent(Double.self, forKey: .hookDurationSec)
        self.cues = (try? c.decodeIfPresent([SubtitleCue].self, forKey: .cues)) ?? []
    }
}

struct SFXEvent: Codable, Equatable, Identifiable {
    var id: String
    var file: String
    var startMs: Int
    var gainDb: Float

    enum CodingKeys: String, CodingKey {
        case id
        case file
        case startMs = "start_ms"
        case gainDb = "gain_db"
    }

    init(id: String = UUID().uuidString, file: String, startMs: Int, gainDb: Float = 0.0) {
        self.id = id
        self.file = file
        self.startMs = startMs
        self.gainDb = gainDb
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? UUID().uuidString
        self.file = try c.decode(String.self, forKey: .file)
        self.startMs = (try? c.decodeIfPresent(Int.self, forKey: .startMs)) ?? 0
        self.gainDb = (try? c.decodeIfPresent(Float.self, forKey: .gainDb)) ?? 0.0
    }
}

struct AudioTimelineSpec: Codable, Equatable {
    var voFile: String?
    var bgmFile: String?
    var bgmBaseDb: Float = -11.0
    var bgmDuckDb: Float = -22.0
    var sfxEvents: [SFXEvent] = []

    enum CodingKeys: String, CodingKey {
        case voFile = "vo_file"
        case bgmFile = "bgm_file"
        case bgmBaseDb = "bgm_base_db"
        case bgmDuckDb = "bgm_duck_db"
        case sfxEvents = "sfx_events"
    }

    init(
        voFile: String? = nil,
        bgmFile: String? = nil,
        bgmBaseDb: Float = -11.0,
        bgmDuckDb: Float = -22.0,
        sfxEvents: [SFXEvent] = []
    ) {
        self.voFile = voFile
        self.bgmFile = bgmFile
        self.bgmBaseDb = bgmBaseDb
        self.bgmDuckDb = bgmDuckDb
        self.sfxEvents = sfxEvents
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.voFile = try? c.decodeIfPresent(String.self, forKey: .voFile)
        self.bgmFile = try? c.decodeIfPresent(String.self, forKey: .bgmFile)
        self.bgmBaseDb = (try? c.decodeIfPresent(Float.self, forKey: .bgmBaseDb)) ?? -11.0
        self.bgmDuckDb = (try? c.decodeIfPresent(Float.self, forKey: .bgmDuckDb)) ?? -22.0
        self.sfxEvents = (try? c.decodeIfPresent([SFXEvent].self, forKey: .sfxEvents)) ?? []
    }
}

struct DirectorScript: Codable, Equatable {
    var schemaVersion: String = "2.0.0"
    var title: String
    var fps: Int = 30
    var vibe: VibePreset = .divineEpic
    var scenes: [SceneSpec]
    var subtitles: SubtitleTrack?
    var audio: AudioTimelineSpec?

    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case title
        case fps
        case vibe
        case scenes
        case subtitles
        case audio
    }

    init(
        schemaVersion: String = "2.0.0",
        title: String,
        fps: Int = 30,
        vibe: VibePreset = .divineEpic,
        scenes: [SceneSpec],
        subtitles: SubtitleTrack? = nil,
        audio: AudioTimelineSpec? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.title = title
        self.fps = fps
        self.vibe = vibe
        self.scenes = scenes
        self.subtitles = subtitles
        self.audio = audio
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaVersion = (try? c.decodeIfPresent(String.self, forKey: .schemaVersion)) ?? "2.0.0"
        self.title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? "Untitled Mythos"
        self.fps = (try? c.decodeIfPresent(Int.self, forKey: .fps)) ?? 30
        self.vibe = (try? c.decodeIfPresent(VibePreset.self, forKey: .vibe)) ?? .divineEpic
        self.scenes = try c.decode([SceneSpec].self, forKey: .scenes)
        self.subtitles = try? c.decodeIfPresent(SubtitleTrack.self, forKey: .subtitles)
        self.audio = try? c.decodeIfPresent(AudioTimelineSpec.self, forKey: .audio)
    }
}

struct ComputedSceneTiming: Equatable {
    let sceneIndex: Int
    let startTime: Double
    let endTime: Double
    let transitionOutDuration: Double
}

struct LoadedDirectorProject: Identifiable, Equatable {
    let id: UUID = UUID()
    var script: DirectorScript
    var workingDirectory: URL
    var audioPlan: AudioChoreographyPlan = AudioChoreographyPlan.empty

    var sceneTimings: [ComputedSceneTiming] {
        var timings: [ComputedSceneTiming] = []
        var cursor: Double = 0.0
        for (i, scene) in script.scenes.enumerated() {
            let dur = max(1.0, scene.duration)
            let isLast = (i == script.scenes.count - 1)
            let transDur = isLast ? 0.0 : min(scene.transitionDuration, dur * 0.4)
            let start = cursor
            let end = cursor + dur
            timings.append(ComputedSceneTiming(
                sceneIndex: i,
                startTime: start,
                endTime: end,
                transitionOutDuration: transDur
            ))
            cursor = end - transDur
        }
        return timings
    }

    var totalDuration: Double {
        sceneTimings.last?.endTime ?? 5.0
    }

    func resolveURL(_ relativePath: String?) -> URL? {
        guard let rel = relativePath, !rel.isEmpty else { return nil }
        let url = workingDirectory.appendingPathComponent(rel)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
}

struct AudioBeatEvent: Codable, Equatable {
    enum Kind: String, Codable {
        case impact
        case vocalPeak
        case pause
    }
    let kind: Kind
    let time: Double
    let intensity: Float
}

struct AudioChoreographyPlan: Codable, Equatable {
    var events: [AudioBeatEvent]
    var sentenceBoundaries: [Double]

    static let empty = AudioChoreographyPlan(events: [], sentenceBoundaries: [])

    func evaluateImpactImpulse(at time: Double) -> (punchZoom: Float, shakeAmp: Float, auraFlare: Float) {
        var punch: Float = 0.0
        var shake: Float = 0.0
        var flare: Float = 0.0

        for ev in events {
            let dt = time - ev.time
            guard dt >= 0.0 && dt < 1.2 else { continue }
            switch ev.kind {
            case .impact:
                let env = Float(exp(-dt * 6.5))
                let attack = Float(min(1.0, dt / 0.045))
                punch += ev.intensity * 0.085 * attack * env
                shake += ev.intensity * 0.022 * env
                flare += ev.intensity * 0.65 * env
            case .vocalPeak:
                let env = Float(exp(-dt * 4.2))
                punch += ev.intensity * 0.032 * env
                flare += ev.intensity * 0.30 * env
            case .pause:
                break
            }
        }
        return (min(punch, 0.14), min(shake, 0.035), min(flare, 1.0))
    }
}
