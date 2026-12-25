import Foundation

/// AIs this iPhone or iPad reads by itself (2.0.11), without a computer running DW Bar.
///
/// Only services that offer an official way to do it belong here. DeepSeek does: its API's
/// `GET /user/balance`, with a key the user made for their own account. The others have no such
/// way (or forbid other apps from signing in), so the computers keep reading those.
///
/// The key stays in this device's Keychain and goes only to DeepSeek; the balance stays on this
/// device too (`apply(to:)` adds it to the state after the server's part was saved). Neither is
/// ever uploaded or written to the log.
enum PhoneAI {
    private struct Stored: Codable {
        /// The DW Bar account that was signed in: another account on this device never sees it.
        var account: String
        var deepSeek: String
    }

    private struct Reading: Codable {
        var account: String
        var agent: Agent
    }

    enum LinkError: LocalizedError {
        case badKey, refused, busy, network, unreadable, keychain

        var errorDescription: String? {
            switch self {
            case .badKey: return String(localized: "這看起來不是 DeepSeek 的 API key，請整串複製再貼上")
            case .refused: return String(localized: "DeepSeek 不接受這把 API key，請檢查或建立新的")
            case .busy: return String(localized: "DeepSeek 現在很忙，請稍後再試")
            case .network: return String(localized: "連不上 DeepSeek，請檢查網路")
            case .unreadable: return String(localized: "DeepSeek 的回應無法讀取，請更新 App")
            case .keychain: return String(localized: "無法把 API key 存到這台裝置，請再試一次")
            }
        }
    }

    private static let readingKey = "phoneAI"
    private static let triedKey = "phoneAITried"

    // MARK: Stored on this device

    static var deepSeekKey: String? {
        guard let account = Auth.shared.currentSession()?.account.id,
              let data = Keychain.load(.phoneAI),
              let s = try? JSONDecoder().decode(Stored.self, from: data), s.account == account else { return nil }
        return s.deepSeek
    }

    /// What this device last read (nil when nothing is linked).
    static var reading: Agent? {
        guard let account = Auth.shared.currentSession()?.account.id,
              let data = CloudStore.shared.defaults.data(forKey: readingKey),
              let r = try? JSONDecoder().decode(Reading.self, from: data), r.account == account else { return nil }
        return r.agent
    }

    private static func save(_ agent: Agent, account: String) {
        guard let data = try? JSONEncoder().encode(Reading(account: account, agent: agent)) else { return }
        CloudStore.shared.defaults.set(data, forKey: readingKey)
    }

    static func clearReading() {
        CloudStore.shared.defaults.removeObject(forKey: readingKey)
        CloudStore.shared.defaults.removeObject(forKey: triedKey)
    }

    // MARK: Linking

    /// Check the key with DeepSeek, then keep it.
    static func linkDeepSeek(_ text: String) async throws {
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard key.count >= 16, key.count <= 256, key.allSatisfy({ $0.isASCII && !$0.isWhitespace }) else { throw LinkError.badKey }
        guard let account = Auth.shared.currentSession()?.account.id else { throw APIError.signedOut }
        let agent = try await DeepSeekAPI.balance(key: key, timeout: 15)
        guard let data = try? JSONEncoder().encode(Stored(account: account, deepSeek: key)),
              Keychain.save(data, as: .phoneAI) else { throw LinkError.keychain }
        save(agent, account: account)
        CloudStore.shared.defaults.set(Date(), forKey: triedKey)
        AppLog.write("[ai] deepseek linked")
    }

    /// Forget the key and what was read with it.
    static func unlink() {
        Keychain.delete(.phoneAI)
        clearReading()
    }

    // MARK: Reading

    /// Read again unless the last try (by the app or the widget) was less than `gap` seconds ago.
    /// Returns whether there is something new to show.
    @discardableResult
    static func refresh(gap: TimeInterval, timeout: TimeInterval = 15) async -> Bool {
        guard let key = deepSeekKey, let account = Auth.shared.currentSession()?.account.id else { return false }
        let defaults = CloudStore.shared.defaults
        if let last = defaults.object(forKey: triedKey) as? Date {
            let since = Date().timeIntervalSince(last)
            if since >= 0 && since < gap { return false }
        }
        defaults.set(Date(), forKey: triedKey)
        do {
            let agent = try await DeepSeekAPI.balance(key: key, timeout: timeout)
            // Unlinked, or another key linked, while DeepSeek was answering.
            guard deepSeekKey == key else { return false }
            save(agent, account: account)
            return true
        } catch LinkError.refused {
            guard deepSeekKey == key else { return false }
            save(DeepSeekAPI.agent(ok: false, notice: String(localized: "DeepSeek 不接受這把 API key 了，請到「設定 → DeepSeek」重新登入")), account: account)
            return true
        } catch {
            // Keep the last balance; the 資料來源 card says how old it is.
            return false
        }
    }

