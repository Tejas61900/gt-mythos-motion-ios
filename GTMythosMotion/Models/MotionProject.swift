import Foundation
import simd

enum LayerSlot: String, CaseIterable, Codable, Identifiable {
    case background
    case midground
    case subject
    case foreground

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .background: return "Background"
        case .midground: return "Midground / Prop"
        case .subject: return "Subject / Character"
        case .foreground: return "Foreground"
        }
    }

    var shortName: String {
        switch self {
        case .background: return "BG"
        case .midground: return "Mid"
        case .subject: return "Subject"
        case .foreground: return "FG"
        }
    }

    var systemImage: String {
        switch self {
        case .background: return "photo.fill"
        case .midground: return "building.columns.fill"
        case .subject: return "figure.stand"
        case .foreground: return "sparkles"
        }
    }

    var defaultZDepth: Double {
        switch self {
        case .background: return 0.20
        case .midground: return 0.55
        case .subject: return 1.00
        case .foreground: return 1.45
        }
    }

    var usesCoverFit: Bool {
        self == .background
    }
}

enum LayerBlendMode: String, CaseIterable, Codable, Identifiable {
    case normal = "Normal"
    case screen = "Screen"
    case add = "Add"

    var id: String { rawValue }
}

struct SceneLayerConfig: Codable, Equatable, Identifiable {
    var slot: LayerSlot
    var imageFilename: String?
    var isVisible: Bool = true
    var scale: Double = 1.0
    var positionX: Double = 0.0
    var positionY: Double = 0.0
    var rotationDegrees: Double = 0.0
    var opacity: Double = 1.0
    var zDepth: Double
    var breathingAmplitude: Double = 0.0
    var breathingSpeed: Double = 0.8
    var blendMode: LayerBlendMode = .normal

    var id: String { slot.rawValue }

    static func defaultLayer(for slot: LayerSlot) -> SceneLayerConfig {
        SceneLayerConfig(
            slot: slot,
            imageFilename: nil,
            isVisible: true,
            scale: slot == .background ? 1.12 : 1.0,
            positionX: 0.0,
            positionY: 0.0,
            rotationDegrees: 0.0,
            opacity: 1.0,
            zDepth: slot.defaultZDepth,
            breathingAmplitude: slot == .subject ? 0.015 : 0.0,
            breathingSpeed: 0.75,
            blendMode: .normal
        )
    }
}

enum EasingCurve: String, CaseIterable, Codable, Identifiable {
    case linear = "Linear"
    case easeInOut = "Ease In-Out"
    case cubicExponential = "Cubic Exponential"
    case dramaticPunch = "Dramatic Punch"

    var id: String { rawValue }

    func evaluate(_ rawT: Double) -> Double {
        let t = min(max(rawT, 0.0), 1.0)
        switch self {
        case .linear:
            return t
        case .easeInOut:
            return t < 0.5
                ? 4.0 * t * t * t
                : 1.0 - pow(-2.0 * t + 2.0, 3.0) / 2.0
        case .cubicExponential:
            if t == 0.0 { return 0.0 }
            if t == 1.0 { return 1.0 }
            return t < 0.5
                ? pow(2.0, 20.0 * t - 10.0) / 2.0
                : (2.0 - pow(2.0, -20.0 * t + 10.0)) / 2.0
        case .dramaticPunch:
            // Fast punch-in with smooth cinematic settle
            let inv = 1.0 - t
            return 1.0 - pow(inv, 4.5)
        }
    }
}

struct CameraKeyframe: Codable, Equatable {
    var zoom: Double = 1.0
    var panX: Double = 0.0
    var panY: Double = 0.0
    var tiltDegrees: Double = 0.0

    static func interpolate(_ a: CameraKeyframe, _ b: CameraKeyframe, t: Double) -> CameraKeyframe {
        CameraKeyframe(
            zoom: a.zoom + (b.zoom - a.zoom) * t,
            panX: a.panX + (b.panX - a.panX) * t,
            panY: a.panY + (b.panY - a.panY) * t,
            tiltDegrees: a.tiltDegrees + (b.tiltDegrees - a.tiltDegrees) * t
        )
    }
}

struct CameraRigConfig: Codable, Equatable {
    var start: CameraKeyframe = CameraKeyframe(zoom: 1.0, panX: 0.0, panY: 0.0, tiltDegrees: 0.0)
    var hasMidKeyframe: Bool = false
    var midTime: Double = 0.5
    var mid: CameraKeyframe = CameraKeyframe(zoom: 1.12, panX: 0.0, panY: 0.02, tiltDegrees: 0.0)
    var end: CameraKeyframe = CameraKeyframe(zoom: 1.18, panX: 0.0, panY: 0.03, tiltDegrees: 0.0)
    var easing: EasingCurve = .easeInOut

    // Impact micro-shake
    var shakeEnabled: Bool = false
    var shakeIntensity: Double = 0.35
    var shakeFrequency: Double = 18.0
    var shakeBeatTime: Double = 0.25

