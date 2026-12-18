import SwiftUI

struct VFXEditorView: View {
    @ObservedObject var vm: MotionStudioViewModel

    var body: some View {
        VStack(spacing: 14) {
            // Divine Aura Behind Subject
            VStack(spacing: 10) {
                Toggle("Divine Aura (Behind Subject)", isOn: $vm.project.vfx.auraEnabled)
                    .font(.caption.weight(.semibold))
                    .tint(.accentColor)

                if vm.project.vfx.auraEnabled {
                    HStack {
                        Text("Aura Tone")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        Spacer()
                        Picker("Aura Color", selection: $vm.project.vfx.auraColor) {
                            ForEach(AuraColorPreset.allCases) { preset in
                                Text(preset.rawValue).tag(preset)
                            }
                        }
                        .pickerStyle(.menu)
                        .tint(.accentColor)
                    }
                    LabeledSlider(title: "Aura Intensity", value: $vm.project.vfx.auraIntensity, range: 0.0...1.3, format: "%.0f%%", displayScale: 100)
                    LabeledSlider(title: "Aura Radius", value: $vm.project.vfx.auraRadius, range: 0.2...1.2, format: "%.2f")
                    LabeledSlider(title: "Aura Vertical Center", value: $vm.project.vfx.auraCenterY, range: -0.6...0.6, format: "%.2f")
                }
            }

            Divider().background(Color.white.opacity(0.1))

            // Rising Glowing Embers
            VStack(spacing: 10) {
                Toggle("Rising Glowing Embers", isOn: $vm.project.vfx.embersEnabled)
                    .font(.caption.weight(.semibold))
                    .tint(.accentColor)

                if vm.project.vfx.embersEnabled {
                    LabeledSlider(title: "Embers Intensity", value: $vm.project.vfx.embersIntensity, range: 0.0...1.2, format: "%.0f%%", displayScale: 100)
                    LabeledSlider(title: "Embers Rise Speed", value: $vm.project.vfx.embersSpeed, range: 0.2...2.5, format: "%.2fx")
                }
            }

            Divider().background(Color.white.opacity(0.1))

            // Volumetric Mist / Smoke Drift
            VStack(spacing: 10) {
                Toggle("Soft Mist / Smoke Drift", isOn: $vm.project.vfx.mistEnabled)
                    .font(.caption.weight(.semibold))
                    .tint(.accentColor)

                if vm.project.vfx.mistEnabled {
                    LabeledSlider(title: "Mist Opacity", value: $vm.project.vfx.mistOpacity, range: 0.0...0.9, format: "%.0f%%", displayScale: 100)
                    LabeledSlider(title: "Mist Drift Speed", value: $vm.project.vfx.mistSpeed, range: 0.1...2.2, format: "%.2fx")
                }
            }

            Divider().background(Color.white.opacity(0.1))

            // Vignette & Cinematic Color Grade
            VStack(spacing: 10) {
                HStack {
                    Text("Cinematic Color Grade & Vignette")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.white.opacity(0.9))
                    Spacer()
                }
                LabeledSlider(title: "Dramatic Vignette", value: $vm.project.vfx.vignetteIntensity, range: 0.0...1.0, format: "%.0f%%", displayScale: 100)
                LabeledSlider(title: "Warmth / Grade", value: $vm.project.vfx.warmth, range: -0.5...0.6, format: "%+.2f")
                LabeledSlider(title: "Exposure", value: $vm.project.vfx.exposure, range: -0.5...0.5, format: "%+.2f EV")
                LabeledSlider(title: "Contrast", value: $vm.project.vfx.contrast, range: 0.75...1.5, format: "%.2fx")
                LabeledSlider(title: "Saturation", value: $vm.project.vfx.saturation, range: 0.5...1.6, format: "%.2fx")
            }
        }
    }
}
