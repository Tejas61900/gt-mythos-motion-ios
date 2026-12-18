import SwiftUI

struct CameraEditorView: View {
    @ObservedObject var vm: MotionStudioViewModel
    @State private var selectedKeyframeTab: KeyframeTab = .start

    enum KeyframeTab: String, CaseIterable, Identifiable {
        case start = "Start"
        case mid = "Mid"
        case end = "End"
        var id: String { rawValue }
    }

    var body: some View {
        VStack(spacing: 14) {
            // Keyframe Selector
            Picker("Keyframe", selection: $selectedKeyframeTab) {
                Text("Start").tag(KeyframeTab.start)
                if vm.project.camera.hasMidKeyframe {
                    Text("Mid").tag(KeyframeTab.mid)
                }
                Text("End").tag(KeyframeTab.end)
            }
            .pickerStyle(.segmented)
            .onChange(of: selectedKeyframeTab) { tab in
                switch tab {
                case .start: vm.seek(to: 0.0)
                case .mid: vm.seek(to: vm.project.duration * vm.project.camera.midTime)
                case .end: vm.seek(to: vm.project.duration)
                }
            }

            Toggle("Enable Mid Keyframe", isOn: $vm.project.camera.hasMidKeyframe)
                .font(.caption.weight(.medium))
                .tint(.accentColor)
                .onChange(of: vm.project.camera.hasMidKeyframe) { enabled in
                    if !enabled && selectedKeyframeTab == .mid {
                        selectedKeyframeTab = .start
                    }
                }

            if vm.project.camera.hasMidKeyframe && selectedKeyframeTab == .mid {
                LabeledSlider(
                    title: "Mid Keyframe Position",
                    value: $vm.project.camera.midTime,
                    range: 0.1...0.9,
                    format: "%.0f%%",
                    displayScale: 100
                )
            }

            // Active Keyframe Controls
            Group {
                LabeledSlider(title: "Camera Zoom", value: activeKeyframeBinding(\.zoom), range: 0.65...2.2, format: "%.2fx")
                LabeledSlider(title: "Pan X", value: activeKeyframeBinding(\.panX), range: -0.45...0.45, format: "%.2f")
                LabeledSlider(title: "Pan Y", value: activeKeyframeBinding(\.panY), range: -0.45...0.45, format: "%.2f")
                LabeledSlider(title: "Camera Tilt", value: activeKeyframeBinding(\.tiltDegrees), range: -12.0...12.0, format: "%.1f°")
            }

            Divider().background(Color.white.opacity(0.1))

            // Easing Curve Picker
            HStack {
                Text("Easing Curve")
                    .font(.caption.weight(.medium))
                    .foregroundColor(.white.opacity(0.85))
                Spacer()
                Picker("Easing", selection: $vm.project.camera.easing) {
                    ForEach(EasingCurve.allCases) { curve in
                        Text(curve.rawValue).tag(curve)
                    }
                }
                .pickerStyle(.menu)
                .tint(.accentColor)
            }

            Divider().background(Color.white.opacity(0.1))

            // Micro-Shake on Impact Beats
            Toggle("Impact Micro-Shake", isOn: $vm.project.camera.shakeEnabled)
                .font(.caption.weight(.medium))
                .tint(.accentColor)

            if vm.project.camera.shakeEnabled {
                LabeledSlider(title: "Shake Intensity", value: $vm.project.camera.shakeIntensity, range: 0.0...1.0, format: "%.0f%%", displayScale: 100)
                LabeledSlider(title: "Shake Frequency", value: $vm.project.camera.shakeFrequency, range: 8.0...32.0, format: "%.0f Hz")
                LabeledSlider(title: "Impact Beat Time", value: $vm.project.camera.shakeBeatTime, range: 0.0...1.0, format: "%.0f%%", displayScale: 100)
            }
        }
    }

    private func activeKeyframeBinding(_ keyPath: WritableKeyPath<CameraKeyframe, Double>) -> Binding<Double> {
        Binding(
            get: {
                switch selectedKeyframeTab {
                case .start: return vm.project.camera.start[keyPath: keyPath]
                case .mid: return vm.project.camera.mid[keyPath: keyPath]
                case .end: return vm.project.camera.end[keyPath: keyPath]
                }
            },
            set: { newValue in
                switch selectedKeyframeTab {
                case .start: vm.project.camera.start[keyPath: keyPath] = newValue
                case .mid: vm.project.camera.mid[keyPath: keyPath] = newValue
                case .end: vm.project.camera.end[keyPath: keyPath] = newValue
                }
            }
        )
    }
}
