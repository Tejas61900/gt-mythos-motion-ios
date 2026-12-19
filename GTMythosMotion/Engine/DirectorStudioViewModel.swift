import Foundation
import SwiftUI
import UIKit
import AVFoundation
import Photos

struct StudioErrorAlert: Identifiable, Equatable {
    let id = UUID()
    let stage: String
    let message: String

    var copyableSummary: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "2.1.0"
        return "[GT Mythos Motion v\(version) | \(stage)] \(message)"
    }
}

@MainActor
final class DirectorStudioViewModel: ObservableObject {
    @Published var activeProject: LoadedDirectorProject?
    @Published var currentTime: Double = 0.0
    @Published var isPlaying: Bool = true
    @Published var loopingSceneIndex: Int? = nil

    @Published var isLoadingProject: Bool = false
    @Published var loadingMessage: String = ""
    @Published var statusToast: String?
    @Published var activeErrorAlert: StudioErrorAlert?

    // Saved Bundles auto-scanner ("On My iPhone > GT Mythos Motion")
    @Published var savedFileBundles: [URL] = []

    // 1-Tap Render & Save state
    @Published var isRendering: Bool = false
    @Published var renderProgress: Double = 0.0
    @Published var renderedVideoURL: URL?
    @Published var exportFPS: Int = 30
    @Published var useHEVC: Bool = false
    @Published var savedToPhotosBanner: String?

    let renderer: MythosRendererV2?

    private var previewAudioPlayer: AVAudioPlayer?
    private var playbackTimer: Timer?
    private var lastTick: Date = Date()
    private var renderTask: Task<Void, Never>?

    init() {
        self.renderer = MythosRendererV2()
        refreshSavedBundles()
        startPlaybackClock()
    }

    deinit {
        playbackTimer?.invalidate()
        renderTask?.cancel()
    }

    func refreshSavedBundles() {
        savedFileBundles = DirectorBundleManager.scanSavedBundlesInDocuments()
    }

