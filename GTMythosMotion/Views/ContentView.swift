import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject var vm: DirectorStudioViewModel
    @Environment(\.scenePhase) private var scenePhase

    @State private var showBundlePicker = false
    @State private var showAutoMagicSheet = false
    @State private var showURLImportSheet = false
    @State private var remoteURLText = ""

    private var appVersionText: String {
        let ver = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "2.1.0"
        return "v\(ver)"
    }

    var body: some View {
        ZStack {
            if let project = vm.activeProject {
                DirectorPreviewView(vm: vm, project: project)
            } else {
                homeView
            }

            if vm.isLoadingProject {
                ZStack {
                    Color.black.opacity(0.72).ignoresSafeArea()
                    VStack(spacing: 14) {
                        ProgressView()
                            .scaleEffect(1.3)
                            .tint(.accentColor)
                        Text(vm.loadingMessage)
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(.white)
                            .multilineTextAlignment(.center)
                    }
                    .padding(24)
                    .background(.ultraThinMaterial)
                    .cornerRadius(18)
                    .padding(.horizontal, 32)
                }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            vm.refreshSavedBundles()
        }
        .onChange(of: scenePhase) { newPhase in
            if newPhase == .active {
                vm.refreshSavedBundles()
            }
        }
        .sheet(isPresented: $showAutoMagicSheet) {
            AutoMagicSheetView(vm: vm)
        }
        .sheet(isPresented: $showBundlePicker) {
            DocumentPickerSheet(contentTypes: [.item]) { url in
                vm.openDirectorBundle(url: url)
            }
        }
        .sheet(isPresented: $showURLImportSheet) {
            DirectURLImportSheet(urlText: $remoteURLText) { urlString in
                vm.openDirectorBundle(fromRemoteURLString: urlString)
            }
        }
        .alert(item: $vm.activeErrorAlert) { err in
            Alert(
                title: Text("Error • \(err.stage)"),
                message: Text(err.message),
                primaryButton: .default(Text("Copy Error")) {
                    UIPasteboard.general.string = err.copyableSummary
                    vm.showToast("Copied error details to clipboard")
                },
                secondaryButton: .cancel(Text("OK"))
            )
        }
    }

    private var homeView: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.06, green: 0.05, blue: 0.09), Color(red: 0.03, green: 0.03, blue: 0.05)],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    // Header with Version Pill
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Text("GT MYTHOS MOTION")
                                .font(.caption.weight(.heavy))
                                .tracking(1.6)
                                .foregroundColor(.accentColor)

                            Text(appVersionText)
                                .font(.caption2.weight(.bold).monospacedDigit())
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color.accentColor.opacity(0.20))
                                .foregroundColor(.accentColor)
                                .overlay(
                                    Capsule()
                                        .stroke(Color.accentColor.opacity(0.45), lineWidth: 1)
                                )
                                .clipShape(Capsule())

                            Spacer()
                        }

                        Text("1-Tap 2.5D Studio")
                            .font(.largeTitle.weight(.bold))
                            .foregroundColor(.white)

                        Text("Zero manual keyframing. Depth parallax, dynamic relighting, beat-synced VFX & Hindi subtitles rendered on A15 Metal.")
                            .font(.footnote)
                            .foregroundColor(.white.opacity(0.68))
                    }
                    .padding(.top, 14)

                    if let toast = vm.statusToast {
                        Text(toast)
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(Color.accentColor.opacity(0.2))
                            .foregroundColor(.accentColor)
                            .cornerRadius(10)
                    }

                    // Mode 1: Hero 1-Tap Director Bundle Card (Native UIDocumentPicker)
                    Button {
                        showBundlePicker = true
                    } label: {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Image(systemName: "shippingbox.fill")
                                    .font(.title2)
                                    .foregroundColor(.black)
                                    .frame(width: 48, height: 48)
                                    .background(Color.accentColor)
                                    .cornerRadius(12)
                                Spacer()
                                Text("1-TAP PRIMARY")
                                    .font(.caption2.weight(.heavy))
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(Color.accentColor.opacity(0.22))
                                    .foregroundColor(.accentColor)
                                    .cornerRadius(8)
                            }

                            Text("Import .gtmythos Bundle")
                                .font(.title3.weight(.bold))
                                .foregroundColor(.white)

                            Text("Open a Gemini-directed .gtmythos package from Files, Drive, or AirDrop to preview and render a full 60s Short with audio & Devanagari subtitles in 1 tap.")
                                .font(.caption)
                                .foregroundColor(.white.opacity(0.75))
                                .multilineTextAlignment(.leading)
                        }
                        .padding(18)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.white.opacity(0.07))
                        .overlay(
                            RoundedRectangle(cornerRadius: 18)
                                .stroke(Color.accentColor.opacity(0.55), lineWidth: 1.4)
                        )
                        .cornerRadius(18)
                    }

                    // Import from Direct URL
                    Button {
                        showURLImportSheet = true
                    } label: {
                        HStack(spacing: 14) {
                            Image(systemName: "link.circle.fill")
                                .font(.title2)
                                .foregroundColor(.accentColor)
                                .frame(width: 44, height: 44)
                                .background(Color.accentColor.opacity(0.14))
                                .cornerRadius(12)

                            VStack(alignment: .leading, spacing: 2) {
                                Text("Import from Direct URL")
                                    .font(.subheadline.weight(.bold))
                                    .foregroundColor(.white)
                                Text("Paste a direct GitHub Release / raw .gtmythos link")
                                    .font(.caption)
                                    .foregroundColor(.white.opacity(0.68))
                                    .multilineTextAlignment(.leading)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .foregroundColor(.white.opacity(0.45))
                        }
                        .padding(14)
                        .background(Color.white.opacity(0.05))
                        .overlay(
                            RoundedRectangle(cornerRadius: 15)
                                .stroke(Color.white.opacity(0.12), lineWidth: 1)
                        )
                        .cornerRadius(15)
                    }

                    // Saved Bundles in Files Auto-Scanner ("On My iPhone > GT Mythos Motion")
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Label("Saved Bundles in Files", systemImage: "folder.fill")
                                .font(.subheadline.weight(.bold))
                                .foregroundColor(.white)
                            Spacer()
                            Button {
                                vm.refreshSavedBundles()
                            } label: {
                                Label("Scan", systemImage: "arrow.clockwise")
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(.accentColor)
                            }
                        }

                        if vm.savedFileBundles.isEmpty {
                            Text("Drop .gtmythos files into Files → On My iPhone → GT Mythos Motion and they will appear here for 1-tap loading.")
                                .font(.caption)
                                .foregroundColor(.white.opacity(0.58))
                                .padding(12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.white.opacity(0.04))
                                .cornerRadius(12)
                        } else {
                            VStack(spacing: 8) {
                                ForEach(vm.savedFileBundles, id: \.path) { fileURL in
                                    Button {
                                        vm.openDirectorBundle(url: fileURL)
                                    } label: {
                                        HStack(spacing: 12) {
                                            Image(systemName: "doc.zipper")
                                                .font(.title3)
                                                .foregroundColor(.accentColor)
                                                .frame(width: 36, height: 36)
                                                .background(Color.accentColor.opacity(0.16))
                                                .cornerRadius(9)

                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(fileURL.lastPathComponent)
                                                    .font(.subheadline.weight(.semibold))
                                                    .foregroundColor(.white)
                                                    .lineLimit(1)
                                                Text(formattedFileSize(for: fileURL))
                                                    .font(.caption2)
                                                    .foregroundColor(.white.opacity(0.6))
                                            }
                                            Spacer()
                                            Text("Load")
                                                .font(.caption.weight(.bold))
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 5)
                                                .background(Color.accentColor)
                                                .foregroundColor(.black)
                                                .cornerRadius(8)
                                        }
                                        .padding(11)
                                        .background(Color.white.opacity(0.06))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 12)
                                                .stroke(Color.accentColor.opacity(0.32), lineWidth: 1)
                                        )
                                        .cornerRadius(12)
                                    }
                                }
                            }
                        }
                    }

                    // Mode 2: 3-Tap Auto-Magic Reel Card
                    Button {
                        showAutoMagicSheet = true
                    } label: {
                        HStack(spacing: 14) {
                            Image(systemName: "wand.and.stars")
                                .font(.title2)
                                .foregroundColor(.accentColor)
                                .frame(width: 48, height: 48)
                                .background(Color.accentColor.opacity(0.16))
                                .cornerRadius(12)

                            VStack(alignment: .leading, spacing: 3) {
                                Text("Auto-Magic Reel (3 Taps)")
                                    .font(.headline.weight(.bold))
                                    .foregroundColor(.white)
                                Text("Pick 1–8 Photos + Vibe → auto depth, relighting & beat cuts")
                                    .font(.caption)
                                    .foregroundColor(.white.opacity(0.7))
                                    .multilineTextAlignment(.leading)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .foregroundColor(.white.opacity(0.45))
                        }
                        .padding(16)
                        .background(Color.white.opacity(0.06))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16)
                                .stroke(Color.white.opacity(0.12), lineWidth: 1)
                        )
                        .cornerRadius(16)
                    }

                    // Instant 4-Scene Mythological Demo Showcase
                    Button {
                        vm.openShowcaseDemo()
                    } label: {
                        HStack {
                            Image(systemName: "play.circle.fill")
                                .foregroundColor(.accentColor)
                            Text("Preview 4-Scene Mythological Demo + Hindi Subtitles")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.white.opacity(0.9))
                            Spacer()
                        }
                        .padding(14)
                        .background(Color.white.opacity(0.04))
                        .cornerRadius(12)
                    }
                    .padding(.bottom, 24)
                }
                .padding(.horizontal, 18)
            }
        }
    }

    private func formattedFileSize(for url: URL) -> String {
        guard let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) else {
            return "Saved in Files"
        }
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: Int64(bytes))
    }
}

