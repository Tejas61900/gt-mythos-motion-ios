import SwiftUI
import UIKit

struct ExportSheetView: View {
    @ObservedObject var vm: MotionStudioViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var showShareSheet = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Output Format (9:16 Vertical)") {
                    HStack {
                        Text("Resolution")
                        Spacer()
                        Text("\(vm.project.exportSettings.width) × \(vm.project.exportSettings.height)")
                            .foregroundColor(.secondary)
                    }

                    Picker("Frame Rate", selection: $vm.project.exportSettings.fps) {
                        ForEach(ExportFPS.allCases) { fps in
                            Text(fps.label).tag(fps)
                        }
                    }

                    Picker("Video Codec", selection: $vm.project.exportSettings.codec) {
                        ForEach(ExportCodec.allCases) { codec in
                            Text(codec.rawValue).tag(codec)
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Target Bitrate")
                            Spacer()
                            Text(String(format: "%.1f Mbps", vm.project.exportSettings.bitrateMbps))
                                .foregroundColor(.accentColor)
                                .monospacedDigit()
                        }
                        Slider(value: $vm.project.exportSettings.bitrateMbps, in: 12.0...15.0, step: 0.5)
                            .tint(.accentColor)
                    }
                }

                Section("Hybrid Gemini Workflow Audio") {
                    Toggle("Include Reference Audio Track", isOn: $vm.project.exportSettings.includeAudio)
                        .tint(.accentColor)
                    Text("Off by default to export a clean silent 9:16 MP4 ready for final Gemini voiceover, SFX, music, and subtitles.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }

                Section("Deterministic Offline Metal Render") {
                    if vm.isExporting {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("Rendering frame-by-frame...")
                                    .font(.subheadline.weight(.medium))
                                Spacer()
                                Text("\(Int((vm.exportProgress * 100).rounded()))%")
                                    .font(.subheadline.monospacedDigit().weight(.semibold))
                                    .foregroundColor(.accentColor)
                            }
                            ProgressView(value: vm.exportProgress)
                                .tint(.accentColor)

                            Button(role: .destructive) {
                                vm.cancelExport()
                            } label: {
                                Label("Cancel Export", systemImage: "xmark.circle.fill")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                        }
                        .padding(.vertical, 4)
                    } else {
                        Button {
                            vm.startExport()
                        } label: {
                            Label("Render & Export MP4 (\(String(format: "%.1fs", vm.project.duration)))", systemImage: "film.stack")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                        }
                        .buttonStyle(.borderedProminent)
                    }

                    if let errorMsg = vm.exportErrorMessage {
                        Text(errorMsg)
                            .font(.caption)
                            .foregroundColor(.red)
                    }
                }

                if let exportedURL = vm.exportedVideoURL {
                    Section("Finished MP4 Ready") {
                        HStack {
                            Image(systemName: "checkmark.seal.fill")
                                .foregroundColor(.green)
                            Text(exportedURL.lastPathComponent)
                                .font(.caption.monospaced())
                                .lineLimit(1)
                        }

                        Button {
                            vm.saveExportedVideoToPhotos()
                        } label: {
                            Label("Save to Photos Library", systemImage: "square.and.arrow.down")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)

                        Button {
                            showShareSheet = true
                        } label: {
                            Label("Share / Save to Files", systemImage: "square.and.arrow.up")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)

                        if let msg = vm.photoSaveMessage {
                            Text(msg)
                                .font(.caption)
                                .foregroundColor(.accentColor)
                        }
                    }
                }
            }
            .navigationTitle("Export 9:16 MP4")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") {
                        if vm.isExporting {
                            vm.cancelExport()
                        }
                        dismiss()
                    }
                }
            }
            .sheet(isPresented: $showShareSheet) {
                if let url = vm.exportedVideoURL {
                    ActivityShareSheet(items: [url])
                }
            }
        }
    }
}

struct ActivityShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
