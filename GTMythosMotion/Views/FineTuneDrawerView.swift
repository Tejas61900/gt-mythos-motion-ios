import SwiftUI
import PhotosUI

struct FineTuneDrawerView: View {
    @ObservedObject var vm: DirectorStudioViewModel
    @Binding var isPresented: Bool
    @State private var selectedIndex: Int = 0
    @State private var swapPickerItem: PhotosPickerItem?

    var body: some View {
        VStack(spacing: 16) {
            HStack {
                Text("Fine-Tune Scene")
                    .font(.headline.weight(.bold))
                    .foregroundColor(.white)
                Spacer()
                Button("Done") {
                    vm.loopingSceneIndex = nil
                    isPresented = false
                }
                .font(.subheadline.weight(.semibold))
                .foregroundColor(.accentColor)
            }

            if let project = vm.activeProject, !project.script.scenes.isEmpty {
                let safeIdx = min(selectedIndex, project.script.scenes.count - 1)
                let scene = project.script.scenes[safeIdx]

                // Scene Filmstrip
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(project.script.scenes.enumerated()), id: \.element.id) { idx, sc in
                            let isSel = idx == safeIdx
                            Button {
                                selectedIndex = idx
                                vm.loopingSceneIndex = idx
                                if idx < project.sceneTimings.count {
                                    vm.seek(to: project.sceneTimings[idx].startTime)
                                }
                            } label: {
                                VStack(spacing: 4) {
                                    Text("Scene \(idx + 1)")
                                        .font(.caption.weight(.bold))
                                    Text(sc.choreography.displayName)
                                        .font(.system(size: 10))
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(isSel ? Color.accentColor.opacity(0.24) : Color.white.opacity(0.08))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10)
                                        .stroke(isSel ? Color.accentColor : Color.clear, lineWidth: 1.2)
                                )
                                .cornerRadius(10)
                                .foregroundColor(isSel ? .accentColor : .white)
                            }
                        }
                    }
                }

                // Control 1: 3-Step Intensity Pill
                VStack(alignment: .leading, spacing: 6) {
                    Text("Motion & VFX Intensity")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.secondary)
                    Picker("Intensity", selection: Binding(
                        get: { scene.intensity },
                        set: { vm.setSceneIntensity($0, at: safeIdx) }
                    )) {
                        ForEach(IntensityLevel.allCases) { level in
                            Text(level.rawValue).tag(level)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                // Controls 2 & 3: Re-Roll Motion + Swap Image
                HStack(spacing: 10) {
                    Button {
                        vm.reRollSceneMotion(at: safeIdx)
                    } label: {
                        Label("Re-Roll Motion", systemImage: "dice.fill")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(Color.white.opacity(0.10))
                            .foregroundColor(.white)
                            .cornerRadius(12)
                    }

                    PhotosPicker(selection: $swapPickerItem, matching: .images) {
                        Label("Swap Image", systemImage: "photo.badge.arrow.down")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(Color.accentColor.opacity(0.20))
                            .foregroundColor(.accentColor)
                            .cornerRadius(12)
                    }
                }
            }
        }
        .padding(18)
        .background(.ultraThinMaterial)
        .cornerRadius(22)
        .padding(.horizontal, 10)
        .onAppear {
            vm.loopingSceneIndex = selectedIndex
        }
        .onDisappear {
            vm.loopingSceneIndex = nil
        }
        .onChange(of: swapPickerItem) { newItem in
            guard let newItem = newItem else { return }
            let idx = selectedIndex
            Task {
                if let data = try? await newItem.loadTransferable(type: Data.self),
                   let img = UIImage(data: data) {
                    await MainActor.run {
                        vm.swapSceneImage(img, at: idx)
                        swapPickerItem = nil
                    }
                }
            }
        }
    }
}
