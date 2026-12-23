import SwiftUI
import WidgetKit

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
