import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject var vm: DirectorStudioViewModel
    @State private var showBundleImporter = false
    @State private var showAutoMagicSheet = false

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
        .sheet(isPresented: $showAutoMagicSheet) {
            AutoMagicSheetView(vm: vm)
        }
        .fileImporter(
            isPresented: $showBundleImporter,
            allowedContentTypes: [.item, .data, .zip],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                if let url = urls.first {
                    vm.openDirectorBundle(url: url)
                }
            case .failure(let err):
                vm.showToast("Files error: \(err.localizedDescription)")
            }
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

            VStack(alignment: .leading, spacing: 20) {
                // Header
                VStack(alignment: .leading, spacing: 4) {
                    Text("GT MYTHOS MOTION")
                        .font(.caption.weight(.heavy))
                        .tracking(1.6)
                        .foregroundColor(.accentColor)
                    Text("1-Tap 2.5D Studio")
                        .font(.largeTitle.weight(.bold))
                        .foregroundColor(.white)
                    Text("Zero manual keyframing. Depth parallax, dynamic relighting, beat-synced VFX & Hindi subtitles rendered on A15 Metal.")
                        .font(.footnote)
                        .foregroundColor(.white.opacity(0.68))
                }
                .padding(.top, 16)

                if let toast = vm.statusToast {
                    Text(toast)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color.accentColor.opacity(0.2))
                        .foregroundColor(.accentColor)
                        .cornerRadius(10)
                }

                // Mode 1: Hero 1-Tap Director Bundle Card
                Button {
                    showBundleImporter = true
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

                Spacer()
            }
            .padding(.horizontal, 18)
        }
    }
}
