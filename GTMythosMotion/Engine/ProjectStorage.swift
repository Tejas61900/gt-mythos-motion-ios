import Foundation
import UIKit

final class ProjectStorage {
    static let shared = ProjectStorage()

    private let fm = FileManager.default
    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()
    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    private init() {
        ensureDirectories()
    }

    var documentsDir: URL {
        fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    var mediaDir: URL {
        documentsDir.appendingPathComponent("Media", isDirectory: true)
    }

    var presetsDir: URL {
        documentsDir.appendingPathComponent("Presets", isDirectory: true)
    }

    private func ensureDirectories() {
        try? fm.createDirectory(at: mediaDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: presetsDir, withIntermediateDirectories: true)
    }

    // MARK: - Media Files

    func saveImage(_ image: UIImage, preferredPrefix: String) -> String? {
        ensureDirectories()
        let filename = "\(preferredPrefix)_\(UUID().uuidString.prefix(8)).png"
        let url = mediaDir.appendingPathComponent(filename)
        guard let data = image.pngData() else { return nil }
        do {
            try data.write(to: url, options: .atomic)
            return filename
        } catch {
            return nil
        }
    }

    func copyImportedFile(from sourceURL: URL, preferredPrefix: String) -> String? {
        ensureDirectories()
        let ext = sourceURL.pathExtension.isEmpty ? "dat" : sourceURL.pathExtension.lowercased()
        let filename = "\(preferredPrefix)_\(UUID().uuidString.prefix(8)).\(ext)"
        let destURL = mediaDir.appendingPathComponent(filename)

        let accessing = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if accessing { sourceURL.stopAccessingSecurityScopedResource() }
        }
        do {
            if fm.fileExists(atPath: destURL.path) {
                try fm.removeItem(at: destURL)
            }
            try fm.copyItem(at: sourceURL, to: destURL)
            return filename
        } catch {
            return nil
        }
    }

    func mediaURL(for filename: String?) -> URL? {
        guard let filename = filename, !filename.isEmpty else { return nil }
        let url = mediaDir.appendingPathComponent(filename)
        return fm.fileExists(atPath: url.path) ? url : nil
    }

    func loadImage(named filename: String?) -> UIImage? {
        guard let url = mediaURL(for: filename) else { return nil }
        return UIImage(contentsOfFile: url.path)
    }

    // MARK: - JSON Project Presets

    func savePreset(_ project: MotionProject) throws {
        ensureDirectories()
        var copy = project
        copy.updatedAt = Date()
        let url = presetsDir.appendingPathComponent("\(copy.id.uuidString).json")
        let data = try encoder.encode(copy)
        try data.write(to: url, options: .atomic)
    }

    func listPresets() -> [MotionProject] {
        ensureDirectories()
        guard let files = try? fm.contentsOfDirectory(at: presetsDir, includingPropertiesForKeys: nil) else {
            return []
        }
        var results: [MotionProject] = []
        for file in files where file.pathExtension == "json" {
            if let data = try? Data(contentsOf: file),
               let proj = try? decoder.decode(MotionProject.self, from: data) {
                results.append(proj)
            }
        }
        return results.sorted(by: { $0.updatedAt > $1.updatedAt })
    }

    func deletePreset(id: UUID) {
        let url = presetsDir.appendingPathComponent("\(id.uuidString).json")
        try? fm.removeItem(at: url)
    }
}
