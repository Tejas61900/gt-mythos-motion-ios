import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @StateObject private var vm = MotionStudioViewModel()
    @State private var selectedTab: EditorTab = .templates
    @State private var showExportSheet = false
    @State private var showPresetsSheet = false
    @State private var showAudioImporter = false

    enum EditorTab: String, CaseIterable, Identifiable {
        case templates = "Templates"
        case layers = "Layers"
        case camera = "Camera"
        case vfx = "VFX"
        var id: String { rawValue }
    }

    var body: some View {
        ZStack {
            Color(red: 0.06, green: 0.06, blue: 0.08).ignoresSafeArea()

            VStack(spacing: 10) {
                topBar

                // 9:16 Real-Time Metal Viewport
                ZStack(alignment: .top) {
                    MetalPreviewView(
                        renderer: vm.renderer,
                        project: vm.project,
                        currentTime: vm.currentTime
                    )
                    .aspectRatio(9.0 / 16.0, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(Color.accentColor.opacity(0.35), lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(0.6), radius: 12, x: 0, y: 6)

                    if let banner = vm.statusBanner {
                        Text(banner)
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(.ultraThinMaterial)
                            .cornerRadius(20)
                            .padding(.top, 10)
                            .transition(.opacity)
                    }
                }
                .frame(maxHeight: 330)

                // Timeline Scrubber & Playback Bar
                timelineBar

                // Editor Section Picker
                Picker("Editor Tab", selection: $selectedTab) {
                    ForEach(EditorTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 14)

                // Scrollable Control Panel
                ScrollView(showsIndicators: false) {
                    Group {
                        switch selectedTab {
                        case .templates:
                            templatesAndTimingPanel
                        case .layers:
                            LayerEditorView(vm: vm)
                        case .camera:
                            CameraEditorView(vm: vm)
                        case .vfx:
                            VFXEditorView(vm: vm)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }
            }
            .padding(.top, 4)
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showExportSheet) {
            ExportSheetView(vm: vm)
        }
        .sheet(isPresented: $showPresetsSheet) {
            PresetsSheetView(vm: vm)
        }
        .fileImporter(
            isPresented: $showAudioImporter,
            allowedContentTypes: [.audio, .mp3, .wav, .mpeg4Audio],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first {
                vm.importAudioFile(from: url)
            }
        }
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text("GT Mythos Motion")
                    .font(.headline.weight(.bold))
                    .foregroundColor(.white)
                Text("9:16 Metal 2.5D Studio")
                    .font(.caption2)
                    .foregroundColor(.accentColor)
            }

            Spacer()

            Button {
                showPresetsSheet = true
            } label: {
                Image(systemName: "folder.badge.gearshape")
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 34, height: 34)
                    .background(Color.white.opacity(0.09))
                    .foregroundColor(.white)
                    .cornerRadius(9)
            }

            Button {
                vm.loadDemoScene()
            } label: {
                Image(systemName: "wand.and.stars")
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 34, height: 34)
                    .background(Color.white.opacity(0.09))
                    .foregroundColor(.white)
                    .cornerRadius(9)
            }

            Button {
                showExportSheet = true
            } label: {
                Label("Export", systemImage: "square.and.arrow.up")
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 12)
                    .frame(height: 34)
                    .background(Color.accentColor)
                    .foregroundColor(.black)
                    .cornerRadius(9)
            }
        }
        .padding(.horizontal, 14)
    }

    private var timelineBar: some View {
        HStack(spacing: 10) {
            Button {
                vm.togglePlayPause()
            } label: {
                Image(systemName: vm.isPlaying ? "pause.fill" : "play.fill")
                    .font(.subheadline.weight(.bold))
                    .frame(width: 34, height: 34)
                    .background(Color.accentColor.opacity(0.2))
                    .foregroundColor(.accentColor)
                    .cornerRadius(9)
            }

            Slider(
                value: Binding(
                    get: { vm.currentTime },
                    set: { vm.seek(to: $0) }
                ),
                in: 0...max(0.1, vm.project.duration)
            )
            .tint(.accentColor)

            Text(String(format: "%.1fs / %.1fs", vm.currentTime, vm.project.duration))
                .font(.caption2.monospacedDigit())
                .foregroundColor(.secondary)
                .frame(width: 78, alignment: .trailing)
        }
        .padding(.horizontal, 14)
    }

    private var templatesAndTimingPanel: some View {
        VStack(spacing: 14) {
            // 4 One-Tap GT Mythos Starter Templates
            VStack(alignment: .leading, spacing: 8) {
                Text("GT Mythos Starter Templates")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.secondary)

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    ForEach(StarterTemplate.allCases) { template in
                        Button {
                            vm.applyTemplate(template)
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Image(systemName: template.systemImage)
                                        .foregroundColor(.accentColor)
                                    Text(template.rawValue)
                                        .font(.caption.weight(.bold))
                                        .foregroundColor(.white)
                                        .lineLimit(1)
                                }
                                Text(template.subtitle)
                                    .font(.caption2)
                                    .foregroundColor(.white.opacity(0.7))
                                    .multilineTextAlignment(.leading)
                                    .lineLimit(2)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                            .background(Color.white.opacity(0.06))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10)
                                    .stroke(Color.white.opacity(0.1), lineWidth: 1)
                            )
                            .cornerRadius(10)
                        }
                    }
                }
            }

            Divider().background(Color.white.opacity(0.1))

            // Clip Duration
            LabeledSlider(
                title: "Clip Duration",
                value: $vm.project.duration,
                range: 2.0...30.0,
                format: "%.1f s"
            )

            Divider().background(Color.white.opacity(0.1))

            // Optional Reference Audio Timing Guide
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Reference Audio Timing Guide")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.secondary)
                    Spacer()
                    Text("Muted on export by default")
                        .font(.caption2)
                        .foregroundColor(.secondary.opacity(0.8))
                }

                HStack(spacing: 8) {
                    Button {
                        showAudioImporter = true
                    } label: {
                        Label(
                            vm.audioPlayer.loadedFilename ?? "Import MP3 / WAV Guide",
                            systemImage: "waveform"
                        )
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .padding(.horizontal, 10)
                        .background(Color.white.opacity(0.08))
                        .foregroundColor(.white)
                        .cornerRadius(8)
                    }

                    if vm.audioPlayer.audioDuration >= 2.0 {
                        Button {
                            vm.matchDurationToAudio()
                        } label: {
                            Text("Match \(String(format: "%.1fs", vm.audioPlayer.audioDuration))")
                                .font(.caption2.weight(.bold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 9)
                                .background(Color.accentColor.opacity(0.22))
                                .foregroundColor(.accentColor)
                                .cornerRadius(8)
                        }

                        Button {
                            vm.clearAudio()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption.weight(.bold))
                                .frame(width: 34, height: 34)
                                .background(Color.red.opacity(0.16))
                                .foregroundColor(.red)
                                .cornerRadius(8)
                        }
                    }
                }
            }
        }
    }
}
