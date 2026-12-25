import Foundation
import os
#if canImport(WidgetKit)
import WidgetKit
#endif

/// What the app and the widget share through the App Group: this device's id, the demo
/// switch, and the last state read from the server (the widget's fallback when it can't
/// reach the server). Tokens are not here: they are in the Keychain (`Auth`).
final class CloudStore: @unchecked Sendable {
    static let shared = CloudStore()

    let defaults: UserDefaults
    private static let logger = Logger(subsystem: "app.dwbar.ios", category: "store")

    init() {
        if let shared = UserDefaults(suiteName: AppConfig.appGroup) {
            defaults = shared
        } else {
            // Without the App Group the app and the widget can't share anything. Keep working
            // on this side (standard defaults) but make the misconfiguration loud.
            Self.logger.fault("App Group \(AppConfig.appGroup, privacy: .public) is unavailable")
            defaults = .standard
        }
        // 2.0.0 kept a QR pairing and its decrypted snapshot here; 2.0.1 no longer uses them.
        for old in ["pairing", "snapshot", "fetched"] where defaults.object(forKey: old) != nil {
            defaults.removeObject(forKey: old)
        }
    }

    static var container: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: AppConfig.appGroup)
    }

    /// This device's id on the account (created once, kept until the app is deleted).
    var deviceId: String {
        if let id = defaults.string(forKey: "deviceId"), !id.isEmpty { return id }
        let id = UUID().uuidString.lowercased()
        defaults.set(id, forKey: "deviceId")
        return id
    }

    /// Use the id the signed-in session belongs to (see Auth.syncDeviceId).
    func adoptDeviceId(_ id: String) {
        defaults.set(id, forKey: "deviceId")
    }

    /// The app shows sample data instead of an account.
    var isDemo: Bool {
        get { defaults.bool(forKey: "demo") }
        set { defaults.set(newValue, forKey: "demo") }
    }

    private var stateURL: URL? { Self.container?.appendingPathComponent("state.json") }

    /// The last state read from the server.
    var cachedState: CloudState? {
        guard let url = stateURL, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(CloudState.self, from: data)
    }

    var lastFetch: Date? { defaults.object(forKey: "stateFetched") as? Date }

    func save(state: CloudState, at date: Date = Date()) {
        guard let url = stateURL, let data = try? JSONEncoder().encode(state) else { return }
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        defaults.set(date, forKey: "stateFetched")
    }

    /// Signed out or account deleted: nothing of the account stays on this device.
    func clearAccountData() {
        if let url = stateURL { try? FileManager.default.removeItem(at: url) }
        defaults.removeObject(forKey: "stateFetched")
        PhoneAI.clearReading()
    }

    static func reloadWidgets() {
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }
}

/// A small log the user can attach to a problem report. Each process writes its own file in
/// the App Group (the app and the widget never write the same file). Never write tokens,
/// email addresses or AI account details here.
enum AppLog {
    private static let queue = DispatchQueue(label: "app.dwbar.log")
    private static let limit = 128 * 1024

    private static var fileName: String {
        Bundle.main.bundleURL.pathExtension == "appex" ? "widget.log" : "app.log"
    }

    private static func url(_ name: String) -> URL? {
        CloudStore.container?.appendingPathComponent("logs", isDirectory: true).appendingPathComponent(name)
    }

    static func write(_ message: String) {
        let line = "\(Date().formatted(.iso8601)) \(message)\n"
        let name = fileName
        queue.async {
            guard let url = url(name), let data = line.data(using: .utf8) else { return }
            let fm = FileManager.default
            try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let handle = try? FileHandle(forWritingTo: url) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
                if let size = try? handle.offset(), size > UInt64(limit) {
                    try? handle.close()
                    if let all = try? Data(contentsOf: url) {
                        try? Data(all.suffix(limit / 2)).write(to: url, options: .atomic)
                    }
                }
            } else {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    /// The end of both logs, for a problem report (at most `maxBytes`).
    static func tail(maxBytes: Int = 48 * 1024) -> String {
        queue.sync {
            var parts: [String] = []
            for name in ["app.log", "widget.log"] {
                guard let url = url(name), let data = try? Data(contentsOf: url), !data.isEmpty else { continue }
                let text = String(decoding: data.suffix(maxBytes / 2), as: UTF8.self)
                parts.append("== \(name) ==\n\(text)")
            }
            return parts.joined(separator: "\n")
        }
    }
}

/// Facts about this device for the log and problem reports (no names, nothing personal).
enum DeviceFacts {
    /// "iPhone16,2"
    static var model: String {
        if let sim = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] { return sim }
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { raw in
            String(decoding: raw.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
    }

    /// "18.2.1"
    static var osVersion: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    }

    /// "iOS 18.2.1 (iPhone16,2)"
    static var osLine: String { "iOS \(osVersion) (\(model))" }
}
