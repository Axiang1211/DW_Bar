import Foundation
import ImageIO
import UIKit

/// Each AI's official icon, downloaded from its own website (as on the desktop) and kept
/// in the App Group so the widget can draw it without network access.
actor LogoStore {
    static let shared = LogoStore()

    static let sources: [String: [String]] = [
        "claude": ["https://claude.ai/apple-touch-icon.png", "https://claude.ai/favicon.ico"],
        "codex": ["https://chatgpt.com/apple-touch-icon.png", "https://chatgpt.com/favicon.ico"],
        "gemini": ["https://gemini.google.com/favicon.ico", "https://www.google.com/s2/favicons?domain=gemini.google.com&sz=64"],
        "antigravity": ["https://antigravity.google/favicon.ico", "https://www.google.com/s2/favicons?domain=antigravity.google&sz=64"],
        "cursor": ["https://cursor.com/apple-touch-icon.png", "https://cursor.com/favicon.ico"],
        "windsurf": ["https://windsurf.com/apple-touch-icon.png", "https://windsurf.com/favicon.ico"],
        "deepseek": ["https://www.deepseek.com/favicon.ico", "https://www.google.com/s2/favicons?domain=deepseek.com&sz=64"],
    ]

    nonisolated static var folder: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: SyncStore.appGroup)?
            .appendingPathComponent("logos", isDirectory: true)
    }

    nonisolated static func file(_ agent: String) -> URL? {
        folder?.appendingPathComponent("\(agent).png")
    }

    /// The cached icon, if there is one (safe to call from a widget view).
    nonisolated static func image(_ agent: String) -> UIImage? {
        guard let url = file(agent) else { return nil }
        return UIImage(contentsOfFile: url.path)
    }

    /// Download icons that are missing or older than a week.
    func prefetch(_ agents: [String]) async {
        guard let folder = Self.folder else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for agent in agents {
            guard let url = Self.file(agent) else { continue }
            if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
               let date = attrs[.modificationDate] as? Date,
               Date().timeIntervalSince(date) < 7 * 24 * 3600 { continue }
            for source in Self.sources[agent] ?? [] {
                guard let src = URL(string: source),
                      let result = try? await URLSession.shared.data(from: src),
                      (result.1 as? HTTPURLResponse)?.statusCode == 200,
                      let png = Self.png(from: result.0, size: 96)
                else { continue }
                try? png.write(to: url, options: .atomic)
                break
            }
        }
    }

    /// Decode PNG / ICO / anything ImageIO reads, pick the largest frame, scale to `size`.
    nonisolated static func png(from data: Data, size: Int) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let count = CGImageSourceGetCount(source)
        guard count > 0 else { return nil }
        var best = 0
        var bestWidth = 0
        for i in 0..<count {
            let props = CGImageSourceCopyPropertiesAtIndex(source, i, nil) as? [CFString: Any]
            let w = props?[kCGImagePropertyPixelWidth] as? Int ?? 0
            if w > bestWidth { bestWidth = w; best = i }
        }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: size,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, best, opts as CFDictionary) else { return nil }
        return UIImage(cgImage: cg).pngData()
    }
}
