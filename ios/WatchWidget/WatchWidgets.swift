import SwiftUI
import WidgetKit

@main
struct DWBarWatchWidgets: WidgetBundle {
    var body: some Widget {
        WatchBothWidget()
        WatchBatteryWidget()
        WatchAIWidget()
    }
}

/// What is pinned (nil = pick by itself).
struct WatchOptions: Sendable {
    var pinned: String?
}

typealias WatchEntry = FeedEntry<WatchOptions>

enum WatchTimeline {
    static func placeholder() -> WatchEntry {
        WatchEntry(date: Date(), feed: WidgetLoader.sample, options: WatchOptions())
    }

    static func snapshot(_ pinned: String?, preview: Bool) async -> WatchEntry {
        await WidgetLoader.snapshot(WatchOptions(pinned: pinned), preview: preview)
    }

    static func timeline(_ pinned: String?) async -> Timeline<WatchEntry> {
        let t = await WidgetLoader.timeline(WatchOptions(pinned: pinned))
        // Something is about to run out: worth the top of the Smart Stack.
        let entries = t.entries.map { e in
            var e = e
            let batteries = e.feed.state?.watchBatteries(thisId: CloudStore.shared.deviceId, now: e.date) ?? []
            let low = batteries.contains { $0.level == .crit && !$0.charging }
                || (e.feed.state?.watchAIs(now: e.date).contains { ($0.remaining(at: e.date) ?? 100) < 20 } ?? false)
            e.relevance = TimelineEntryRelevance(score: low ? 80 : 10)
            return e
        }
        return Timeline(entries: entries, policy: t.policy)
    }
}

struct WatchBatteryProvider: AppIntentTimelineProvider {
    private func pin(_ i: WatchBatteryIntent) -> String? { i.device?.id == WatchBatteryEntity.autoId ? nil : i.device?.id }
    func placeholder(in context: Context) -> WatchEntry { WatchTimeline.placeholder() }
    func snapshot(for i: WatchBatteryIntent, in context: Context) async -> WatchEntry {
        await WatchTimeline.snapshot(pin(i), preview: context.isPreview)
    }
    func timeline(for i: WatchBatteryIntent, in context: Context) async -> Timeline<WatchEntry> {
        await WatchTimeline.timeline(pin(i))
    }
    /// The ready-made choices in the watch face editor.
    func recommendations() -> [AppIntentRecommendation<WatchBatteryIntent>] {
        WatchBatteryQuery.all().map { AppIntentRecommendation(intent: WatchBatteryIntent($0), description: Text(verbatim: $0.name)) }
    }
}

struct WatchAIProvider: AppIntentTimelineProvider {
    private func pin(_ i: WatchAIIntent) -> String? { i.ai?.id == WatchAIEntity.autoId ? nil : i.ai?.id }
    func placeholder(in context: Context) -> WatchEntry { WatchTimeline.placeholder() }
    func snapshot(for i: WatchAIIntent, in context: Context) async -> WatchEntry {
        await WatchTimeline.snapshot(pin(i), preview: context.isPreview)
    }
    func timeline(for i: WatchAIIntent, in context: Context) async -> Timeline<WatchEntry> {
        await WatchTimeline.timeline(pin(i))
    }
    func recommendations() -> [AppIntentRecommendation<WatchAIIntent>] {
        WatchAIQuery.all().map { AppIntentRecommendation(intent: WatchAIIntent($0), description: Text(verbatim: $0.name)) }
    }
}

struct WatchBothProvider: TimelineProvider {
    func placeholder(in context: Context) -> WatchEntry { WatchTimeline.placeholder() }
    func getSnapshot(in context: Context, completion: @escaping @Sendable (WatchEntry) -> Void) {
        let preview = context.isPreview
        Task { completion(await WatchTimeline.snapshot(nil, preview: preview)) }
    }
    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<WatchEntry>) -> Void) {
        Task { completion(await WatchTimeline.timeline(nil)) }
    }
}

// MARK: - 電量

struct WatchBatteryWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "DWWatchBattery", intent: WatchBatteryIntent.self, provider: WatchBatteryProvider()) { entry in
            WatchBatteryEntryView(entry: entry)
                .widgetURL(WatchPage.battery.url)
                .containerBackground(Palette.widgetBg, for: .widget)
        }
        .configurationDisplayName("電量")
        .description("手錶、手機、電腦和藍牙裝置的電量，點一下打開電量頁。")
        .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryRectangular, .accessoryInline])
    }
}

