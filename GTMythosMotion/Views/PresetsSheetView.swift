import SwiftUI

struct PresetsSheetView: View {
    @ObservedObject var vm: MotionStudioViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var presetName: String = ""

    var body: some View {
        NavigationStack {
            List {
                Section("Save Current Project as JSON Preset") {
                    TextField("Preset Name (e.g. Shiv Tandav Reveal)", text: $presetName)
                        .textInputAutocapitalization(.words)

                    Button {
                        let nameToSave = presetName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            ? vm.project.name
                            : presetName
                        vm.saveCurrentProjectAsPreset(name: nameToSave)
                        presetName = ""
                    } label: {
                        Label("Save Preset Locally", systemImage: "tray.and.arrow.down.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                }

                Section("Saved On-Device Presets (\(vm.savedPresets.count))") {
                    if vm.savedPresets.isEmpty {
                        Text("No saved presets yet. Save your favorite camera & VFX setups above to reuse daily.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(vm.savedPresets) { preset in
                            Button {
                                vm.loadPreset(preset)
                                dismiss()
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(preset.name)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundColor(.primary)
                                        Text("\(String(format: "%.1fs", preset.duration)) • \(preset.camera.easing.rawValue) • \(preset.exportSettings.fps.label)")
                                            .font(.caption2)
                                            .foregroundColor(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: "arrow.down.circle")
                                        .foregroundColor(.accentColor)
                                }
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) {
                                    vm.deletePreset(preset)
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Project Presets")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear {
                presetName = vm.project.name
            }
        }
    }
}
