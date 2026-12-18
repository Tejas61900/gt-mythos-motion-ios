import Foundation
import SwiftUI
import UIKit
import Photos
import Combine

@MainActor
final class MotionStudioViewModel: ObservableObject {
    @Published var project: MotionProject = MotionProject()
    @Published var currentTime: Double = 0.0
    @Published var isPlaying: Bool = true
    @Published var selectedLayerSlot: LayerSlot = .subject
    @Published var layerThumbnails: [LayerSlot: UIImage] = [:]
    @Published var savedPresets: [MotionProject] = []
    @Published var statusBanner: String?

    // Export state
    @Published var isExporting: Bool = false
    @Published var exportProgress: Double = 0.0
    @Published var exportedVideoURL: URL?
    @Published var exportErrorMessage: String?
    @Published var photoSaveMessage: String?

    let renderer: MetalSceneRenderer?
    let audioPlayer = AudioGuidePlayer()

    private var displayTimer: Timer?
    private var lastTickDate: Date = Date()
    private var exportTask: Task<Void, Never>?

    init() {
        self.renderer = MetalSceneRenderer()
        self.savedPresets = ProjectStorage.shared.listPresets()
        loadDemoScene()
        startPlaybackLoop()
    }

    deinit {
        displayTimer?.invalidate()
        exportTask?.cancel()
    }

    // MARK: - Playback Loop

