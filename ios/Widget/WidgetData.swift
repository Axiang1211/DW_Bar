import SwiftUI
import WidgetKit

/// What a widget has to show.
enum WidgetFeed: Sendable {
    /// No account on this device (and not in the demo).
    case signedOut
    /// Signed in, but nothing was read yet.
    case waiting(String?)
    /// `error`: the last refresh failed and this is older data.
    case ready(CloudState, fetched: Date?, error: String?, demo: Bool)

    var state: CloudState? {
        if case .ready(let s, _, _, _) = self { return s }
        return nil
    }
}

enum WidgetLoader {
    /// The state the AI and computer pickers list: the saved one, or the demo's.
    static func knownState() -> CloudState? {
        if Auth.shared.hasSession { return CloudStore.shared.cachedState }
        return CloudStore.shared.isDemo ? .demo() : nil
    }

    /// Read `/api/state` with the shared tokens; fall back to what the app saved.
    static func load(network: Bool) async -> WidgetFeed {
        let store = CloudStore.shared
        guard Auth.shared.hasSession else {
            return store.isDemo ? .ready(.demo(), fetched: Date(), error: nil, demo: true) : .signedOut
        }
        if network {
            await uploadThisDevice()
            do {
                let s = try await API.state(timeout: 12)
                store.save(state: s)
                return .ready(s, fetched: Date(), error: nil, demo: false)
            } catch APIError.signedOut {
                return .signedOut
            } catch {
                AppLog.write("[widget] refresh failed: \(error)")
                if let cached = store.cachedState {
                    return .ready(cached, fetched: store.lastFetch, error: error.localizedDescription, demo: false)
                }
                return .waiting(error.localizedDescription)
            }
        }
        if let cached = store.cachedState {
            return .ready(cached, fetched: store.lastFetch, error: nil, demo: false)
        }
        return .waiting(nil)
    }

    /// iOS runs the widget about every 15 to 60 minutes while it is on the screen, so it also
    /// uploads this device's battery then: the other devices stay current with the app closed.
    /// Reloads come every 15 minutes at best, so a 20-minute gap makes it every 30 minutes, and
    /// several widgets that reload together send one upload. Low Power Mode turned on or off goes sooner.
    private static func uploadThisDevice() async {
        do {
            let gap = DeviceUploader.savingChanged ? DeviceUploader.serverGap : 20 * 60
            if try await DeviceUploader.upload(gap: gap, timeout: 8) { AppLog.write("[widget] battery uploaded") }
        } catch {
            AppLog.write("[widget] battery upload failed: \(error)")
        }
    }

    /// The gallery and placeholders: sample numbers.
    static var sample: WidgetFeed { .ready(.demo(), fetched: Date(), error: nil, demo: true) }

    /// When the widget needs redrawing: every 10 minutes for the next 6 hours, plus the exact
    /// moments a window resets and a countdown drops under a day (it turns into a live timer).
    static func entryDates(from now: Date, state: CloudState?) -> [Date] {
        let horizon = now.addingTimeInterval(6 * 3600)
        var dates = (0..<36).map { now.addingTimeInterval(Double($0) * 600) }
        for d in state?.devices ?? [] {
            for a in d.snapshot?.agents ?? [] {
                for w in a.windows {
                    guard let r = w.resetDate else { continue }
                    dates.append(r)
                    dates.append(r.addingTimeInterval(-24 * 3600))
                }
            }
            if let u = d.updatedDate {
                dates.append(u.addingTimeInterval(50 * 60 + 1))
                if !d.isComputer { dates.append(u.addingTimeInterval(DeviceInfo.phoneBatteryAge + 1)) }
            }
        }
        var out: [Date] = []
        for d in dates.filter({ $0 >= now && $0 <= horizon }).sorted() {
            if let last = out.last, d.timeIntervalSince(last) < 1 { continue }
            out.append(d)
        }
        return out
    }

    /// A timeline for `options`, refreshed again in about 15 minutes.
    static func timeline<O: Sendable>(_ options: O) async -> Timeline<FeedEntry<O>> {
        let feed = await load(network: true)
        let now = Date()
        let entries = entryDates(from: now, state: feed.state).map { FeedEntry(date: $0, feed: feed, options: options) }
        if let agents = feed.state?.devices.flatMap({ $0.snapshot?.agents.map(\.agent) ?? [] }), !agents.isEmpty {
            // Missing icons only, briefly; the app downloads the rest.
            Task.detached { await LogoStore.shared.prefetch(agents, refreshOld: false, timeout: 5) }
        }
        return Timeline(entries: entries, policy: .after(now.addingTimeInterval(15 * 60)))
    }

