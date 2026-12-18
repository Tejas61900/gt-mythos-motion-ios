import Foundation
import AVFoundation

@MainActor
final class AudioGuidePlayer: ObservableObject {
    @Published var loadedFilename: String?
    @Published var audioDuration: Double = 0.0

    private var player: AVAudioPlayer?
    private(set) var currentURL: URL?

    func load(url: URL?) {
        stop()
        player = nil
        currentURL = nil
        loadedFilename = nil
        audioDuration = 0.0

        guard let url = url, FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try AVAudioSession.sharedInstance().setActive(true)
            let p = try AVAudioPlayer(contentsOf: url)
            p.prepareToPlay()
            self.player = p
            self.currentURL = url
            self.loadedFilename = url.lastPathComponent
            self.audioDuration = p.duration
        } catch {
            self.player = nil
            self.currentURL = nil
        }
    }

    func play(from time: Double) {
        guard let player = player else { return }
        if time < player.duration {
            player.currentTime = max(0, time)
            player.play()
        } else {
            player.pause()
        }
    }

    func seek(to time: Double) {
        guard let player = player else { return }
        if time < player.duration {
            player.currentTime = max(0, time)
        } else {
            player.pause()
        }
    }

    func pause() {
        player?.pause()
    }

    func stop() {
        player?.stop()
        player?.currentTime = 0
    }
}