    private func startPlaybackClock() {
        playbackTimer?.invalidate()
        lastTick = Date()
        playbackTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.tick()
            }
        }
    }

    private func tick() {
        let now = Date()
        let dt = min(now.timeIntervalSince(lastTick), 0.1)
        lastTick = now

        guard let project = activeProject, isPlaying, !isRendering else { return }

        if let loopIdx = loopingSceneIndex, loopIdx < project.sceneTimings.count {
            let tInfo = project.sceneTimings[loopIdx]
            var next = currentTime + dt
            if next < tInfo.startTime || next >= tInfo.endTime {
                next = tInfo.startTime
            }
            currentTime = next
        } else {
            var next = currentTime + dt
            if next >= project.totalDuration {
                next = 0.0
                previewAudioPlayer?.currentTime = 0
                previewAudioPlayer?.play()
            }
            currentTime = next
        }
    }

    func togglePlayPause() {
        isPlaying.toggle()
        lastTick = Date()
        if isPlaying {
            previewAudioPlayer?.currentTime = currentTime
            previewAudioPlayer?.play()
        } else {
            previewAudioPlayer?.pause()
        }
    }

    func seek(to time: Double) {
        guard let project = activeProject else { return }
        currentTime = min(max(time, 0.0), project.totalDuration)
        previewAudioPlayer?.currentTime = currentTime
    }

    // MARK: - Mode 1: Open .gtmythos Director Bundle (Synchronous Stage -> Async Load)

    func openDirectorBundle(url: URL) {
        isLoadingProject = true
        loadingMessage = "Staging & unpacking .gtmythos Director Bundle..."
        renderedVideoURL = nil
        savedToPhotosBanner = nil
        activeErrorAlert = nil

        // Synchronously stage via NSFileCoordinator BEFORE entering an async Task
        // so security-scoped access and iCloud/Files provider handles never expire.
        let stagedArchive: URL
        do {
            stagedArchive = try DirectorBundleManager.stageExternalFile(from: url)
        } catch {
            isLoadingProject = false
            presentError(error, defaultStage: "File Staging")
            return
        }

        Task {
            do {
                let loaded = try await DirectorBundleManager.loadStagedBundle(at: stagedArchive)
                activateProject(loaded)
                showToast("Loaded \"\(loaded.script.title)\" (\(loaded.script.scenes.count) scenes)")
            } catch {
                presentError(error, defaultStage: "Bundle Import")
            }
            isLoadingProject = false
        }
    }

    func openDirectorBundle(fromRemoteURLString rawURL: String) {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else {
            presentError(BundleLoadError.invalidRemoteURL, defaultStage: "URL Download")
            return
        }

        isLoadingProject = true
        loadingMessage = "Downloading .gtmythos bundle from URL..."
        renderedVideoURL = nil
        savedToPhotosBanner = nil
        activeErrorAlert = nil

        Task {
            do {
                let loaded = try await DirectorBundleManager.loadBundle(fromRemoteURL: url)
                activateProject(loaded)
                showToast("Downloaded \"\(loaded.script.title)\" (\(loaded.script.scenes.count) scenes)")
            } catch {
                presentError(error, defaultStage: "URL Download")
            }
            isLoadingProject = false
        }
    }

    // MARK: - Mode 2: Auto-Magic Reel (3 Taps)

    func createAutoMagicReel(images: [UIImage], vibe: VibePreset, audioURL: URL?) {
        guard !images.isEmpty else { return }
        isLoadingProject = true
        loadingMessage = "Auto-generating depth, anchors & beat choreography..."
        renderedVideoURL = nil
        savedToPhotosBanner = nil

        Task {
            let loaded = await DirectorBundleManager.buildAutoMagicReel(images: images, vibe: vibe, audioURL: audioURL)
            activateProject(loaded)
            isLoadingProject = false
            showToast("Auto-Magic Reel ready (\(images.count) scenes)")
        }
    }

    func openShowcaseDemo() {
        isLoadingProject = true
        loadingMessage = "Preparing 4-scene mythological showcase..."
        renderedVideoURL = nil
        savedToPhotosBanner = nil

        Task {
            let demo = DirectorBundleManager.buildMythologyShowcaseDemo()
            activateProject(demo)
            isLoadingProject = false
        }
    }

    func closeProject() {
        cancelRender()
        previewAudioPlayer?.stop()
        previewAudioPlayer = nil
        activeProject = nil
        loopingSceneIndex = nil
        renderedVideoURL = nil
        savedToPhotosBanner = nil
        renderer?.clearCache()
        refreshSavedBundles()
    }

    private func activateProject(_ project: LoadedDirectorProject) {
        renderer?.clearCache()
        activeProject = project
        currentTime = 0.0
        loopingSceneIndex = nil
        isPlaying = true
        lastTick = Date()
        configurePreviewAudio(for: project)
    }

    private func configurePreviewAudio(for project: LoadedDirectorProject) {
        previewAudioPlayer?.stop()
        previewAudioPlayer = nil
        guard let url = project.resolveURL(project.script.audio?.voFile ?? project.script.audio?.bgmFile) else { return }
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            try AVAudioSession.sharedInstance().setActive(true)
            let p = try AVAudioPlayer(contentsOf: url)
            p.prepareToPlay()
            p.play()
            previewAudioPlayer = p
        } catch {
            previewAudioPlayer = nil
        }
    }

    // MARK: - Mode 3: Fine-Tune Drawer (3 High-Leverage Controls Only)

    func setSceneIntensity(_ intensity: IntensityLevel, at index: Int) {
        guard var proj = activeProject, index < proj.script.scenes.count else { return }
        proj.script.scenes[index].intensity = intensity
        activeProject = proj
    }

    func reRollSceneMotion(at index: Int) {
        guard var proj = activeProject, index < proj.script.scenes.count else { return }
        let nextMove = proj.script.scenes[index].choreography.next()
        proj.script.scenes[index].choreography = nextMove
        activeProject = proj
        showToast("Motion: \(nextMove.displayName)")
    }

    func swapSceneImage(_ image: UIImage, at index: Int) {
        guard var proj = activeProject, index < proj.script.scenes.count else { return }
        let scene = proj.script.scenes[index]
        let imgURL = proj.workingDirectory.appendingPathComponent(scene.imageFile)
        if let jpg = image.jpegData(compressionQuality: 0.92) {
            try? jpg.write(to: imgURL, options: .atomic)
        }
        let analysis = SmartSceneAnalyzer.analyze(image: image)
        let depthRel = "auto_depth_\(scene.id)_\(Int(Date().timeIntervalSince1970)).png"
        if let png = analysis.depthImage.pngData() {
            try? png.write(to: proj.workingDirectory.appendingPathComponent(depthRel), options: .atomic)
        }
        proj.script.scenes[index].depthFile = depthRel
        proj.script.scenes[index].anchors = analysis.anchors
        renderer?.invalidateScene(id: scene.id)
        activeProject = proj
        showToast("Swapped Scene \(index + 1) & rebuilt depth")
    }

    // MARK: - 1-Tap Render & Save to Photos

    func renderAndSaveToPhotos() {
        guard let project = activeProject, let renderer = renderer, !isRendering else { return }
        isPlaying = false
        previewAudioPlayer?.pause()
        isRendering = true
        renderProgress = 0.0
        renderedVideoURL = nil
        savedToPhotosBanner = nil
        activeErrorAlert = nil
        UIApplication.shared.isIdleTimerDisabled = true

        let fps = exportFPS
        let hevc = useHEVC
        let exporter = MultiSceneExporter(renderer: renderer)

        renderTask = Task.detached(priority: .userInitiated) { [weak self] in
            do {
                let url = try await exporter.exportShort(
                    project: project,
                    fps: fps,
                    useHEVC: hevc,
                    progressHandler: { prog in
                        Task { @MainActor [weak self] in
                            self?.renderProgress = prog
                        }
                    }
                )
                await MainActor.run { [weak self] in
                    UIApplication.shared.isIdleTimerDisabled = false
                    self?.renderedVideoURL = url
                    self?.isRendering = false
                    self?.renderProgress = 1.0
                    self?.saveVideoToPhotosLibrary(url: url)
                }
            } catch {
                await MainActor.run { [weak self] in
                    UIApplication.shared.isIdleTimerDisabled = false
                    self?.isRendering = false
                    if !(error is CancellationError) {
                        if let expErr = error as? MultiSceneExportError, case .cancelled = expErr {
                            return
                        }
                        self?.presentError(error, defaultStage: "Video Export")
                    }
                }
            }
        }
    }

    func cancelRender() {
        renderTask?.cancel()
        renderTask = nil
        isRendering = false
        renderProgress = 0.0
        UIApplication.shared.isIdleTimerDisabled = false
    }

    private func saveVideoToPhotosLibrary(url: URL) {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { [weak self] status in
            guard status == .authorized || status == .limited else {
                Task { @MainActor [weak self] in
                    self?.savedToPhotosBanner = "Rendered! Enable Photos access to auto-save, or tap Share."
                }
                return
            }
            PHPhotoLibrary.shared().performChanges({
                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
            }) { success, error in
                Task { @MainActor [weak self] in
                    if success {
                        self?.savedToPhotosBanner = "Saved 9:16 Short to Photos!"
                    } else {
                        self?.savedToPhotosBanner = error?.localizedDescription ?? "Rendered! Tap Share to save."
                    }
                }
            }
        }
    }

    func presentError(_ error: Error, defaultStage: String) {
        let stage: String
        if let bundleErr = error as? BundleLoadError {
            stage = bundleErr.stageName
        } else {
            stage = defaultStage
        }
        activeErrorAlert = StudioErrorAlert(stage: stage, message: error.localizedDescription)
    }

    func showToast(_ message: String) {
        statusToast = message
        Task {
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            if statusToast == message {
                statusToast = nil
            }
        }
    }
}