    static func snapshot<O: Sendable>(_ options: O, preview: Bool) async -> FeedEntry<O> {
        var feed = await load(network: false)
        if preview, case .signedOut = feed { feed = sample }
        return FeedEntry(date: Date(), feed: feed, options: options)
    }
}

struct FeedEntry<Options: Sendable>: TimelineEntry {
    let date: Date
    let feed: WidgetFeed
    let options: Options
}

// MARK: - Providers

struct UsageProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> FeedEntry<UsageOptions> {
        FeedEntry(date: Date(), feed: WidgetLoader.sample, options: UsageOptions())
    }

    func snapshot(for configuration: UsageConfigIntent, in context: Context) async -> FeedEntry<UsageOptions> {
        await WidgetLoader.snapshot(UsageOptions(configuration), preview: context.isPreview)
    }

    func timeline(for configuration: UsageConfigIntent, in context: Context) async -> Timeline<FeedEntry<UsageOptions>> {
        await WidgetLoader.timeline(UsageOptions(configuration))
    }
}

struct RingProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> FeedEntry<UsageOptions> {
        var o = UsageOptions()
        o.quota = .both
        o.style = .ring
        return FeedEntry(date: Date(), feed: WidgetLoader.sample, options: o)
    }

    func snapshot(for configuration: RingConfigIntent, in context: Context) async -> FeedEntry<UsageOptions> {
        await WidgetLoader.snapshot(UsageOptions(configuration), preview: context.isPreview)
    }

    func timeline(for configuration: RingConfigIntent, in context: Context) async -> Timeline<FeedEntry<UsageOptions>> {
        await WidgetLoader.timeline(UsageOptions(configuration))
    }
}

struct BluetoothProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> FeedEntry<UsageOptions> {
        FeedEntry(date: Date(), feed: WidgetLoader.sample, options: UsageOptions())
    }

    func snapshot(for configuration: BluetoothConfigIntent, in context: Context) async -> FeedEntry<UsageOptions> {
        await WidgetLoader.snapshot(UsageOptions(configuration), preview: context.isPreview)
    }

    func timeline(for configuration: BluetoothConfigIntent, in context: Context) async -> Timeline<FeedEntry<UsageOptions>> {
        await WidgetLoader.timeline(UsageOptions(configuration))
    }
}

// MARK: - Choosing what to show

extension AISlice {
    /// What's left for the chosen quota (nil when the AI has no data).
    func remaining(_ q: QuotaKind, at now: Date) -> Double? {
        guard agent.ok else { return nil }
        let s = agent.shortWindow?.left(at: now)
        let l = agent.longWindow?.left(at: now)
        switch q {
        case .fiveHour: return remaining(at: now)
        case .weekly: return l ?? s
        case .both: return [s, l].compactMap { $0 }.min()
        }
    }

    /// The window behind the big number for the chosen quota.
    func window(_ q: QuotaKind) -> UsageWindow? {
        switch q {
        case .weekly: return agent.longWindow ?? agent.shortWindow
        case .fiveHour, .both: return agent.primaryWindow
        }
    }
}

extension UsageOptions {
    /// The slices in the order the widget shows them: the chosen one first, then by what's
    /// left (fewest first for 最少剩餘 and 自訂, most first for 最多剩餘).
    func ordered(_ state: CloudState, now: Date) -> [AISlice] {
        let all = state.slices(onlyDevice: deviceId)
        let withData = all.filter { $0.agent.ok }
        let pool = withData.isEmpty ? all : withData
        let sorted = pool.sorted {
            let a = $0.remaining(quota, at: now), b = $1.remaining(quota, at: now)
            if mode == .highest { return (a ?? -1) > (b ?? -1) }
            return (a ?? 101) < (b ?? 101)
        }
        guard mode == .custom, let aiId else { return sorted }
        if let pick = Self.match(aiId, in: all) {
            return [pick] + sorted.filter { $0.id != pick.id }
        }
        return sorted
    }

    /// The chosen AI: the exact one, else the same AI and model group on another account.
    static func match(_ id: String, in slices: [AISlice]) -> AISlice? {
        if let exact = slices.first(where: { $0.id == id }) { return exact }
        let parts = id.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 3 else { return nil }
        return slices.first { $0.agent.agent == parts[0] && ($0.group ?? "") == parts[2] }
    }

    /// The label above the number: 最少剩餘 / 最多剩餘 / 自訂.
    var modeLabel: String {
        switch mode {
        case .lowest: return String(localized: "最少剩餘")
        case .highest: return String(localized: "最多剩餘")
        case .custom: return String(localized: "自訂")
        }
    }
}
