import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

struct AutoMagicSheetView: View {
    @ObservedObject var vm: DirectorStudioViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var selectedItems: [PhotosPickerItem] = []
    @State private var loadedImages: [UIImage] = []
    @State private var selectedVibe: VibePreset = .divineEpic
    @State private var selectedAudioURL: URL?
    @State private var showAudioImporter = false
    @State private var isLoadingPhotos = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    // Step 1: Pick 1-8 Photos
                    VStack(alignment: .leading, spacing: 10) {
                        Text("1. Select 1–8 Scene Images")
                            .font(.subheadline.weight(.bold))
                            .foregroundColor(.white)

                        PhotosPicker(
                            selection: $selectedItems,
                            maxSelectionCount: 8,
                            matching: .images
                        ) {
                            HStack {
                                Image(systemName: "photo.stack.fill")
                                Text(loadedImages.isEmpty ? "Pick Photos from Library" : "\(loadedImages.count) Scene(s) Selected — Tap to Change")
                                    .font(.subheadline.weight(.semibold))
                                Spacer()
                                if isLoadingPhotos {
                                    ProgressView()
                                } else {
                                    Image(systemName: "chevron.right")
                                }
                            }
                            .padding(14)
                            .background(Color.accentColor.opacity(0.18))
                            .foregroundColor(.accentColor)
                            .cornerRadius(12)
                        }

                        if !loadedImages.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(Array(loadedImages.enumerated()), id: \.offset) { idx, img in
                                        ZStack(alignment: .topLeading) {
                                            Image(uiImage: img)
                                                .resizable()
                                                .scaledToFill()
                                                .frame(width: 68, height: 112)
                                                .clipped()
                                                .cornerRadius(8)
                                            Text("\(idx + 1)")
                                                .font(.caption2.weight(.bold))
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(Color.black.opacity(0.75))
                                                .foregroundColor(.accentColor)
                                                .cornerRadius(6)
                                                .padding(4)
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // Optional Audio Track
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Optional Voiceover / Music Track")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.secondary)

                        HStack {
                            Button {
                                showAudioImporter = true
                            } label: {
                                Label(
                                    selectedAudioURL?.lastPathComponent ?? "+ Attach MP3 / WAV (Auto Beat-Sync)",
                                    systemImage: "waveform"
                                )
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 11)
                                .padding(.horizontal, 12)
                                .background(Color.white.opacity(0.08))
                                .foregroundColor(.white)
                                .cornerRadius(10)
                            }

                            if selectedAudioURL != nil {
                                Button {
                                    selectedAudioURL = nil
                                } label: {
                                    Image(systemName: "xmark")
                                        .frame(width: 38, height: 38)
                                        .background(Color.red.opacity(0.18))
                                        .foregroundColor(.red)
                                        .cornerRadius(10)
                                }
                            }
                        }
                    }

                    // Step 2: Pick Vibe
                    VStack(alignment: .leading, spacing: 10) {
                        Text("2. Pick Your Mythological Vibe")
                            .font(.subheadline.weight(.bold))
                            .foregroundColor(.white)

                        ForEach(VibePreset.allCases) { vibe in
                            let isSel = selectedVibe == vibe
                            Button {
                                selectedVibe = vibe
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: vibe.systemImage)
                                        .font(.title3)
                                        .foregroundColor(isSel ? .black : .accentColor)
                                        .frame(width: 40, height: 40)
                                        .background(isSel ? Color.accentColor : Color.accentColor.opacity(0.16))
                                        .cornerRadius(10)

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(vibe.displayName)
                                            .font(.subheadline.weight(.bold))
                                            .foregroundColor(.white)
                                        Text(vibe.subtitle)
                                            .font(.caption)
                                            .foregroundColor(.white.opacity(0.72))
                                    }
                                    Spacer()
                                    if isSel {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundColor(.accentColor)
                                    }
                                }
                                .padding(12)
                                .background(isSel ? Color.accentColor.opacity(0.16) : Color.white.opacity(0.06))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12)
                                        .stroke(isSel ? Color.accentColor : Color.white.opacity(0.1), lineWidth: 1.2)
                                )
                                .cornerRadius(12)
                            }
                        }
                    }

                    // Step 3: Build Reel
                    Button {
                        let imgs = loadedImages
                        let vibe = selectedVibe
                        let audio = selectedAudioURL
                        dismiss()
                        vm.createAutoMagicReel(images: imgs, vibe: vibe, audioURL: audio)
                    } label: {
                        Label("Auto-Direct 2.5D Reel", systemImage: "wand.and.stars")
                            .font(.headline.weight(.bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(loadedImages.isEmpty ? Color.gray.opacity(0.35) : Color.accentColor)
                            .foregroundColor(.black)
                            .cornerRadius(14)
                    }
                    .disabled(loadedImages.isEmpty || isLoadingPhotos)
                }
                .padding(16)
            }
            .background(Color(red: 0.06, green: 0.06, blue: 0.08).ignoresSafeArea())
            .navigationTitle("Auto-Magic Reel")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .onChange(of: selectedItems) { newItems in
                isLoadingPhotos = true
                Task {
                    var imgs: [UIImage] = []
                    for item in newItems {
                        if let data = try? await item.loadTransferable(type: Data.self),
                           let uiImg = UIImage(data: data) {
                            imgs.append(uiImg)
                        }
                    }
                    await MainActor.run {
                        loadedImages = imgs
                        isLoadingPhotos = false
                    }
                }
            }
            .fileImporter(
                isPresented: $showAudioImporter,
                allowedContentTypes: [.audio, .mp3, .wav, .mpeg4Audio],
                allowsMultipleSelection: false
            ) { result in
                if case .success(let urls) = result, let url = urls.first {
                    selectedAudioURL = url
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
