import AuthenticationServices
import AVFAudio
import CoreBluetooth
import GameController
import Security
import SwiftUI
import UIKit

@main
struct DWBarApp: App {
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // Here and not in a view: the watch can start the app in the background, without a window.
        StoreShots.prepare()
        PhoneLink.shared.start()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(model)
                .environmentObject(model.widgets)
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            // Back in the foreground: upload this phone's battery and show the latest.
            // While it stays there, both keep updating.
            if phase == .active { Task { await model.foreground() } }
            model.setLive(phase == .active)
            if phase == .background { model.background() }
        }
        // iOS wakes the app now and then to upload this device's battery.
        .backgroundTask(.appRefresh(BackgroundSync.refreshId)) {
            BackgroundSync.schedule()
            await BackgroundSync.run("refresh")
        }
    }
}

/// The app's state: who is signed in (or the demo), the last state from the server, and the
/// account actions.
@MainActor
final class AppModel: ObservableObject {
    enum Phase: Equatable { case signedOut, demo, signedIn }
    enum Tab: Hashable { case overview, devices, widgets, settings }

    @Published private(set) var phase: Phase = .signedOut
    @Published var tab: Tab = .overview
    @Published private(set) var session: Session? = nil
    @Published private(set) var state: CloudState? = nil
    /// What the server sent, without the AIs this device reads itself (`PhoneAI` adds those).
    private var serverState: CloudState?
    /// DeepSeek as this device last read it, when it is linked here.
    @Published private(set) var deepSeek: Agent? = nil
    @Published private(set) var deepSeekLinked = false
    @Published private(set) var lastFetch: Date? = nil
    @Published private(set) var loading = false
    /// The last refresh failed (older numbers may still be shown).
    @Published var error: String? = nil
    /// Signing in, signing out or deleting.
    @Published private(set) var busy = false
    /// A one-off message shown as an alert.
    @Published var notice: String? = nil
    @Published private(set) var accountDevices: [DeviceInfo]? = nil
    /// This phone's own battery.
    @Published private(set) var localBattery: Battery? = nil
    /// The Bluetooth devices connected to this phone, as far as iOS tells (PhoneBluetooth).
    @Published private(set) var localBluetooth: [BluetoothDevice] = []
    @Published private(set) var bluetoothAccess: BluetoothAccess = .undecided
    @Published private(set) var readingBluetooth = false

    enum BluetoothAccess { case undecided, allowed, denied }

    /// 小工具 (countdowns, codes, clocks…): this iPhone's list, synced with the account.
    let widgets: WidgetsStore

    private let store = CloudStore.shared
    private var pendingUpload: Task<Void, Never>?
    private var live: Task<Void, Never>?
    private var backgroundTime = UIBackgroundTaskIdentifier.invalid
    private var batteryObservers: [NSObjectProtocol] = []

