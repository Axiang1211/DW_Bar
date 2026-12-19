import CryptoKit
import Foundation
import os
#if canImport(WidgetKit)
import WidgetKit
#endif

/// The pairing with a computer, shared by the app and the widget through the App Group.
struct Pairing: Codable, Equatable {
    /// Box name on the relay (base64url, 16 bytes). "demo" = built-in sample data.
    var id: String
    /// AES-256-GCM key (base64url, 32 bytes). Never leaves this phone.
    var key: String
    /// Computer name from the QR code.
    var name: String

    static let demo = Pairing(id: "demo", key: "", name: "MacBook")
    var isDemo: Bool { id == "demo" }

    /// `dwbar://pair?v=1&id=…&k=…&n=…`
    init?(url: URL) {
        guard url.scheme?.lowercased() == "dwbar", url.host?.lowercased() == "pair",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        else { return nil }
        func q(_ n: String) -> String? { items.first { $0.name == n }?.value }
        guard let id = q("id"), let key = q("k"),
              id.range(of: "^[A-Za-z0-9_-]{22}$", options: .regularExpression) != nil,
              let raw = Data(base64URL: key), raw.count == 32
        else { return nil }
        self.init(id: id, key: key, name: q("n") ?? "")
    }

    init(id: String, key: String, name: String) {
        self.id = id
        self.key = key
        self.name = name
    }
}

enum SyncError: LocalizedError {
    case notPaired, empty, http(Int), decrypt, unsupported

    var errorDescription: String? {
        switch self {
        case .notPaired: return String(localized: "還沒有配對電腦")
        case .empty: return String(localized: "電腦還沒有上傳資料，確認 DW Bar 已打開同步")
        case .http(let code): return String(format: String(localized: "同步伺服器回應 %lld"), code)
        case .decrypt: return String(localized: "無法解開資料，請在電腦上重新產生配對後再掃描一次")
        case .unsupported: return String(localized: "電腦上的 DW Bar 比這個 App 新，請到 App Store 更新 App")
        }
    }
}

final class SyncStore {
    static let shared = SyncStore()
    static let appGroup = "group.app.dwbar"
    static let relay = URL(string: "https://dwbar.app.dreamsworld.top/api/sync/")!

    let defaults: UserDefaults

    static let logger = Logger(subsystem: "app.dwbar.ios", category: "sync")

    init() {
        if let shared = UserDefaults(suiteName: Self.appGroup) {
            defaults = shared
        } else {
            // Without the App Group the app and the widget can't share the pairing. Keep
            // working on this side (standard defaults) but make the misconfiguration loud.
            Self.logger.fault("App Group \(Self.appGroup, privacy: .public) is unavailable; the widget won't see the pairing")
            assertionFailure("App Group \(Self.appGroup) is unavailable")
            defaults = .standard
        }
    }

    var pairing: Pairing? {
        get { defaults.data(forKey: "pairing").flatMap { try? JSONDecoder().decode(Pairing.self, from: $0) } }
        set {
            if let newValue, let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: "pairing")
            } else {
                defaults.removeObject(forKey: "pairing")
            }
            defaults.removeObject(forKey: "snapshot")
            defaults.removeObject(forKey: "fetched")
        }
    }

    /// Last good snapshot (plaintext, only on this phone).
    var cached: SyncSnapshot? {
        guard let p = pairing else { return nil }
        if p.isDemo { return .demo }
        return defaults.data(forKey: "snapshot").flatMap { try? JSONDecoder().decode(SyncSnapshot.self, from: $0) }
    }

    var lastFetch: Date? { defaults.object(forKey: "fetched") as? Date }

    /// Download, decrypt and cache the computer's latest snapshot.
    @discardableResult
    func fetch() async throws -> SyncSnapshot {
        guard let p = pairing else { throw SyncError.notPaired }
        if p.isDemo { return .demo }
        var req = URLRequest(url: Self.relay.appendingPathComponent(p.id))
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.timeoutInterval = 15
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if code == 404 { throw SyncError.empty }
        guard code == 200 else { throw SyncError.http(code) }
        let snap = try Self.open(data, key: p.key)
        if let plain = try? JSONEncoder().encode(snap) {
            defaults.set(plain, forKey: "snapshot")
        }
        defaults.set(Date(), forKey: "fetched")
        // Icons are downloaded by the caller (the app, or the widget after it has drawn),
        // never while a widget refresh waits.
        return snap
    }

    /// base64(nonce ‖ ciphertext ‖ tag) → snapshot.
    /// A wrong key is `.decrypt` (pair again); data that decrypts but that this app can't
    /// read, or a newer format version, is `.unsupported` (update the app).
    static func open(_ body: Data, key: String) throws -> SyncSnapshot {
        guard let text = String(data: body, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              let raw = Data(base64Encoded: text),
              let keyData = Data(base64URL: key)
        else { throw SyncError.decrypt }
        let plain: Data
        do {
            let box = try AES.GCM.SealedBox(combined: raw)
            plain = try AES.GCM.open(box, using: SymmetricKey(data: keyData))
        } catch {
            throw SyncError.decrypt
        }
        struct Version: Decodable { var v: Int? }
        if let version = (try? JSONDecoder().decode(Version.self, from: plain))?.v,
           version > SyncSnapshot.supportedVersion {
            throw SyncError.unsupported
        }
        do {
            return try JSONDecoder().decode(SyncSnapshot.self, from: plain)
        } catch {
            Self.logger.error("snapshot decode failed: \(String(describing: error), privacy: .public)")
            throw SyncError.unsupported
        }
    }

    static func reloadWidgets() {
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }
}

extension Data {
    /// base64url without padding (what the computer puts in the QR code).
    init?(base64URL s: String) {
        var b = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b.count % 4 != 0 { b += "=" }
        self.init(base64Encoded: b)
    }
}