    private func startPlaybackLoop() {
        displayTimer?.invalidate()
        lastTickDate = Date()
        displayTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.tickPlayback()
            }
        }
    }

    private func tickPlayback() {
        let now = Date()
        let dt = min(now.timeIntervalSince(lastTickDate), 0.1)
        lastTickDate = now
        guard isPlaying, !isExporting else { return }

        var next = currentTime + dt
        if next >= project.duration {
            next = 0.0
            audioPlayer.play(from: 0.0)
        }
        currentTime = next
    }

    func togglePlayPause() {
        isPlaying.toggle()
        lastTickDate = Date()
        if isPlaying {
            audioPlayer.play(from: currentTime)
        } else {
            audioPlayer.pause()
        }
    }

    func seek(to time: Double) {
        currentTime = min(max(time, 0.0), project.duration)
        if isPlaying {
            audioPlayer.play(from: currentTime)
        } else {
            audioPlayer.seek(to: currentTime)
        }
    }

    // MARK: - Templates & Demo Scene

    func applyTemplate(_ template: StarterTemplate) {
        template.apply(to: &project)
        currentTime = 0.0
        if isPlaying {
            audioPlayer.play(from: 0.0)
        }
        showTransientBanner("Applied \"\(template.rawValue)\" template")
    }

    func loadDemoScene() {
        let demoImages = DemoSceneGenerator.generateDemoLayers()
        for (slot, image) in demoImages {
            layerThumbnails[slot] = image
            renderer?.setImage(image, for: slot)
            var cfg = project.layer(for: slot)
            cfg.imageFilename = nil
            cfg.isVisible = true
            project.updateLayer(cfg)
        }
        StarterTemplate.divineReveal.apply(to: &project)
        currentTime = 0.0
    }

    // MARK: - Layer Image Import

    func importLayerImage(_ image: UIImage, for slot: LayerSlot) {
        let savedFilename = ProjectStorage.shared.saveImage(image, preferredPrefix: slot.rawValue)
        var cfg = project.layer(for: slot)
        cfg.imageFilename = savedFilename
        cfg.isVisible = true
        project.updateLayer(cfg)

        layerThumbnails[slot] = image
        renderer?.setImage(image, for: slot)
        showTransientBanner("Loaded \(slot.displayName)")
    }

    func importLayerFile(from url: URL, for slot: LayerSlot) {
        guard let filename = ProjectStorage.shared.copyImportedFile(from: url, preferredPrefix: slot.rawValue),
              let image = ProjectStorage.shared.loadImage(named: filename) else {
            showTransientBanner("Could not read image file")
            return
        }
        var cfg = project.layer(for: slot)
        cfg.imageFilename = filename
        cfg.isVisible = true
        project.updateLayer(cfg)

        layerThumbnails[slot] = image
        renderer?.setImage(image, for: slot)
        showTransientBanner("Imported \(slot.displayName)")
    }

    func clearLayerImage(for slot: LayerSlot) {
        var cfg = project.layer(for: slot)
        cfg.imageFilename = nil
        project.updateLayer(cfg)
        layerThumbnails.removeValue(forKey: slot)
        renderer?.setImage(nil, for: slot)
    }

    func resetLayerTransform(for slot: LayerSlot) {
        let existingFilename = project.layer(for: slot).imageFilename
        var fresh = SceneLayerConfig.defaultLayer(for: slot)
        fresh.imageFilename = existingFilename
        project.updateLayer(fresh)
    }

    // MARK: - Reference Audio Import

    func importAudioFile(from url: URL) {
        guard let filename = ProjectStorage.shared.copyImportedFile(from: url, preferredPrefix: "audio"),
              let storedURL = ProjectStorage.shared.mediaURL(for: filename) else {
            showTransientBanner("Could not import audio file")
            return
        }
        project.audioFilename = filename
        audioPlayer.load(url: storedURL)
        if audioPlayer.audioDuration >= 2.0 {
            project.duration = min(max(audioPlayer.audioDuration, 2.0), 30.0)
        }
        currentTime = 0.0
        if isPlaying {
            audioPlayer.play(from: 0.0)
        }
        showTransientBanner("Loaded audio guide (\(String(format: "%.1fs", audioPlayer.audioDuration)))")
    }

    func matchDurationToAudio() {
        guard audioPlayer.audioDuration >= 2.0 else { return }
        project.duration = min(max(audioPlayer.audioDuration, 2.0), 30.0)
        currentTime = min(currentTime, project.duration)
        showTransientBanner("Duration matched to \(String(format: "%.1fs", project.duration))")
    }

    func clearAudio() {
        project.audioFilename = nil
        audioPlayer.load(url: nil)
    }

    // MARK: - Local JSON Presets

    func saveCurrentProjectAsPreset(name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            project.name = trimmed
        }
        do {
            try ProjectStorage.shared.savePreset(project)
            savedPresets = ProjectStorage.shared.listPresets()
            showTransientBanner("Saved preset \"\(project.name)\"")
        } catch {
            showTransientBanner("Failed to save preset")
        }
    }

    func loadPreset(_ preset: MotionProject) {
        project = preset
        currentTime = 0.0
        renderer?.clearAllTextures()
        layerThumbnails.removeAll()

        for slot in LayerSlot.allCases {
            let cfg = project.layer(for: slot)
            if let img = ProjectStorage.shared.loadImage(named: cfg.imageFilename) {
                layerThumbnails[slot] = img
                renderer?.setImage(img, for: slot)
            }
        }

        if let audioURL = ProjectStorage.shared.mediaURL(for: project.audioFilename) {
            audioPlayer.load(url: audioURL)
        } else {
            audioPlayer.load(url: nil)
        }

        if isPlaying {
            audioPlayer.play(from: 0.0)
        }
        showTransientBanner("Loaded \"\(preset.name)\"")
    }

    func deletePreset(_ preset: MotionProject) {
        ProjectStorage.shared.deletePreset(id: preset.id)
        savedPresets = ProjectStorage.shared.listPresets()
    }

    // MARK: - Deterministic Offline Export

    func startExport() {
        guard let renderer = renderer else {
            exportErrorMessage = "Metal GPU is not available on this device."
            return
        }
        guard !isExporting else { return }

        isPlaying = false
        audioPlayer.pause()
        isExporting = true
        exportProgress = 0.0
        exportedVideoURL = nil
        exportErrorMessage = nil
        photoSaveMessage = nil

        let snapshot = project
        let audioURL = ProjectStorage.shared.mediaURL(for: snapshot.audioFilename)
        let exporter = OfflineVideoExporter(renderer: renderer)

        exportTask = Task.detached(priority: .userInitiated) { [weak self] in
            do {
                let url = try await exporter.exportMP4(
                    project: snapshot,
                    audioURL: audioURL,
                    progressHandler: { progress in
                        Task { @MainActor [weak self] in
                            self?.exportProgress = progress
                        }
                    }
                )
                await MainActor.run { [weak self] in
                    self?.exportedVideoURL = url
                    self?.isExporting = false
                    self?.exportProgress = 1.0
                }
            } catch {
                await MainActor.run { [weak self] in
                    if !(error is CancellationError) {
                        self?.exportErrorMessage = error.localizedDescription
                    }
                    self?.isExporting = false
                }
            }
        }
    }

    func cancelExport() {
        exportTask?.cancel()
        exportTask = nil
        isExporting = false
        exportProgress = 0.0
    }

    func saveExportedVideoToPhotos() {
        guard let url = exportedVideoURL else { return }
        photoSaveMessage = "Saving to Photos..."
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { [weak self] status in
            guard status == .authorized || status == .limited else {
                Task { @MainActor [weak self] in
                    self?.photoSaveMessage = "Photos permission denied. Enable in Settings."
                }
                return
            }
            PHPhotoLibrary.shared().performChanges({
                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
            }) { success, error in
                Task { @MainActor [weak self] in
                    if success {
                        self?.photoSaveMessage = "Saved 9:16 MP4 to Photos!"
                    } else {
                        self?.photoSaveMessage = error?.localizedDescription ?? "Failed saving to Photos."
                    }
                }
            }
        }
    }

    private func showTransientBanner(_ message: String) {
        statusBanner = message
        Task {
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            if statusBanner == message {
                statusBanner = nil
            }
        }
    }
}
