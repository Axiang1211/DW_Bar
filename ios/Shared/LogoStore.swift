import Foundation
import ImageIO
import UIKit

/// Each AI's official icon, downloaded from its own website (as on the desktop) and kept
/// in the App Group so the widget can draw it without network access.
actor LogoStore {
    static let shared = LogoStore()

    static let sources: [String: [String]] = [
        "claude": ["https://claude.ai/apple-touch-icon.png", "https://claude.ai/favicon.ico"],
        "codex": ["https://chatgpt.com/apple-touch-icon.png", "https://chatgpt.com/favicon.ico", "https://www.google.com/s2/favicons?domain=chatgpt.com&sz=128"],
        "gemini": ["https://gemini.google.com/favicon.ico", "https://www.google.com/s2/favicons?domain=gemini.google.com&sz=64"],
        "antigravity": ["https://antigravity.google/favicon.ico", "https://www.google.com/s2/favicons?domain=antigravity.google&sz=64"],
        "cursor": ["https://cursor.com/apple-touch-icon.png", "https://cursor.com/favicon.ico"],
        "windsurf": ["https://windsurf.com/apple-touch-icon.png", "https://windsurf.com/favicon.ico"],
        "deepseek": ["https://www.deepseek.com/favicon.ico", "https://www.google.com/s2/favicons?domain=deepseek.com&sz=64"],
    ]

    nonisolated static var folder: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: AppConfig.appGroup)?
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

    /// The cached icon no larger than `pixels` on a side. WidgetKit throws a whole widget away (it
    /// stays blank, or on its placeholder) when its images add up to more than 1.44 times the
    /// widget's own pixels. A corner of the watch face is 34 pt: the saved 96 px icon is too big there.
    nonisolated static func image(_ agent: String, pixels: CGFloat) -> UIImage? {
        guard let url = file(agent), let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: max(16, Int(pixels.rounded(.up))),
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary).map { UIImage(cgImage: $0) }
    }

    /// How long to wait before trying an icon again after every source failed.
    static let retryAfterFailure: TimeInterval = 24 * 3600

    /// Download icons that are missing (and, with `refreshOld`, ones older than a week).
    /// * The app calls this after a refresh: `refreshOld: true`, normal timeouts.
    /// * The widget calls it only after handing WidgetKit its timeline, for missing icons,
    ///   with a short timeout, so a slow icon site never holds up the widget.
    /// Icons whose sources all failed are skipped for a day instead of retried every refresh.
    /// Returns true when at least one icon was saved.
    @discardableResult
    func prefetch(_ agents: [String], refreshOld: Bool = true, timeout: TimeInterval = 15) async -> Bool {
        guard let folder = Self.folder else { return false }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let defaults = CloudStore.shared.defaults
        // The app and the widget remember failures separately: a 5-second miss in the widget
        // shouldn't stop the app from trying with its longer timeout.
        let failuresKey = refreshOld ? "logoFailures.app.v2" : "logoFailures.widget.v2"
        var failures = defaults.dictionary(forKey: failuresKey) as? [String: Double] ?? [:]
        let now = Date()
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout
        config.waitsForConnectivity = false
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        // An overall limit too, so many AIs × two sources can't add up.
        let deadline = now.addingTimeInterval(timeout * 3)
        var any = false

        for agent in Set(agents).sorted() {
            guard let url = Self.file(agent), let list = Self.sources[agent] else { continue }
            if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
               let date = attrs[.modificationDate] as? Date {
                if !refreshOld || now.timeIntervalSince(date) < 7 * 24 * 3600 { continue }
            }
            if let failed = failures[agent], now.timeIntervalSince1970 - failed < Self.retryAfterFailure { continue }
            if Date() > deadline { break }
            var saved = false
            var cut = false
            for source in list {
                if Date() > deadline { cut = true; break }
                guard let src = URL(string: source),
                      let result = try? await session.data(from: src),
                      (result.1 as? HTTPURLResponse)?.statusCode == 200,
                      let png = Self.png(from: result.0, size: 96)
                else { continue }
                if (try? png.write(to: url, options: .atomic)) != nil { saved = true }
                break
            }
            if saved {
                any = true
                failures[agent] = nil
            } else if !cut {
                failures[agent] = now.timeIntervalSince1970
            }
        }
        defaults.set(failures, forKey: failuresKey)
        return any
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