private struct DirectURLImportSheet: View {
    @Binding var urlText: String
    let onImport: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Text("Direct .gtmythos Download URL")
                    .font(.subheadline.weight(.bold))
                    .foregroundColor(.white)

                TextField("https://.../Mahakal_1Tap_Test.gtmythos", text: $urlText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled(true)
                    .keyboardType(.URL)
                    .padding(12)
                    .background(Color.white.opacity(0.08))
                    .cornerRadius(12)
                    .foregroundColor(.white)

                HStack(spacing: 12) {
                    Button {
                        if let clip = UIPasteboard.general.string {
                            urlText = clip.trimmingCharacters(in: .whitespacesAndNewlines)
                        }
                    } label: {
                        Label("Paste Clipboard", systemImage: "doc.on.clipboard")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(Color.white.opacity(0.10))
                            .foregroundColor(.white)
                            .cornerRadius(10)
                    }

                    if !urlText.isEmpty {
                        Button("Clear") {
                            urlText = ""
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.red)
                    }
                    Spacer()
                }

                Text("The app verifies HTTP 200 status and ZIP magic bytes before unpacking.")
                    .font(.caption)
                    .foregroundColor(.white.opacity(0.6))

                Button {
                    let target = urlText
                    dismiss()
                    onImport(target)
                } label: {
                    Label("Download & Open Bundle", systemImage: "arrow.down.circle.fill")
                        .font(.headline.weight(.bold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(urlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? Color.gray.opacity(0.35) : Color.accentColor)
                        .foregroundColor(.black)
                        .cornerRadius(14)
                }
                .disabled(urlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                Spacer()
            }
            .padding(18)
            .background(Color(red: 0.06, green: 0.06, blue: 0.08).ignoresSafeArea())
            .navigationTitle("Import from URL")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
