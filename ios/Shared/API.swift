import CryptoKit
import Foundation

enum APIError: LocalizedError, Equatable {
    /// The session is gone (signed out elsewhere, removed, or expired).
    case signedOut
    /// The server's sign-in isn't set up yet (503 not_configured).
    case notConfigured
    case rateLimited
    case http(Int, String?)
    case network
    case decode

    var errorDescription: String? {
        switch self {
        case .signedOut: return String(localized: "登入已過期，請重新登入")
        case .notConfigured: return String(localized: "登入暫時無法使用")
        case .rateLimited: return String(localized: "太頻繁了，請稍後再試")
        case .http(let code, let error):
            if let error { return String(format: String(localized: "伺服器回應 %lld（%@）"), code, error) }
            return String(format: String(localized: "伺服器回應 %lld"), code)
        case .network: return String(localized: "連不上伺服器，請檢查網路")
        case .decode: return String(localized: "伺服器的回應無法讀取，請更新 App")
        }
    }
}

/// What this app runs on, as the server knows it. A watch is a "phone" there too, so older
/// versions of DW Bar still show its battery.
enum ThisPlatform {
    #if os(watchOS)
    static let os = "watchos"
    #else
    static let os = "ios"
    #endif
}

/// This device as the server knows it (sign-in).
struct DeviceHello: Encodable, Sendable {
    var id: String
    var name: String
    var os = ThisPlatform.os
    var kind = "phone"
}

/// `PUT /api/devices/<id>`
struct DeviceUpload: Encodable, Sendable {
    var name: String
    var os = ThisPlatform.os
    var kind = "phone"
    var app_version: String
    var snapshot: DeviceSnapshot
}

/// `POST /api/report` (the CopyC report format: docs/error-reports.md).
struct ProblemReport: Encodable, Sendable {
    var v = 1
    var platform = "ios"
    var kind = "manual"
    var code = "user.report"
    var device: String
    var version: String
    var os: String
    var message: String
    var log: String
    var description: String
    var email: String?
    var lang: String
}

