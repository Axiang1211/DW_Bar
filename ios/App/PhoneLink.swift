import Foundation
import WatchConnectivity

/// The iPhone's side of the Apple Watch app: signs the watch in to the same account when it asks,
/// and passes along what the iPhone reads. On an iPad, or without a watch, it does nothing.
final class PhoneLink: NSObject, WCSessionDelegate, @unchecked Sendable {
    static let shared = PhoneLink()

    /// The paired watch's id on the account, to remove it when this iPhone signs out.
    private static let watchKey = "watchDeviceId"
    /// The system allows about 50 complication updates a day: at most one every 30 minutes.
    private static let complicationGap: TimeInterval = 30 * 60
    private let lock = NSLock()
    private var lastComplication = Date.distantPast
    private var lastPush = Date.distantPast

    /// Called when the app starts, also when the watch wakes it in the background.
    func start() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    var watchDeviceId: String? {
        get { CloudStore.shared.defaults.string(forKey: Self.watchKey) }
        set { CloudStore.shared.defaults.set(newValue, forKey: Self.watchKey) }
    }

    /// A watch is paired and has DW Bar on it.
    var hasWatchApp: Bool {
        guard WCSession.isSupported() else { return false }
        let s = WCSession.default
        return s.activationState == .activated && s.isPaired && s.isWatchAppInstalled
    }

    // MARK: To the watch

    /// Tell the watch who is signed in and what the account looks like now. The system keeps only
    /// the newest one and delivers it when it sees fit.
    func push(gap: TimeInterval = 0) {
        guard hasWatchApp else { return }
        let now = Date()
        lock.lock()
        let soon = now.timeIntervalSince(lastPush) < gap
        if !soon { lastPush = now }
        lock.unlock()
        if soon { return }
        let info = current()
        let s = WCSession.default
        do {
            try s.updateApplicationContext(info)
        } catch {
            AppLog.write("[watch] context failed: \((error as NSError).code)")
        }
        lock.lock()
        let due = now.timeIntervalSince(lastComplication) >= Self.complicationGap
        if due { lastComplication = now }
        lock.unlock()
        // With DW Bar on the watch face, this kind wakes the watch app right away.
        if due, s.isComplicationEnabled, s.remainingComplicationUserInfoTransfers > 0 {
            s.transferCurrentComplicationUserInfo(info)
        }
    }

    /// Read the account in the background for the watch (after this iPhone's own upload).
    func refreshInBackground() async {
        guard hasWatchApp, Auth.shared.hasSession else { return }
        do {
            CloudStore.shared.save(state: try await API.state(timeout: 10))
            push()
        } catch {
            AppLog.write("[watch] background read failed: \(error)")
        }
    }

    private func current() -> [String: Any] {
        let store = CloudStore.shared
        guard let session = Auth.shared.currentSession() else {
            return [WatchLinkKey.phase: store.isDemo ? "demo" : "signedOut", WatchLinkKey.stateAt: Date().timeIntervalSince1970]
        }
        var info: [String: Any] = [WatchLinkKey.phase: "signedIn", WatchLinkKey.account: session.account.id]
        // WatchConnectivity takes about 65 KB at a time; the watch reads a bigger state itself.
        if let state = store.cachedState, let at = store.lastFetch,
           let data = try? JSONEncoder().encode(state), data.count < 50_000 {
            info[WatchLinkKey.state] = data
            info[WatchLinkKey.stateAt] = at.timeIntervalSince1970
        }
        return info
    }

    // MARK: Signing the watch in

    private func signIn(watch id: String, name: String) async -> [String: Any] {
        guard let session = Auth.shared.currentSession() else { return current() }
        do {
            let tokens = try await API.companion(device: DeviceHello(id: id, name: name, os: "watchos"))
            watchDeviceId = id
            AppLog.write("[watch] signed in")
            var info = current()
            info[WatchLinkKey.tokens] = tokens
            info[WatchLinkKey.method] = session.method
            return info
        } catch {
            AppLog.write("[watch] sign-in failed: \(error)")
            return [WatchLinkKey.error: error.localizedDescription]
        }
    }

    /// This iPhone is signing out: the watch goes with it.
    func removeWatch() async {
        guard let id = watchDeviceId else { return }
        watchDeviceId = nil
        try? await API.removeDevice(id)
    }

    // MARK: WCSessionDelegate

    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        guard message[WatchLinkKey.ask] as? String == WatchLinkKey.askSession,
              let id = message[WatchLinkKey.deviceId] as? String else {
            replyHandler([:])
            return
        }
        let name = message[WatchLinkKey.deviceName] as? String ?? "Apple Watch"
        Task { replyHandler(await self.signIn(watch: id, name: name)) }
    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        if activationState == .activated { push() }
    }

    func sessionWatchStateDidChange(_ session: WCSession) { push() }
    func sessionDidBecomeInactive(_ session: WCSession) {}
    /// Another watch was paired: talk to that one.
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }
}
