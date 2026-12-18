import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

struct LayerEditorView: View {
    @ObservedObject var vm: MotionStudioViewModel
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var showFileImporter = false

    private var currentLayer: SceneLayerConfig {
        vm.project.layer(for: vm.selectedLayerSlot)
    }

    var body: some View {
        VStack(spacing: 14) {
            // Layer Slot Selector
            HStack(spacing: 8) {
                ForEach(LayerSlot.allCases) { slot in
                    let isSelected = vm.selectedLayerSlot == slot
                    let hasImage = vm.layerThumbnails[slot] != nil
                    Button {
                        vm.selectedLayerSlot = slot
                    } label: {
                        VStack(spacing: 4) {
                            ZStack(alignment: .topTrailing) {
                                Image(systemName: slot.systemImage)
                                    .font(.system(size: 16, weight: .semibold))
                                if hasImage {
                                    Circle()
                                        .fill(Color.green)
                                        .frame(width: 7, height: 7)
                                        .offset(x: 4, y: -3)
                                }
                            }
                            Text(slot.shortName)
                                .font(.caption2.weight(.semibold))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(isSelected ? Color.accentColor.opacity(0.22) : Color.white.opacity(0.06))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .stroke(isSelected ? Color.accentColor : Color.white.opacity(0.1), lineWidth: 1)
                        )
                        .cornerRadius(10)
                        .foregroundColor(isSelected ? .accentColor : .white)
                    }
                }
            }

            // Import & Visibility Actions
            HStack(spacing: 8) {
                PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                    Label("Photos", systemImage: "photo.on.rectangle")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(Color.accentColor.opacity(0.18))
                        .foregroundColor(.accentColor)
                        .cornerRadius(8)
                }

                Button {
                    showFileImporter = true
                } label: {
                    Label("Files", systemImage: "folder")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(Color.white.opacity(0.08))
                        .foregroundColor(.white)
                        .cornerRadius(8)
                }

                Button {
                    var cfg = currentLayer
                    cfg.isVisible.toggle()
                    vm.project.updateLayer(cfg)
                } label: {
                    Image(systemName: currentLayer.isVisible ? "eye.fill" : "eye.slash.fill")
                        .font(.caption.weight(.semibold))
                        .frame(width: 38, height: 34)
                        .background(Color.white.opacity(0.08))
                        .foregroundColor(currentLayer.isVisible ? .white : .gray)
                        .cornerRadius(8)
                }

                Button {
                    vm.resetLayerTransform(for: vm.selectedLayerSlot)
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.caption.weight(.semibold))
                        .frame(width: 38, height: 34)
                        .background(Color.white.opacity(0.08))
                        .foregroundColor(.white)
                        .cornerRadius(8)
                }

                Button {
                    vm.clearLayerImage(for: vm.selectedLayerSlot)
                } label: {
                    Image(systemName: "trash")
                        .font(.caption.weight(.semibold))
                        .frame(width: 38, height: 34)
                        .background(Color.red.opacity(0.16))
                        .foregroundColor(.red)
                        .cornerRadius(8)
                }
            }

            // Blend Mode Picker
            HStack {
                Text("Blend Mode")
                    .font(.caption.weight(.medium))
                    .foregroundColor(.secondary)
                Spacer()
                Picker("Blend Mode", selection: binding(\.blendMode)) {
                    ForEach(LayerBlendMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 210)
            }

            // Transform & Parallax Sliders
            Group {
                LabeledSlider(title: "Scale", value: binding(\.scale), range: 0.25...2.8, format: "%.2fx")
                LabeledSlider(title: "Position X", value: binding(\.positionX), range: -1.0...1.0, format: "%.2f")
                LabeledSlider(title: "Position Y", value: binding(\.positionY), range: -1.0...1.0, format: "%.2f")
                LabeledSlider(title: "Rotation", value: binding(\.rotationDegrees), range: -180...180, format: "%.0f°")
                LabeledSlider(title: "Opacity", value: binding(\.opacity), range: 0.0...1.0, format: "%.0f%%", displayScale: 100)
                LabeledSlider(title: "Z-Depth Parallax", value: binding(\.zDepth), range: 0.0...2.4, format: "%.2fx")
            }

            Divider().background(Color.white.opacity(0.1))

            // Idle Breathing / Float Oscillation
            Group {
                LabeledSlider(title: "Idle Breathing Amp", value: binding(\.breathingAmplitude), range: 0.0...0.08, format: "%.3f")
                LabeledSlider(title: "Breathing Speed", value: binding(\.breathingSpeed), range: 0.2...3.0, format: "%.2f Hz")
            }
        }
        .onChange(of: selectedPhotoItem) { newItem in
            guard let newItem = newItem else { return }
            let slot = vm.selectedLayerSlot
            Task {
                if let data = try? await newItem.loadTransferable(type: Data.self),
                   let image = UIImage(data: data) {
                    await MainActor.run {
                        vm.importLayerImage(image, for: slot)
                        selectedPhotoItem = nil
                    }
                }
            }
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.png, .jpeg, .image],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first {
                vm.importLayerFile(from: url, for: vm.selectedLayerSlot)
            }
        }
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<SceneLayerConfig, Value>) -> Binding<Value> {
        Binding(
            get: { vm.project.layer(for: vm.selectedLayerSlot)[keyPath: keyPath] },
            set: { newValue in
                var cfg = vm.project.layer(for: vm.selectedLayerSlot)
                cfg[keyPath: keyPath] = newValue
                vm.project.updateLayer(cfg)
            }
        )
    }
}

struct LabeledSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var format: String = "%.2f"
    var displayScale: Double = 1.0

    var body: some View {
        VStack(spacing: 4) {
            HStack {
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundColor(.white.opacity(0.85))
                Spacer()
                Text(String(format: format, value * displayScale))
                    .font(.caption.monospacedDigit())
                    .foregroundColor(.accentColor)
            }
            Slider(value: $value, in: range)
                .tint(.accentColor)
        }
    }
}
