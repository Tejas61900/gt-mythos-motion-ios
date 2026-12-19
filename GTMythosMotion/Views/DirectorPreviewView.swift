import SwiftUI
import UIKit

struct DirectorPreviewView: View {
    @ObservedObject var vm: DirectorStudioViewModel
    let project: LoadedDirectorProject

    @State private var showFineTune = false
    @State private var showShareSheet = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            // Full-Bleed 9:16 Metal Preview (paused during export to avoid GPU/cache contention)
            MetalViewportV2(
                renderer: vm.renderer,
                project: project,
                currentTime: vm.currentTime,
                isPausedForExport: vm.isRendering
            )
            .aspectRatio(9.0 / 16.0, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .onTapGesture {
                if !vm.isRendering {
                    vm.togglePlayPause()
                }
            }

            // Minimal HUD Overlay
            VStack {
                // Top Bar
                HStack(spacing: 10) {
                    Button {
                        vm.closeProject()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.subheadline.weight(.bold))
                            .frame(width: 36, height: 36)
                            .background(.ultraThinMaterial)
                            .clipShape(Circle())
                            .foregroundColor(.white)
                    }

                    VStack(alignment: .leading, spacing: 1) {
                        Text(project.script.title)
                            .font(.subheadline.weight(.bold))
                            .foregroundColor(.white)
                            .lineLimit(1)
                        Text("\(project.script.scenes.count) scenes • \(String(format: "%.1fs", project.totalDuration))")
                            .font(.caption2)
                            .foregroundColor(.white.opacity(0.75))
                    }

                    Spacer()

                    Button {
                        vm.exportFPS = (vm.exportFPS == 30) ? 60 : 30
                    } label: {
                        Text("\(vm.exportFPS)fps")
                            .font(.caption.weight(.bold).monospacedDigit())
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(.ultraThinMaterial)
                            .cornerRadius(16)
                            .foregroundColor(.white)
                    }
                    .disabled(vm.isRendering)

                    Button {
                        withAnimation(.spring()) {
                            showFineTune.toggle()
                        }
                    } label: {
                        Label("Fine-Tune", systemImage: "slider.horizontal.3")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 11)
                            .padding(.vertical, 7)
                            .background(.ultraThinMaterial)
                            .cornerRadius(16)
                            .foregroundColor(.accentColor)
                    }
                    .disabled(vm.isRendering)
                }
                .padding(.horizontal, 14)
                .padding(.top, 8)

                if let toast = vm.statusToast {
                    Text(toast)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(.ultraThinMaterial)
                        .cornerRadius(20)
                        .padding(.top, 6)
                }

                Spacer()

                if showFineTune {
                    FineTuneDrawerView(vm: vm, isPresented: $showFineTune)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                } else {
                    bottomControls
                }
            }
        }
        .sheet(isPresented: $showShareSheet) {
            if let url = vm.renderedVideoURL {
                ShareActivitySheet(items: [url])
            }
        }
    }

    private var bottomControls: some View {
        VStack(spacing: 12) {
            // Slim timeline scrubber
            HStack(spacing: 10) {
                Button {
                    vm.togglePlayPause()
                } label: {
                    Image(systemName: vm.isPlaying ? "pause.fill" : "play.fill")
                        .font(.caption.weight(.bold))
                        .frame(width: 30, height: 30)
                        .background(.ultraThinMaterial)
                        .clipShape(Circle())
                        .foregroundColor(.white)
                }
                .disabled(vm.isRendering)

                Slider(
                    value: Binding(
                        get: { vm.currentTime },
                        set: { vm.seek(to: $0) }
                    ),
                    in: 0...max(0.1, project.totalDuration)
                )
                .tint(.accentColor)
                .disabled(vm.isRendering)

                Text(String(format: "%.1fs", vm.currentTime))
                    .font(.caption2.monospacedDigit())
                    .foregroundColor(.white.opacity(0.85))
                    .frame(width: 38, alignment: .trailing)
            }
            .padding(.horizontal, 16)

            // 1-Tap Render & Save CTA / Progress / Share
            if vm.isRendering {
                VStack(spacing: 8) {
                    HStack {
                        Text("Rendering 1080×1920 @ \(vm.exportFPS)fps...")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.white)
                        Spacer()
                        Text("\(Int((vm.renderProgress * 100).rounded()))%")
                            .font(.caption.weight(.bold).monospacedDigit())
                            .foregroundColor(.accentColor)
                    }
                    ProgressView(value: vm.renderProgress)
                        .tint(.accentColor)

                    Button(role: .destructive) {
                        vm.cancelRender()
                    } label: {
                        Text("Cancel Render")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.red)
                    }
                }
                .padding(14)
                .background(.ultraThinMaterial)
                .cornerRadius(16)
                .padding(.horizontal, 16)
            } else {
                if let banner = vm.savedToPhotosBanner {
                    HStack {
                        Image(systemName: "checkmark.seal.fill")
                            .foregroundColor(.green)
                        Text(banner)
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.white)
                        Spacer()
                        if vm.renderedVideoURL != nil {
                            Button("Share") {
                                showShareSheet = true
                            }
                            .font(.caption.weight(.bold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Color.accentColor)
                            .foregroundColor(.black)
                            .cornerRadius(10)
                        }
                    }
                    .padding(12)
                    .background(.ultraThinMaterial)
                    .cornerRadius(14)
                    .padding(.horizontal, 16)
                }

                Button {
                    vm.renderAndSaveToPhotos()
                } label: {
                    Label("Render & Save to Photos", systemImage: "film.stack.fill")
                        .font(.headline.weight(.bold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 15)
                        .background(Color.accentColor)
                        .foregroundColor(.black)
                        .cornerRadius(16)
                        .shadow(color: Color.accentColor.opacity(0.35), radius: 10, x: 0, y: 4)
                }
                .padding(.horizontal, 16)
            }
        }
        .padding(.bottom, 12)
    }
}

struct ShareActivitySheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
