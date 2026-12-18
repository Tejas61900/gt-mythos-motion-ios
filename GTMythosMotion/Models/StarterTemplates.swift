import Foundation

enum StarterTemplate: String, CaseIterable, Identifiable {
    case divineReveal = "Divine Reveal"
    case wrathImpact = "Wrath / Impact"
    case calmTapasya = "Calm Tapasya"
    case epicParallax = "Epic Parallax"

    var id: String { rawValue }

    var subtitle: String {
        switch self {
        case .divineReveal:
            return "Slow zoom + golden aura + rising embers"
        case .wrathImpact:
            return "Fast punch zoom + impact shake + intense fire"
        case .calmTapasya:
            return "Gentle parallax drift + mist + soft glow"
        case .epicParallax:
            return "Deep Z-axis pan + subtle breathing"
        }
    }

    var systemImage: String {
        switch self {
        case .divineReveal: return "sun.max.fill"
        case .wrathImpact: return "flame.fill"
        case .calmTapasya: return "cloud.fog.fill"
        case .epicParallax: return "cube.transparent.fill"
        }
    }

    func apply(to project: inout MotionProject) {
        // Preserve imported media filenames & audio while applying template motion & VFX
        switch self {
        case .divineReveal:
            project.camera = CameraRigConfig(
                start: CameraKeyframe(zoom: 1.0, panX: 0.0, panY: -0.04, tiltDegrees: 0.0),
                hasMidKeyframe: false,
                midTime: 0.5,
                mid: CameraKeyframe(zoom: 1.1, panX: 0.0, panY: 0.0, tiltDegrees: 0.0),
                end: CameraKeyframe(zoom: 1.22, panX: 0.0, panY: 0.05, tiltDegrees: 0.0),
                easing: .easeInOut,
                shakeEnabled: false,
                shakeIntensity: 0.0,
                shakeFrequency: 14.0,
                shakeBeatTime: 0.25
            )
            project.vfx = VFXConfig(
                embersEnabled: true,
                embersIntensity: 0.72,
                embersSpeed: 0.95,
                auraEnabled: true,
                auraColor: .golden,
                auraIntensity: 0.88,
                auraRadius: 0.64,
                auraCenterY: 0.10,
                mistEnabled: true,
                mistOpacity: 0.28,
                mistSpeed: 0.55,
                vignetteIntensity: 0.42,
                exposure: 0.06,
                contrast: 1.08,
                saturation: 1.14,
                warmth: 0.22
            )
            updateLayerMotion(in: &project, bgZ: 0.18, midZ: 0.55, subZ: 1.0, fgZ: 1.45, subBreathAmp: 0.018, subBreathSpeed: 0.7)

        case .wrathImpact:
            project.camera = CameraRigConfig(
                start: CameraKeyframe(zoom: 0.96, panX: 0.0, panY: -0.02, tiltDegrees: -1.5),
                hasMidKeyframe: true,
                midTime: 0.24,
                mid: CameraKeyframe(zoom: 1.28, panX: 0.01, panY: 0.03, tiltDegrees: 1.2),
                end: CameraKeyframe(zoom: 1.38, panX: 0.0, panY: 0.05, tiltDegrees: 0.0),
                easing: .dramaticPunch,
                shakeEnabled: true,
                shakeIntensity: 0.78,
                shakeFrequency: 24.0,
                shakeBeatTime: 0.22
            )
            project.vfx = VFXConfig(
                embersEnabled: true,
                embersIntensity: 1.0,
                embersSpeed: 1.65,
                auraEnabled: true,
                auraColor: .saffronFire,
                auraIntensity: 0.92,
                auraRadius: 0.70,
                auraCenterY: 0.06,
                mistEnabled: true,
                mistOpacity: 0.22,
                mistSpeed: 1.35,
                vignetteIntensity: 0.58,
                exposure: 0.04,
                contrast: 1.22,
                saturation: 1.22,
                warmth: 0.34
            )
            updateLayerMotion(in: &project, bgZ: 0.22, midZ: 0.65, subZ: 1.10, fgZ: 1.60, subBreathAmp: 0.025, subBreathSpeed: 1.35)

        case .calmTapasya:
            project.camera = CameraRigConfig(
                start: CameraKeyframe(zoom: 1.02, panX: -0.04, panY: 0.0, tiltDegrees: 0.0),
                hasMidKeyframe: false,
                midTime: 0.5,
                mid: CameraKeyframe(zoom: 1.05, panX: 0.0, panY: 0.01, tiltDegrees: 0.0),
                end: CameraKeyframe(zoom: 1.08, panX: 0.04, panY: 0.02, tiltDegrees: 0.0),
                easing: .easeInOut,
                shakeEnabled: false,
                shakeIntensity: 0.0,
                shakeFrequency: 10.0,
                shakeBeatTime: 0.5
            )
            project.vfx = VFXConfig(
                embersEnabled: true,
                embersIntensity: 0.22,
                embersSpeed: 0.45,
                auraEnabled: true,
                auraColor: .cyan,
                auraIntensity: 0.62,
                auraRadius: 0.62,
                auraCenterY: 0.12,
                mistEnabled: true,
                mistOpacity: 0.58,
                mistSpeed: 0.42,
                vignetteIntensity: 0.36,
                exposure: 0.02,
                contrast: 1.04,
                saturation: 1.04,
                warmth: -0.08
            )
            updateLayerMotion(in: &project, bgZ: 0.15, midZ: 0.50, subZ: 0.95, fgZ: 1.35, subBreathAmp: 0.022, subBreathSpeed: 0.48)

        case .epicParallax:
            project.camera = CameraRigConfig(
                start: CameraKeyframe(zoom: 1.05, panX: -0.10, panY: -0.03, tiltDegrees: -1.0),
                hasMidKeyframe: true,
                midTime: 0.5,
                mid: CameraKeyframe(zoom: 1.18, panX: 0.0, panY: 0.02, tiltDegrees: 0.4),
                end: CameraKeyframe(zoom: 1.26, panX: 0.10, panY: 0.04, tiltDegrees: 1.0),
                easing: .cubicExponential,
                shakeEnabled: false,
                shakeIntensity: 0.0,
                shakeFrequency: 12.0,
                shakeBeatTime: 0.5
            )
            project.vfx = VFXConfig(
                embersEnabled: true,
                embersIntensity: 0.48,
                embersSpeed: 0.85,
                auraEnabled: true,
                auraColor: .golden,
                auraIntensity: 0.50,
                auraRadius: 0.55,
                auraCenterY: 0.08,
                mistEnabled: true,
                mistOpacity: 0.34,
                mistSpeed: 0.72,
                vignetteIntensity: 0.46,
                exposure: 0.04,
                contrast: 1.12,
                saturation: 1.10,
                warmth: 0.12
            )
            updateLayerMotion(in: &project, bgZ: 0.15, midZ: 0.65, subZ: 1.15, fgZ: 1.75, subBreathAmp: 0.016, subBreathSpeed: 0.65)
        }
    }

    private func updateLayerMotion(
        in project: inout MotionProject,
        bgZ: Double,
        midZ: Double,
        subZ: Double,
        fgZ: Double,
        subBreathAmp: Double,
        subBreathSpeed: Double
    ) {
        for index in project.layers.indices {
            switch project.layers[index].slot {
            case .background:
                project.layers[index].zDepth = bgZ
                project.layers[index].breathingAmplitude = 0.0
            case .midground:
                project.layers[index].zDepth = midZ
                project.layers[index].breathingAmplitude = subBreathAmp * 0.35
                project.layers[index].breathingSpeed = subBreathSpeed * 0.8
            case .subject:
                project.layers[index].zDepth = subZ
                project.layers[index].breathingAmplitude = subBreathAmp
                project.layers[index].breathingSpeed = subBreathSpeed
            case .foreground:
                project.layers[index].zDepth = fgZ
                project.layers[index].breathingAmplitude = subBreathAmp * 0.5
                project.layers[index].breathingSpeed = subBreathSpeed * 0.9
            }
        }
    }
}
