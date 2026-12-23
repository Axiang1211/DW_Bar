import Foundation
import WatchConnectivity
import WatchKit

/// The watch's side: asks the iPhone app for a sign-in, and takes the state it passes along.
final class WatchLink: NSObject, WCSessionDelegate, @unchecked Sendable {
    static let shared = WatchLink()

    enum Answer: Sendable {
        case signedIn, demo, signedOut, unreachable
        case failed(String)
    }

    /// Something from the iPhone was stored: the open app shows it.
    static let changed = Notification.Name("app.dwbar.watch.changed")
    /// The iPhone is signed in and this watch isn't: worth asking now.
    static let available = Notification.Name("app.dwbar.watch.available")

    func start() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// Ask the iPhone app to sign this watch in to its account. Wakes the iPhone app when needed;
    /// the iPhone has to be nearby.
    func askForSession() async -> Answer {
        let s = WCSession.default
        // Right after the start, activation and the connection take a moment.
        for _ in 0..<32 where s.activationState != .activated || !s.isReachable {
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        guard s.activationState == .activated, s.isReachable else { return .unreachable }
        let name = await DeviceUploader.name()
        let ask: [String: Any] = [
            WatchLinkKey.ask: WatchLinkKey.askSession,
            WatchLinkKey.deviceId: CloudStore.shared.deviceId,
            WatchLinkKey.deviceName: name,
        ]
        return await withCheckedContinuation { (done: CheckedContinuation<Answer, Never>) in
            s.sendMessage(ask) { reply in
                done.resume(returning: self.take(reply))
            } errorHandler: { error in
                AppLog.write("[link] ask failed: \((error as NSError).code)")
                done.resume(returning: .unreachable)
            }
        }
    }

    /// Store what the iPhone sent: the reply to `ask` (with tokens), or its newest context.
    @discardableResult
    private func take(_ info: [String: Any]) -> Answer {
        let store = CloudStore.shared
        if let e = info[WatchLinkKey.error] as? String { return .failed(e) }
        // watchOS allows a widget some 40 to 70 reloads a day, so new numbers alone reload it at most
        // every 10 minutes; signing in or out does right away.
        let was = (Auth.shared.hasSession, store.isDemo)
        defer {
            let key = "linkReloaded"
            let last = store.defaults.object(forKey: key) as? Date ?? .distantPast
            if was != (Auth.shared.hasSession, store.isDemo) || info[WatchLinkKey.tokens] != nil || Date().timeIntervalSince(last) > 10 * 60 {
                store.defaults.set(Date(), forKey: key)
                CloudStore.reloadWidgets()
            }
            NotificationCenter.default.post(name: Self.changed, object: nil)
        }
        switch info[WatchLinkKey.phase] as? String {
        case "demo":
            if Auth.shared.hasSession { Auth.shared.signOutLocally() }
            store.isDemo = true
            return .demo
        case "signedIn":
            store.isDemo = false
            if let raw = info[WatchLinkKey.tokens] as? Data, let t = try? API.decode(TokenResponse.self, raw) {
                Auth.shared.save(Session(t, method: info[WatchLinkKey.method] as? String ?? "apple"))
                DeviceUploader.reset()
                AppLog.write("[link] signed in by the iPhone")
            }
            guard let session = Auth.shared.currentSession() else { return .signedOut }
            if let account = info[WatchLinkKey.account] as? String, account != session.account.id {
                // The iPhone switched accounts: this one's numbers are no longer wanted here.
                Auth.shared.signOutLocally()
                return .signedOut
            }
            if let raw = info[WatchLinkKey.state] as? Data, let at = info[WatchLinkKey.stateAt] as? Double,
               at > (store.lastFetch?.timeIntervalSince1970 ?? 0),
               let state = try? JSONDecoder().decode(CloudState.self, from: raw) {
                store.save(state: state, at: Date(timeIntervalSince1970: at))
            }
            return .signedIn
        case "signedOut":
            store.isDemo = false
            if Auth.shared.hasSession { Auth.shared.signOutLocally() }
            return .signedOut
        default:
            return .failed(String(localized: "請更新 iPhone 上的 DW Bar"))
        }
    }

    // MARK: WCSessionDelegate

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        if activationState == .activated, !session.receivedApplicationContext.isEmpty { take(session.receivedApplicationContext) }
    }

    func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) {
        take(context)
        if context[WatchLinkKey.phase] as? String == "signedIn", !Auth.shared.hasSession {
            NotificationCenter.default.post(name: Self.available, object: nil)
        }
    }
    /// The iPhone came near: an open app that is still waiting for it asks again by itself.
    func sessionReachabilityDidChange(_ session: WCSession) {
        if session.isReachable, !Auth.shared.hasSession, !CloudStore.shared.isDemo {
            NotificationCenter.default.post(name: Self.available, object: nil)
        }
    }

    func session(_ session: WCSession, didReceiveUserInfo info: [String: Any] = [:]) { take(info) }
}

/// Work while the app isn't on the screen: upload the watch's battery and read the account, so the
/// complications are current. watchOS decides when it really runs.
final class WatchAppDelegate: NSObject, WKApplicationDelegate {
    func applicationDidFinishLaunching() {
        WatchLink.shared.start()
        Self.schedule()
    }

    func applicationDidEnterBackground() { Self.schedule() }

    static func schedule() {
        WKApplication.shared().scheduleBackgroundRefresh(withPreferredDate: Date(timeIntervalSinceNow: 20 * 60), userInfo: nil) { error in
            if let error { AppLog.write("[bg] schedule failed: \((error as NSError).code)") }
        }
    }

    func handle(_ backgroundTasks: Set<WKRefreshBackgroundTask>) {
        for task in backgroundTasks {
            switch task {
            case let t as WKApplicationRefreshBackgroundTask:
                Self.schedule()
                Task {
                    await Self.sync()
                    t.setTaskCompletedWithSnapshot(false)
                }
            case let t as WKWatchConnectivityRefreshBackgroundTask:
                // The delegate gets the iPhone's data in the meantime.
                Task {
                    for _ in 0..<20 where WCSession.default.activationState != .activated || WCSession.default.hasContentPending {
                        try? await Task.sleep(nanoseconds: 250_000_000)
                    }
                    t.setTaskCompletedWithSnapshot(false)
                }
            default:
                task.setTaskCompletedWithSnapshot(false)
            }
        }
    }

    static func sync() async {
        guard Auth.shared.hasSession else { return }
        do {
            try await DeviceUploader.upload(timeout: 8)
        } catch {
            AppLog.write("[bg] upload failed: \(error)")
        }
        do {
            CloudStore.shared.save(state: try await API.state(timeout: 10))
            CloudStore.reloadWidgets()
        } catch {
            AppLog.write("[bg] read failed: \(error)")
        }
    }
}