    /// The state with this device's own readings in it.
    static func apply(to state: CloudState) -> CloudState {
        guard let own = reading else { return state }
        var out = state
        // Computers don't send a balance, so theirs would only be the same AI without a number.
        for i in out.devices.indices {
            out.devices[i].snapshot?.agents.removeAll { $0.agent == own.agent && $0.windows.isEmpty }
        }
        let id = CloudStore.shared.deviceId
        let at = own.updated ?? state.now
        if let i = out.devices.firstIndex(where: { $0.id == id }) {
            if out.devices[i].snapshot == nil {
                out.devices[i].snapshot = DeviceSnapshot(v: 2, at: at, battery: nil, agents: [own], bluetooth: [])
            } else {
                out.devices[i].snapshot?.agents.append(own)
            }
        } else {
            out.devices.append(DeviceInfo(id: id, name: String(localized: "這台裝置"), os: ThisPlatform.os, kind: "phone",
                                          app_version: AppConfig.version, updated: at, online: true,
                                          snapshot: DeviceSnapshot(v: 2, at: at, battery: nil, agents: [own], bluetooth: [])))
        }
        return out
    }
}

/// DeepSeek's API (api-docs.deepseek.com, "Get User Balance").
enum DeepSeekAPI {
    static let balanceURL = URL(string: "https://api.deepseek.com/user/balance")!
    /// Where the user makes a key, and sees what it used.
    static let keysURL = URL(string: "https://platform.deepseek.com/api_keys")!

    struct Balance: Decodable {
        struct Info: Decodable {
            var currency: String
            var total_balance: String
        }
        var is_available: Bool?
        var balance_infos: [Info]
    }

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.waitsForConnectivity = false
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.httpShouldSetCookies = false
        return URLSession(configuration: c, delegate: NoRedirect(), delegateQueue: nil)
    }()

    /// The key goes to api.deepseek.com and nowhere else, so a redirect is not followed.
    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    static func agent(ok: Bool, balance: String? = nil, notice: String? = nil) -> Agent {
        Agent(agent: "deepseek", name: "DeepSeek", ok: ok, plan: "API", notice: notice,
              updated: Int(Date().timeIntervalSince1970), account: nil, windows: [], balance: balance)
    }

    static func balance(key: String, timeout: TimeInterval) async throws -> Agent {
        var req = URLRequest(url: balanceURL)
        req.timeoutInterval = timeout
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        let data: Data, code: Int
        do {
            let (d, r) = try await session.data(for: req)
            data = d
            code = (r as? HTTPURLResponse)?.statusCode ?? 0
        } catch {
            AppLog.write("[ai] deepseek failed: \((error as NSError).code)")
            throw PhoneAI.LinkError.network
        }
        guard code == 200 else {
            AppLog.write("[ai] deepseek → \(code)")
            switch code {
            case 401, 403: throw PhoneAI.LinkError.refused
            case 429, 500...599: throw PhoneAI.LinkError.busy
            default: throw PhoneAI.LinkError.unreadable
            }
        }
        guard let b = try? JSONDecoder().decode(Balance.self, from: data), let money = total(of: b.balance_infos) else {
            AppLog.write("[ai] deepseek: unreadable answer")
            throw PhoneAI.LinkError.unreadable
        }
        return agent(ok: true, balance: money, notice: b.is_available == false ? String(localized: "餘額不足，DeepSeek API 暫時不能用") : nil)
    }

    /// "¥110.00", or "¥110.00 / $5.00" with both wallets. An empty second wallet is left out.
    static func total(of infos: [Balance.Info]) -> String? {
        let all = infos.compactMap { i -> (String, Double)? in
            guard let v = Double(i.total_balance), v.isFinite else { return nil }
            return (i.currency == "CNY" ? "¥" : i.currency == "USD" ? "$" : "\(i.currency) ", v)
        }
        guard !all.isEmpty else { return nil }
        let used = all.filter { $0.1 != 0 }
        return (used.isEmpty ? [all[0]] : used).map { "\($0.0)\(String(format: "%.2f", $0.1))" }.joined(separator: " / ")
    }
}