struct WatchBatteryEntryView: View {
    var entry: WatchEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        let all = entry.feed.state?.watchBatteries(thisId: CloudStore.shared.deviceId, now: entry.date) ?? []
        let pinned = entry.options.pinned.map { id in
            all.first { $0.id == id } ?? WatchBattery(id: id, name: String(localized: "已移除的裝置"), symbol: "questionmark")
        }
        if let one = pinned ?? all.lowestFirst.first {
            switch family {
            case .accessoryRectangular:
                if pinned != nil { BatteryWideFace(battery: one) } else { BatteryRowFace(batteries: all.filter { $0.percent != nil }) }
            case .accessoryCorner:
                CornerFace(value: one.percent.map(Double.init), color: one.color, name: one.name) {
                    Image(systemName: one.symbol).font(.system(size: 20, weight: .semibold))
                }
            case .accessoryInline:
                Label {
                    Text(verbatim: "\(one.name) \(one.percent.map { "\($0)%" } ?? "–")")
                } icon: {
                    Image(systemName: one.symbol)
                }
            default:
                BatteryCircleFace(battery: one)
            }
        } else {
            EmptyFace(feed: entry.feed)
        }
    }
}

// MARK: - AI 用量

struct WatchAIWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "DWWatchAI", intent: WatchAIIntent.self, provider: WatchAIProvider()) { entry in
            WatchAIEntryView(entry: entry)
                .widgetURL(WatchPage.ai.url)
                .containerBackground(Palette.widgetBg, for: .widget)
        }
        .configurationDisplayName("AI 用量")
        .description("AI 還剩多少額度，點一下打開 AI 頁。")
        .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryRectangular, .accessoryInline])
    }
}

struct WatchAIEntryView: View {
    var entry: WatchEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        let state = entry.feed.state
        let pinned = entry.options.pinned.flatMap { id in state?.slices().first { $0.id == id } }
        if let one = pinned ?? state?.watchAIs(now: entry.date).first {
            let g = Gauge(one.agent, now: entry.date)
            switch family {
            case .accessoryRectangular:
                AIWideFace(slice: one, now: entry.date)
            case .accessoryCorner:
                CornerFace(value: g.effective, color: Palette.color(g.level), name: one.groupShort ?? one.name) {
                    AgentLogo(agent: one.agent.agent).frame(width: 26, height: 26)
                }
            case .accessoryInline:
                Text(verbatim: "\(one.groupShort ?? one.name) \(g.effective.map { "\(Int($0.rounded()))%" } ?? "–")")
            default:
                AICircleFace(slice: one, now: entry.date)
            }
        } else {
            EmptyFace(feed: entry.feed)
        }
    }
}

// MARK: - 電量＋AI

struct WatchBothWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "DWWatchBoth", provider: WatchBothProvider()) { entry in
            WatchBothEntryView(entry: entry)
                .widgetURL(WatchPage.overview.url)
                .containerBackground(Palette.widgetBg, for: .widget)
        }
        .configurationDisplayName("電量＋AI")
        .description("一眼看完電量和最快用完的 AI，點一下打開總覽。")
        .supportedFamilies([.accessoryRectangular])
    }
}

struct WatchBothEntryView: View {
    var entry: WatchEntry

    var body: some View {
        if let state = entry.feed.state {
            BothFace(batteries: state.watchBatteries(thisId: CloudStore.shared.deviceId, now: entry.date).filter { $0.percent != nil },
                     ais: state.watchTopAIs(now: entry.date), now: entry.date)
        } else {
            EmptyFace(feed: entry.feed)
        }
    }
}

// MARK: - Shared pieces

/// A corner of the face: the symbol, and along the bezel the number with a curved gauge.
struct CornerFace<Icon: View>: View {
    var value: Double?
    var color: Color
    var name: String
    @ViewBuilder var icon: () -> Icon

    var body: some View {
        ZStack {
            AccessoryWidgetBackground()
            icon()
        }
        .widgetLabel {
            SwiftUI.Gauge(value: max(0, min(100, value ?? 0)), in: 0...100) {
                Text(verbatim: name)
            } currentValueLabel: {
                Text(verbatim: value.map { "\(Int($0.rounded()))%" } ?? "–")
            } minimumValueLabel: {
                Text(verbatim: value.map { "\(Int($0.rounded()))%" } ?? "–").foregroundStyle(color)
            } maximumValueLabel: {
                Text(verbatim: "")
            }
            .gaugeStyle(.accessoryLinearCapacity)
            .tint(color)
        }
        .accessibilityLabel(Text(verbatim: "\(name) \(value.map { "\(Int($0.rounded()))%" } ?? "–")"))
    }
}

struct EmptyFace: View {
    var feed: WidgetFeed
    @Environment(\.widgetFamily) private var family

    var body: some View {
        if family == .accessoryInline {
            Text(verbatim: "DW Bar")
        } else if case .signedOut = feed {
            FaceMessage(wide: family == .accessoryRectangular, text: "點一下連接 iPhone 上的 DW Bar")
        } else {
            FaceMessage(wide: family == .accessoryRectangular, text: "還沒有資料")
        }
    }
}
