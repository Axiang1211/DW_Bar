import Foundation
import Security

/// The signed-in account on this device: the server's tokens plus how the user signed in.
/// Kept in the Keychain, in the App Group's access group, so the widget can use it too.
struct Session: Codable, Equatable, Sendable {
    var access: String
    var accessExpires: Int
    var refresh: String
    var account: AccountSummary
    /// "apple" or "google"
    var method: String

    init(_ r: TokenResponse, method: String) {
        access = r.access
        accessExpires = r.access_expires
        refresh = r.refresh
        account = r.account
        self.method = method
    }

    var accessIsFresh: Bool {
        TimeInterval(accessExpires) > Date().timeIntervalSince1970 + 60
    }

    /// The device id this session was signed in with (the access token's `d`). The server only
    /// takes this device's uploads under that id.
    var tokenDeviceId: String? {
        let parts = access.split(separator: ".")
        guard parts.count == 3 else { return nil }
        var b64 = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b64.count % 4 != 0 { b64 += "=" }
        guard let data = Data(base64Encoded: b64),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let d = obj["d"] as? String, !d.isEmpty, d.count <= 64 else { return nil }
        return d
    }
}

struct AccountSummary: Codable, Equatable, Sendable {
    var id: String
    var email: String
    var providers: [String]
}

/// `POST /api/auth/exchange`, `/api/auth/apple` and `/api/auth/refresh`.
struct TokenResponse: Decodable, Sendable {
    var access: String
    var access_expires: Int
    var refresh: String
    var account: AccountSummary
}

/// The Keychain items the app and the widget share: the session, and (2.0.11) the AI sign-ins
/// made on this device (`PhoneAI`).
enum Keychain {
    enum Item: String {
        case session
        case phoneAI = "ai"
    }

    private static func query(_ item: Item, group: Bool) -> [String: Any] {
        var q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "app.dwbar.\(item.rawValue)",
            kSecAttrAccount as String: item.rawValue,
        ]
        if group { q[kSecAttrAccessGroup as String] = AppConfig.appGroup }
        return q
    }

    static func load(_ item: Item = .session) -> Data? {
        for group in [true, false] {
            var q = query(item, group: group)
            q[kSecReturnData as String] = true
            q[kSecMatchLimit as String] = kSecMatchLimitOne
            var out: CFTypeRef?
            let status = SecItemCopyMatching(q as CFDictionary, &out)
            if status == errSecSuccess { return out as? Data }
            // Only fall back when the App Group can't be used as an access group.
            if status != errSecMissingEntitlement { return nil }
        }
        return nil
    }

    @discardableResult
    static func save(_ data: Data, as item: Item = .session) -> Bool {
        for group in [true, false] {
            let q = query(item, group: group)
            // Readable after the first unlock, so the widget can refresh on a locked phone.
            // Never synced to iCloud and never restored to another device.
            let attrs: [String: Any] = [
                kSecValueData as String: data,
                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            ]
            var status = SecItemUpdate(q as CFDictionary, attrs as CFDictionary)
            if status == errSecItemNotFound {
                var add = q
                for (k, v) in attrs { add[k] = v }
                status = SecItemAdd(add as CFDictionary, nil)
            }
            if status == errSecSuccess { return true }
            if status != errSecMissingEntitlement {
                AppLog.write("[auth] keychain save failed \(status)")
                return false
            }
        }
        return false
    }

    static func delete(_ item: Item = .session) {
        for group in [true, false] {
            SecItemDelete(query(item, group: group) as CFDictionary)
        }
    }
}

/// A lock that works across the app and the widget, so only one of them refreshes the tokens
/// at a time (a refresh token works once; using a rotated one signs the device out).
/// It is a lock file created with O_EXCL, not a held file lock: iOS ends apps that are
/// suspended while holding a file lock in a shared container.
enum RefreshLease {
    private static var path: String? {
        CloudStore.container?.appendingPathComponent("refresh.lock").path
    }

    /// Waits up to `timeout` seconds. A lock older than 30 seconds is left over from a
    /// process that ended mid-refresh, and is taken over.
    static func acquire(timeout: TimeInterval = 15) async -> Bool {
        guard let path else { return true }
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            let fd = open(path, O_CREAT | O_EXCL | O_WRONLY, 0o600)
            if fd >= 0 {
                close(fd)
                return true
            }
            if let attrs = try? FileManager.default.attributesOfItem(atPath: path),
               let made = attrs[.modificationDate] as? Date, Date().timeIntervalSince(made) > 30 {
                unlink(path)
                continue
            }
            if Date() > deadline { return false }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
    }

    static func release() {
        if let path { unlink(path) }
    }
}

/// Hands out a valid access token, refreshing (and rotating) it when needed.
actor Auth {
    static let shared = Auth()

    /// The stored session, read fresh each time (the other process may have changed it).
    nonisolated func currentSession() -> Session? {
        guard let data = Keychain.load() else { return nil }
        return try? JSONDecoder().decode(Session.self, from: data)
    }

    nonisolated var hasSession: Bool { currentSession() != nil }

    nonisolated func save(_ session: Session?) {
        if let session, let data = try? JSONEncoder().encode(session) {
            Keychain.save(data)
            syncDeviceId(session)
        } else {
            Keychain.delete()
        }
    }

    /// The Keychain keeps the session when the app is deleted, but the device id (App Group
    /// defaults) does not: a reinstall made a new id, and every upload under it was refused
    /// (403). The id the session was signed in with is the one the server knows, so use it.
    nonisolated func syncDeviceId(_ session: Session? = nil) {
        guard let s = session ?? currentSession(), let d = s.tokenDeviceId else { return }
        let store = CloudStore.shared
        if store.deviceId != d {
            AppLog.write("[auth] device id now matches the session")
            store.adoptDeviceId(d)
        }
    }

    /// Forget the session and the account's cached data on this device.
    nonisolated func signOutLocally() {
        save(nil)
        CloudStore.shared.clearAccountData()
    }

    /// A token that is valid for at least another minute.
    func accessToken() async throws -> String {
        guard let s = currentSession() else { throw APIError.signedOut }
        if s.accessIsFresh { return s.access }
        return try await refresh(stale: s.access)
    }

    /// Refresh because `stale` was rejected or ran out. If the other process (app or widget)
    /// already refreshed, its new token is used instead of refreshing again.
    func refresh(stale: String) async throws -> String {
        let locked = await RefreshLease.acquire()
        defer { if locked { RefreshLease.release() } }
        guard var s = currentSession() else { throw APIError.signedOut }
        if s.access != stale && s.accessIsFresh { return s.access }
        var retried = false
        while true {
            do {
                let r = try await API.refresh(token: s.refresh)
                let fresh = Session(r, method: s.method)
                save(fresh)
                AppLog.write("[auth] token refreshed")
                return fresh.access
            } catch APIError.signedOut {
                // The other process may have rotated the refresh token while this one waited
                // (or without the lock): use what it stored before giving up.
                if !retried, let again = currentSession(), again.refresh != s.refresh {
                    retried = true
                    if again.accessIsFresh { return again.access }
                    s = again
                    continue
                }
                AppLog.write("[auth] refresh rejected: signed out")
                signOutLocally()
                throw APIError.signedOut
            }
        }
    }
}