    func evaluate(normalizedTime rawT: Double, elapsedSeconds: Double) -> (keyframe: CameraKeyframe, shakeX: Double, shakeY: Double) {
        let t = min(max(rawT, 0.0), 1.0)
        let kf: CameraKeyframe
        if hasMidKeyframe {
            let split = min(max(midTime, 0.05), 0.95)
            if t <= split {
                let localT = easing.evaluate(t / split)
                kf = CameraKeyframe.interpolate(start, mid, t: localT)
            } else {
                let localT = easing.evaluate((t - split) / (1.0 - split))
                kf = CameraKeyframe.interpolate(mid, end, t: localT)
            }
        } else {
            let eased = easing.evaluate(t)
            kf = CameraKeyframe.interpolate(start, end, t: eased)
        }

        var sx = 0.0
        var sy = 0.0
        if shakeEnabled && shakeIntensity > 0.001 {
            // Envelope peaks sharply at shakeBeatTime and decays smoothly
            let dt = t - shakeBeatTime
            let envelope: Double
            if dt < -0.02 {
                envelope = 0.12
            } else if dt < 0.0 {
                envelope = 0.12 + 0.88 * ((dt + 0.02) / 0.02)
            } else {
                envelope = 0.12 + 0.88 * exp(-dt * 7.5)
            }
            let amp = shakeIntensity * 0.028 * envelope
            let phase = elapsedSeconds * shakeFrequency * 2.0 * .pi
            sx = (sin(phase) * 0.65 + sin(phase * 2.13 + 1.1) * 0.35) * amp
            sy = (cos(phase * 1.17 + 0.6) * 0.65 + sin(phase * 2.71 + 2.3) * 0.35) * amp
        }
        return (kf, sx, sy)
    }
}

enum AuraColorPreset: String, CaseIterable, Codable, Identifiable {
    case golden = "Golden"
    case cyan = "Cyan"
    case saffronFire = "Saffron Fire"
    case celestialViolet = "Celestial Violet"

    var id: String { rawValue }

    var rgb: SIMD3<Float> {
        switch self {
        case .golden: return SIMD3<Float>(1.0, 0.78, 0.28)
        case .cyan: return SIMD3<Float>(0.22, 0.88, 1.0)
        case .saffronFire: return SIMD3<Float>(1.0, 0.42, 0.12)
        case .celestialViolet: return SIMD3<Float>(0.68, 0.42, 1.0)
        }
    }
}

struct VFXConfig: Codable, Equatable {
    // Rising embers
    var embersEnabled: Bool = true
    var embersIntensity: Double = 0.65
    var embersSpeed: Double = 1.0

    // Divine aura behind subject
    var auraEnabled: Bool = true
    var auraColor: AuraColorPreset = .golden
    var auraIntensity: Double = 0.75
    var auraRadius: Double = 0.58
    var auraCenterY: Double = 0.08

    // Soft mist / smoke drift
    var mistEnabled: Bool = true
    var mistOpacity: Double = 0.32
    var mistSpeed: Double = 0.7

    // Vignette & color grade
    var vignetteIntensity: Double = 0.42
    var exposure: Double = 0.04
    var contrast: Double = 1.08
    var saturation: Double = 1.12
    var warmth: Double = 0.16
}

enum ExportCodec: String, CaseIterable, Codable, Identifiable {
    case h264 = "H.264"
    case hevc = "HEVC"

    var id: String { rawValue }
}

enum ExportFPS: Int, CaseIterable, Codable, Identifiable {
    case fps30 = 30
    case fps60 = 60

    var id: Int { rawValue }
    var label: String { "\(rawValue) fps" }
}

struct ExportSettings: Codable, Equatable {
    var width: Int = 1080
    var height: Int = 1920
    var fps: ExportFPS = .fps30
    var codec: ExportCodec = .h264
    var bitrateMbps: Double = 14.0
    var includeAudio: Bool = false
}

struct MotionProject: Codable, Equatable, Identifiable {
    var id: UUID = UUID()
    var name: String = "Untitled Mythos Clip"
    var updatedAt: Date = Date()
    var duration: Double = 6.0
    var layers: [SceneLayerConfig] = LayerSlot.allCases.map { SceneLayerConfig.defaultLayer(for: $0) }
    var camera: CameraRigConfig = CameraRigConfig()
    var vfx: VFXConfig = VFXConfig()
    var exportSettings: ExportSettings = ExportSettings()
    var audioFilename: String? = nil

    func layer(for slot: LayerSlot) -> SceneLayerConfig {
        layers.first(where: { $0.slot == slot }) ?? SceneLayerConfig.defaultLayer(for: slot)
    }

    mutating func updateLayer(_ updated: SceneLayerConfig) {
        if let idx = layers.firstIndex(where: { $0.slot == updated.slot }) {
            layers[idx] = updated
        } else {
            layers.append(updated)
        }
    }
}
