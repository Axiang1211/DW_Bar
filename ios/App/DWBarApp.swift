import SwiftUI

@main
struct DWBarApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(model)
                .onOpenURL { model.handle(url: $0) }
        }
    }
}

@MainActor
final class AppModel: ObservableObject {
    @Published var pairing: Pairing? = SyncStore.shared.pairing
    @Published var snapshot: SyncSnapshot? = SyncStore.shared.cached
    @Published var error: String?
    @Published var loading = false
    @Published var notice: String?

    func handle(url: URL) {
        guard let p = Pairing(url: url) else {
            notice = String(localized: "這不是 DW Bar 的配對連結")
            return
        }
        pair(p)
    }

    func pair(_ p: Pairing) {
        SyncStore.shared.pairing = p
        pairing = p
        snapshot = SyncStore.shared.cached
        error = nil
        notice = p.isDemo ? nil : String(localized: "已配對")
        Task { await refresh() }
    }

    /// What the system Paste button handed over (no "Allow Paste" prompt: the user tapped it).
    func pasted(_ text: String?) {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty,
              let url = URL(string: text) else {
            notice = String(localized: "剪貼簿裡沒有配對連結")
            return
        }
        handle(url: url)
    }

    func unpair() {
        SyncStore.shared.pairing = nil
        pairing = nil
        snapshot = nil
        error = nil
        SyncStore.reloadWidgets()
    }

    func refresh() async {
        guard pairing != nil, !loading else { return }
        loading = true
        defer { loading = false }
        do {
            let snap = try await SyncStore.shared.fetch()
            snapshot = snap
            error = nil
            SyncStore.reloadWidgets()
            // Icons are downloaded here, in the app, and picked up by the widget from the
            // App Group (the widget itself only fetches missing ones, briefly). Not awaited,
            // so pull-to-refresh doesn't wait for icon sites.
            let agents = snap.agents.map(\.agent)
            Task {
                if await LogoStore.shared.prefetch(agents) { SyncStore.reloadWidgets() }
            }
        } catch {
            self.error = error.localizedDescription
            SyncStore.reloadWidgets()
        }
    }
}