    init() {
        widgets = WidgetsStore()
        // Turn battery monitoring on first: until it is on, iOS reports no level (or an old one).
        UIDevice.current.isBatteryMonitoringEnabled = true
        let s = Auth.shared.currentSession()
        session = s
        if s != nil {
            phase = .signedIn
            serverState = store.cachedState
            deepSeekLinked = PhoneAI.deepSeekKey != nil
            deepSeek = PhoneAI.reading
            state = serverState.map { PhoneAI.apply(to: $0) }
            lastFetch = store.lastFetch
        } else if store.isDemo {
            phase = .demo
            state = .demo()
            lastFetch = Date()
        }
        if StoreShots.on {
            tab = ["devices": .devices, "widgets": .widgets, "settings": .settings][StoreShots.tab] ?? .overview
        }
        localBattery = DeviceUploader.battery()
        bluetoothAccess = Self.readBluetoothAccess()
        if phase == .signedIn { localBluetooth = DeviceUploader.savedBluetooth() }
        // Follow the battery while the app is open, so 這支 iPhone (and what the computers see) stays current.
        for name in [UIDevice.batteryLevelDidChangeNotification, UIDevice.batteryStateDidChangeNotification,
                     .NSProcessInfoPowerStateDidChange] {
            let token = NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.batteryChanged() }
            }
            batteryObservers.append(token)
        }
        // Headphones or a controller came or went: read the list again.
        for name in [AVAudioSession.routeChangeNotification, .GCControllerDidConnect, .GCControllerDidDisconnect] {
            let token = NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in await self?.accessoriesChanged() }
            }
            batteryObservers.append(token)
        }
        AppLog.write("[app] DW Bar \(AppConfig.version) (\(AppConfig.build)) on \(DeviceFacts.osLine), \(Self.phaseName(phase))")
    }

    var isDemo: Bool { phase == .demo }
    var deviceId: String { store.deviceId }
    var entries: [AIEntry] { state?.entries() ?? [] }

    /// "這支 iPhone" / "這台 iPad".
    var thisDeviceName: String {
        UIDevice.current.userInterfaceIdiom == .pad ? String(localized: "這台 iPad") : String(localized: "這支 iPhone")
    }

    private static func phaseName(_ p: Phase) -> String {
        switch p {
        case .signedIn: return "signed in"
        case .demo: return "demo"
        case .signedOut: return "signed out"
        }
    }

    // MARK: Demo

    func startDemo() {
        store.isDemo = true
        tab = .overview
        state = .demo()
        lastFetch = Date()
        error = nil
        phase = .demo
        CloudStore.reloadWidgets()
        PhoneLink.shared.push()
    }

    /// Back to the sign-in screen.
    func endDemo() {
        store.isDemo = false
        state = nil
        lastFetch = nil
        tab = .overview
        phase = .signedOut
        CloudStore.reloadWidgets()
        PhoneLink.shared.push()
    }

    // MARK: Sign-in

    private func hello() -> DeviceHello {
        DeviceHello(id: deviceId, name: UIDevice.current.name)
    }

    /// Sign in with Apple finished in the system sheet.
    func signInWithApple(identityToken: String?, authorizationCode: String?) async {
        guard let identityToken, !identityToken.isEmpty else {
            notice = String(localized: "登入失敗，請再試一次")
            return
        }
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let r = try await API.signInWithApple(identityToken: identityToken, authorizationCode: authorizationCode, device: hello())
            signedIn(r, method: "apple")
        } catch {
            notice = signInMessage(error)
        }
    }

    /// Sign in with Google: the server's web flow in the system browser sheet, back through
    /// dwbar://auth with a one-time code.
    func signInWithGoogle(_ web: WebAuthenticationSession) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        let state = Self.randomState()
        var c = URLComponents(url: AppConfig.base.appendingPathComponent("auth/google/start"), resolvingAgainstBaseURL: false)
        c?.queryItems = [URLQueryItem(name: "ret", value: AppConfig.callbackURL), URLQueryItem(name: "state", value: state)]
        guard let url = c?.url else { return }
        do {
            let back = try await web.authenticate(using: url, callbackURLScheme: AppConfig.callbackScheme,
                                                  preferredBrowserSession: .ephemeral)
            let items = URLComponents(url: back, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let value: (String) -> String? = { name in items.first { $0.name == name }?.value }
            guard value("state") == state else {
                AppLog.write("[auth] google: state mismatch")
                notice = String(localized: "登入失敗，請再試一次")
                return
            }
            if let err = value("error") {
                AppLog.write("[auth] google: \(err)")
                notice = err == "not_configured"
                    ? String(localized: "登入暫時無法使用")
                    : String(format: String(localized: "登入失敗（%@）"), err)
                return
            }
            guard let code = value("code"), !code.isEmpty else {
                notice = String(localized: "登入失敗，請再試一次")
                return
            }
            let r = try await API.exchange(code: code, device: hello())
            signedIn(r, method: "google")
        } catch {
            if Self.isCancel(error) { return }
            notice = signInMessage(error)
        }
    }

    private func signedIn(_ r: TokenResponse, method: String) {
        let s = Session(r, method: method)
        Auth.shared.save(s)
        AppLog.write("[auth] signed in with \(method)")
        store.isDemo = false
        session = s
        serverState = nil
        state = nil
        lastFetch = nil
        error = nil
        tab = .overview
        DeviceUploader.reset()
        localBluetooth = []
        phase = .signedIn
        showPhoneAI()
        CloudStore.reloadWidgets()
        Task { await self.foreground() }
    }

    private func signInMessage(_ error: Error) -> String {
        AppLog.write("[auth] sign-in failed: \(error)")
        if let e = error as? APIError {
            switch e {
            case .notConfigured, .network, .rateLimited: return e.localizedDescription
            default: break
            }
        }
        return String(localized: "登入失敗，請再試一次")
    }

    nonisolated static func isCancel(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let e = error as? ASWebAuthenticationSessionError, e.code == .canceledLogin { return true }
        if let e = error as? ASAuthorizationError, e.code == .canceled { return true }
        return false
    }

    /// 32 random bytes as base64url (43 url-safe characters).
    nonisolated static func randomState() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        if SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) != errSecSuccess {
            return (UUID().uuidString + UUID().uuidString).replacingOccurrences(of: "-", with: "")
        }
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    // MARK: Sync

    /// The app came to the foreground: upload this phone's battery, then read the state. Its
    /// Bluetooth devices take a few seconds to read, so they follow with their own upload.
    func foreground() async {
        localBattery = DeviceUploader.battery()
        bluetoothAccess = Self.readBluetoothAccess()
        switch phase {
        case .signedOut: return
        case .demo:
            state = .demo()
            lastFetch = Date()
            await widgets.pull()
        case .signedIn:
            Task { await self.readBluetooth() }
            await uploadThisDevice()
            await refresh()
        }
    }

    // MARK: AIs signed in to on this device

    /// Show what this device last read next to what the server sent.
    private func showPhoneAI() {
        deepSeekLinked = PhoneAI.deepSeekKey != nil
        deepSeek = PhoneAI.reading
        if phase == .signedIn, let s = serverState { state = PhoneAI.apply(to: s) }
    }

    private func readPhoneAI(gap: TimeInterval) async {
        guard phase == .signedIn, await PhoneAI.refresh(gap: gap) else { return }
        showPhoneAI()
    }

    /// 連結 DeepSeek: the key is checked with DeepSeek first and kept only when it works.
    /// Returns nil when it does, else what went wrong.
    func linkDeepSeek(_ key: String) async -> String? {
        guard phase == .signedIn else { return nil }
        do {
            try await PhoneAI.linkDeepSeek(key)
            showPhoneAI()
            CloudStore.reloadWidgets()
            Task { await LogoStore.shared.prefetch(["deepseek"]) }
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func unlinkDeepSeek() {
        PhoneAI.unlink()
        showPhoneAI()
        CloudStore.reloadWidgets()
    }

    /// How often the open app reads and syncs again. The server takes one upload per device
    /// every 20 seconds.
    private static let liveInterval: TimeInterval = 30

    /// While the app is on the screen: every 30 seconds read this phone's Bluetooth devices
    /// (uploaded when something changed) and what the other devices sent. The phone's own
    /// battery follows iOS's notifications, so it goes out as soon as it changes.
    func setLive(_ on: Bool) {
        live?.cancel()
        live = nil
        guard on else { return }
        live = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(Self.liveInterval * 1_000_000_000))
                guard !Task.isCancelled, let self else { return }
                guard self.phase == .signedIn else { continue }
                await self.readBluetooth()
                await self.readPhoneAI(gap: 5 * 60)
                // Nothing changed for a while: still tell the others this device is online.
                if DeviceUploader.wait(gap: 5 * 60) <= 0 { await self.uploadThisDevice() }
                await self.refreshQuietly()
            }
        }
    }

    /// A new state from the server, with this device's own readings added.
    private func show(_ s: CloudState) {
        serverState = s
        state = PhoneAI.apply(to: s)
        lastFetch = Date()
        error = nil
    }

    /// The state again, without the spinner or an error message (the next round is close).
    private func refreshQuietly() async {
        guard phase == .signedIn, !loading else { return }
        do {
            let s = try await API.state()
            guard phase == .signedIn else { return }
            show(s)
            store.save(state: s)
            PhoneLink.shared.push(gap: 5 * 60)
        } catch APIError.signedOut {
            handleSignedOut()
        } catch {
            if !Self.isCancel(error) { AppLog.write("[sync] live refresh failed: \(error)") }
        }
    }

    /// The app is leaving the screen: ask for background refreshes, and send what is still
    /// waiting for the server's 20-second gap.
    func background() {
        BackgroundSync.schedule()
        guard pendingUpload != nil else { return }
        endBackgroundTime()
        backgroundTime = UIApplication.shared.beginBackgroundTask { [weak self] in
            Task { @MainActor in self?.endBackgroundTime() }
        }
        Task {
            await pendingUpload?.value
            endBackgroundTime()
        }
    }

    private func endBackgroundTime() {
        guard backgroundTime != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTime)
        backgroundTime = .invalid
    }

    /// Upload this phone's battery and Bluetooth devices (no AIs). The server takes one upload
    /// per device every 20 seconds: a newer reading waits for its turn instead of being lost.
    private func uploadThisDevice() async {
        let wait = DeviceUploader.wait()
        if wait > 0 {
            guard pendingUpload == nil else { return }
            pendingUpload = Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64((wait + 0.5) * 1_000_000_000))
                await self?.sendUpload()
                self?.pendingUpload = nil
            }
            return
        }
        await sendUpload()
    }

    private func sendUpload() async {
        guard phase == .signedIn else { return }
        do {
            try await DeviceUploader.upload()
        } catch APIError.signedOut {
            handleSignedOut()
        } catch {
            AppLog.write("[sync] upload failed: \(error)")
        }
    }

    // MARK: This phone's Bluetooth devices

    /// Read them again, and upload when something changed.
    func readBluetooth() async {
        guard phase == .signedIn, !readingBluetooth else { return }
        readingBluetooth = true
        defer { readingBluetooth = false }
        let before = localBluetooth
        let found = await PhoneReading.refresh(foreground: true)
        guard phase == .signedIn else { return }
        bluetoothAccess = Self.readBluetoothAccess()
        localBluetooth = found
        if found != before {
            AppLog.write("[bt] \(found.count) devices, \(found.filter { $0.percent != nil }.count) with a battery")
            await uploadThisDevice()
        }
    }

    /// 允許藍牙: the system asks once, then the devices are read.
    func askForBluetooth() async {
        guard phase == .signedIn else { return }
        _ = await BluetoothBatteryReader.shared.read(pods: false)
        bluetoothAccess = Self.readBluetoothAccess()
        await readBluetooth()
    }

    private func accessoriesChanged() async {
        guard phase == .signedIn, UIApplication.shared.applicationState == .active else { return }
        // The route and a new controller's battery settle a moment after the notification.
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        await readBluetooth()
    }

    static func readBluetoothAccess() -> BluetoothAccess {
        switch CBCentralManager.authorization {
        case .notDetermined: return .undecided
        case .allowedAlways: return .allowed
        default: return .denied
        }
    }

    func refresh() async {
        switch phase {
        case .signedOut: return
        case .demo:
            state = .demo()
            lastFetch = Date()
            return
        case .signedIn: break
        }
        guard !loading else { return }
        // The 小工具 list syncs alongside (its own request).
        Task { await self.widgets.pull() }
        Task { await self.readPhoneAI(gap: 20) }
        loading = true
        defer { loading = false }
        do {
            let s: CloudState
            do {
                s = try await API.state()
            } catch APIError.network where !Task.isCancelled {
                // One quick retry: a single slow answer shouldn't show "連不上伺服器".
                try await Task.sleep(nanoseconds: 1_500_000_000)
                s = try await API.state()
            }
            show(s)
            store.save(state: s)
            CloudStore.reloadWidgets()
            PhoneLink.shared.push()
            // Icons are downloaded here and picked up by the widget from the App Group.
            let agents = Array(Set(s.devices.flatMap { $0.snapshot?.agents.map(\.agent) ?? [] }))
            Task {
                if await LogoStore.shared.prefetch(agents) { CloudStore.reloadWidgets() }
            }
        } catch APIError.signedOut {
            handleSignedOut()
        } catch {
            if Self.isCancel(error) { return }
            self.error = error.localizedDescription
        }
    }

    func loadAccount() async {
        guard phase == .signedIn else { return }
        do {
            accountDevices = try await API.account().devices
        } catch APIError.signedOut {
            handleSignedOut()
        } catch {
            AppLog.write("[account] load failed: \(error)")
        }
    }

    /// The server ended this session (signed out elsewhere, removed, or expired).
    private func handleSignedOut() {
        guard phase == .signedIn else { return }
        Auth.shared.signOutLocally()
        resetToSignIn()
        notice = String(localized: "登入已過期，請重新登入")
    }

    private func resetToSignIn() {
        DeviceUploader.reset()
        localBluetooth = []
        BackgroundSync.schedule() // nothing to upload any more: cancels it
        session = nil
        serverState = nil
        state = nil
        showPhoneAI()
        lastFetch = nil
        accountDevices = nil
        error = nil
        tab = .overview
        phase = .signedOut
        CloudStore.reloadWidgets()
        PhoneLink.shared.push()
    }

    // MARK: Account actions

    func signOut() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        await PhoneLink.shared.removeWatch()
        do {
            try await API.signOut()
        } catch {
            AppLog.write("[auth] sign-out request failed: \(error)")
        }
        PhoneAI.unlink()
        Auth.shared.signOutLocally()
        AppLog.write("[auth] signed out")
        resetToSignIn()
    }

    /// `DELETE /api/account`: the account, every device and all synced data.
    func deleteAccount() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            try await API.deleteAccount()
            widgets.clearAccountCopy()
            PhoneAI.unlink()
            Auth.shared.signOutLocally()
            AppLog.write("[auth] account deleted")
            resetToSignIn()
            notice = String(localized: "帳號和所有同步資料已刪除")
        } catch APIError.signedOut {
            handleSignedOut()
        } catch {
            notice = String(format: String(localized: "無法刪除帳號：%@"), error.localizedDescription)
        }
    }

    /// Remove another device (it is signed out and its data deleted).
    func removeDevice(_ id: String) async {
        do {
            try await API.removeDevice(id)
            await loadAccount()
            await refresh()
        } catch APIError.signedOut {
            handleSignedOut()
        } catch {
            notice = String(format: String(localized: "無法移除裝置：%@"), error.localizedDescription)
        }
    }

    /// `POST /api/report`. Returns nil when the server took it, else why it didn't.
    func sendReport(description: String, email: String) async -> String? {
        let text = description.trimmingCharacters(in: .whitespacesAndNewlines)
        let mail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        AppLog.write("[report] sending (\(Self.phaseName(phase)), \(state?.devices.count ?? 0) devices)")
        let idiom = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        let firstLine = text.split(separator: "\n").first.map { String($0.prefix(200)) } ?? "user report"
        let report = ProblemReport(
            device: API.reportDeviceId(deviceId),
            version: AppConfig.version,
            os: String("\(DeviceFacts.osLine) \(idiom)".prefix(80)),
            message: firstLine,
            log: String(AppLog.tail().suffix(60 * 1024)),
            description: String(text.prefix(1000)),
            email: mail.isEmpty ? nil : mail,
            lang: String((Locale.preferredLanguages.first ?? "zh-Hant").prefix(16)))
        do {
            try await API.report(report)
            AppLog.write("[report] sent")
            return nil
        } catch {
            return String(format: String(localized: "回報沒有送出：%@"), error.localizedDescription)
        }
    }

    // MARK: This device

    /// iOS says the battery level, the charging state or Low Power Mode changed.
    private func batteryChanged() {
        let b = DeviceUploader.battery()
        guard b != localBattery else { return }
        localBattery = b
        if phase == .signedIn { Task { await uploadThisDevice() } }
    }
}