/// The DW Bar account server (api.md).
enum API {
    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.waitsForConnectivity = false
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.httpAdditionalHeaders = ["User-Agent": "DWBar-iOS/\(AppConfig.version)"]
        return URLSession(configuration: c)
    }()

    private struct ErrorBody: Decodable { var error: String? }

    static func errorCode(_ data: Data) -> String? {
        (try? JSONDecoder().decode(ErrorBody.self, from: data))?.error
    }

    /// One request. Returns the body and status; only network failures throw.
    static func send(_ method: String, _ path: String, body: Data? = nil, token: String? = nil,
                     timeout: TimeInterval = 20) async throws -> (Data, Int) {
        var req = URLRequest(url: AppConfig.base.appendingPathComponent(path))
        req.httpMethod = method
        req.timeoutInterval = timeout
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if let token { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        do {
            let (data, resp) = try await session.data(for: req)
            return (data, (resp as? HTTPURLResponse)?.statusCode ?? 0)
        } catch is CancellationError {
            throw CancellationError()
        } catch let e as URLError where e.code == .cancelled {
            // The request was cancelled (the screen that asked went away), not a network failure.
            throw CancellationError()
        } catch {
            AppLog.write("[net] \(method) \(path) failed: \((error as NSError).domain) \((error as NSError).code)")
            throw APIError.network
        }
    }

    /// Turns a non-2xx status into an error.
    static func check(_ code: Int, _ data: Data, path: String) throws {
        if (200..<300).contains(code) { return }
        let err = errorCode(data)
        AppLog.write("[net] \(path) → \(code) \(err ?? "")")
        if code == 401 { throw APIError.signedOut }
        if code == 429 { throw APIError.rateLimited }
        if code == 503 && err == "not_configured" { throw APIError.notConfigured }
        throw APIError.http(code, err)
    }

    /// A request with the account's token. An expired token is refreshed once; a revoked
    /// session signs this device out.
    static func authed(_ method: String, _ path: String, body: Data? = nil, timeout: TimeInterval = 20) async throws -> Data {
        var token = try await Auth.shared.accessToken()
        var refreshed = false
        while true {
            let (data, code) = try await send(method, path, body: body, token: token, timeout: timeout)
            if code == 401 {
                if errorCode(data) != "signed_out" && !refreshed {
                    refreshed = true
                    token = try await Auth.shared.refresh(stale: token)
                    continue
                }
                AppLog.write("[net] \(path) → 401 signed out")
                Auth.shared.signOutLocally()
                throw APIError.signedOut
            }
            try check(code, data, path: path)
            return data
        }
    }

    static func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            AppLog.write("[net] decode \(T.self) failed")
            throw APIError.decode
        }
    }

    static func json<T: Encodable>(_ value: T) throws -> Data {
        try JSONEncoder().encode(value)
    }

    // MARK: Sign-in

    /// Sign in with Apple, natively. `authorizationCode` lets the server revoke the Apple
    /// sign-in when the account is deleted; `device` names this device for its session.
    static func signInWithApple(identityToken: String, authorizationCode: String?, device: DeviceHello) async throws -> TokenResponse {
        struct Body: Encodable { var identityToken: String; var authorizationCode: String?; var device: DeviceHello }
        let body = try json(Body(identityToken: identityToken, authorizationCode: authorizationCode, device: device))
        let (data, code) = try await send("POST", "api/auth/apple", body: body)
        try check(code, data, path: "api/auth/apple")
        return try decode(TokenResponse.self, data)
    }

    /// The one-time code from the web sign-in (Google) → tokens.
    static func exchange(code: String, device: DeviceHello) async throws -> TokenResponse {
        struct Body: Encodable { var code: String; var device: DeviceHello }
        let (data, status) = try await send("POST", "api/auth/exchange", body: try json(Body(code: code, device: device)))
        try check(status, data, path: "api/auth/exchange")
        return try decode(TokenResponse.self, data)
    }

    /// `POST /api/auth/companion`: this iPhone signs in the Apple Watch paired with it. Returns
    /// the server's answer as it is (a `TokenResponse`), to hand to the watch.
    static func companion(device: DeviceHello) async throws -> Data {
        struct Body: Encodable { var device: DeviceHello }
        return try await authed("POST", "api/auth/companion", body: try json(Body(device: device)), timeout: 15)
    }

    static func refresh(token: String) async throws -> TokenResponse {
        struct Body: Encodable { var refresh: String }
        let (data, code) = try await send("POST", "api/auth/refresh", body: try json(Body(refresh: token)), timeout: 15)
        try check(code, data, path: "api/auth/refresh")
        return try decode(TokenResponse.self, data)
    }

    static func signOut() async throws {
        _ = try await authed("POST", "api/auth/signout")
    }

    // MARK: Account and devices

    static func account() async throws -> AccountInfo {
        try decode(AccountInfo.self, try await authed("GET", "api/account"))
    }

    static func deleteAccount() async throws {
        _ = try await authed("DELETE", "api/account")
    }

    static func removeDevice(_ id: String) async throws {
        _ = try await authed("DELETE", "api/devices/\(id)")
    }

    static func upload(device id: String, _ body: DeviceUpload, timeout: TimeInterval = 20) async throws {
        _ = try await authed("PUT", "api/devices/\(id)", body: try json(body), timeout: timeout)
    }

    static func state(timeout: TimeInterval = 20) async throws -> CloudState {
        try decode(CloudState.self, try await authed("GET", "api/state", timeout: timeout))
    }

    // MARK: Problem reports

    static func report(_ r: ProblemReport) async throws {
        let (data, code) = try await send("POST", "api/report", body: try json(r))
        try check(code, data, path: "api/report")
    }

    /// The anonymous 16-hex device number that reports carry (not the account's device id).
    static func reportDeviceId(_ deviceId: String) -> String {
        let digest = SHA256.hash(data: Data("dwbar-report:\(deviceId)".utf8))
        return digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }
}
