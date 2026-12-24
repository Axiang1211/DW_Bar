import SwiftUI
import WatchKit
import WidgetKit

@main
struct DWBarWatchApp: App {
    @WKApplicationDelegateAdaptor(WatchAppDelegate.self) private var delegate
    @StateObject private var model = WatchModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            WatchRootView()
                .environmentObject(model)
                .onOpenURL { if let p = WatchPage(url: $0) { model.page = p } }
        }
        .onChange(of: scenePhase, initial: true) { _, phase in model.setLive(phase == .active) }
    }
}

@MainActor
final class WatchModel: ObservableObject {
    enum Phase: Equatable {
        case connecting, signedIn, demo
        /// Needs the iPhone: why, in words.
        case disconnected(String)
    }

    @Published private(set) var phase: Phase = .connecting
    @Published var page: WatchPage = .overview
    @Published private(set) var state: CloudState?
    @Published private(set) var lastFetch: Date?
    @Published private(set) var loading = false
    @Published private(set) var error: String?
    /// This watch's own battery, now.
    @Published private(set) var battery: Battery?

    private let store = CloudStore.shared
    private var live: Task<Void, Never>?
    private var asking = false

    init() {
        #if DEBUG
        // Screenshots: -dwdemo YES, -dwpage battery|ai|overview
        let args = UserDefaults.standard
        if args.bool(forKey: "dwdemo") { store.isDemo = true }
        if let p = args.string(forKey: "dwpage").flatMap(WatchPage.init(rawValue:)) { page = p }
        #endif
        adopt()
        NotificationCenter.default.addObserver(forName: WatchLink.changed, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.adopt() }
        }
        NotificationCenter.default.addObserver(forName: WatchLink.available, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.live != nil else { return }
                await self.connectIfNeeded()
            }
        }
    }

    var deviceId: String { store.deviceId }

    func batteries(at now: Date) -> [WatchBattery] {
        state?.watchBatteries(thisId: deviceId, mine: phase == .signedIn ? battery : nil, now: now) ?? []
    }

    /// Take over what is stored (by the iPhone's message, the widget or a background refresh).
    private func adopt() {
        if Auth.shared.hasSession {
            if phase != .signedIn { WidgetCenter.shared.invalidateConfigurationRecommendations() }
            phase = .signedIn
            state = store.cachedState
            lastFetch = store.lastFetch
        } else if store.isDemo {
            if phase != .demo { WidgetCenter.shared.invalidateConfigurationRecommendations() }
            phase = .demo
            state = .watchDemo()
            lastFetch = Date()
        } else if phase == .signedIn || phase == .demo {
            phase = .disconnected(String(localized: "在 iPhone 打開 DW Bar 登入，再按連接。"))
            state = nil
        }
    }

    /// On the screen: read right away, then every minute.
    func setLive(_ on: Bool) {
        live?.cancel()
        live = nil
        guard on else { return }
        live = Task { [weak self] in
            await self?.connectIfNeeded()
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(nanoseconds: 60_000_000_000)
            }
        }
    }

    func connectIfNeeded() async {
        adopt()
        guard phase != .signedIn, phase != .demo else { return }
        await connect()
    }

    /// Get a sign-in from the iPhone app.
    func connect() async {
        guard !asking else { return }
        asking = true
        defer { asking = false }
        phase = .connecting
        switch await WatchLink.shared.askForSession() {
        case .signedIn, .demo:
            adopt()
            await refresh()
        case .signedOut:
            phase = .disconnected(String(localized: "在 iPhone 打開 DW Bar 登入，再按連接。"))
        case .unreachable:
            phase = .disconnected(String(localized: "找不到 iPhone。把 iPhone 放在旁邊並解鎖，再按連接。"))
        case .failed(let why):
            phase = .disconnected(why)
        }
    }

    /// Everything that can be pinned to the face.
    private static func choices(_ s: CloudState) -> Set<String> {
        Set(s.devices.map { "\($0.id) \($0.name)" } + s.devices.flatMap { $0.snapshot?.bluetooth.map(\.id) ?? [] } + s.slices().map(\.id))
    }

    func refresh() async {
        battery = DeviceUploader.battery()
        guard phase == .signedIn, !loading else { return }
        loading = true
        defer { loading = false }
        do {
            try await DeviceUploader.upload(gap: 2 * 60, timeout: 10)
        } catch {
            AppLog.write("[sync] upload failed: \(error)")
        }
        do {
            let s = try await API.state(timeout: 12)
            let choices = Self.choices(s)
            let newChoices = choices != state.map(Self.choices)
            state = s
            lastFetch = Date()
            error = nil
            store.save(state: s)
            CloudStore.reloadWidgets()
            // The face editor lists the devices and AIs it was last told about.
            if newChoices { WidgetCenter.shared.invalidateConfigurationRecommendations() }
            let agents = Array(Set(s.devices.flatMap { $0.snapshot?.agents.map(\.agent) ?? [] }))
            Task {
                if await LogoStore.shared.prefetch(agents) {
                    CloudStore.reloadWidgets()
                    objectWillChange.send()
                }
            }
        } catch APIError.signedOut {
            // Removed from the account, or it expired: ask the iPhone again.
            Auth.shared.signOutLocally()
            state = nil
            await connect()
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }
}
