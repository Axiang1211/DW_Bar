import SwiftUI
import WidgetKit

// MARK: - Widgets

struct DWBarUsageWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "DWBarUsage", intent: UsageConfigIntent.self, provider: UsageProvider()) { entry in
            UsageWidgetView(entry: entry)
        }
        .configurationDisplayName("AI 用量")
        .description("最少剩餘、最多剩餘或自訂的 AI，5 小時與每週額度。長按可以編輯小工具。")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge,
                            .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct DWBarRingWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "DWBarRing", intent: RingConfigIntent.self, provider: RingProvider()) { entry in
            RingWidgetView(entry: entry)
        }
        .configurationDisplayName("雙圓環")
        .description("外圈 5 小時、內圈每週，中間是 AI 的圖示。")
        .supportedFamilies([.systemSmall])
    }
}

struct DWBarBluetoothWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "DWBarBluetooth", intent: BluetoothConfigIntent.self, provider: BluetoothProvider()) { entry in
            BluetoothWidgetView(entry: entry)
        }
        .configurationDisplayName("藍牙裝置")
        .description("電腦、iPhone 和 iPad 連接的藍牙裝置電量。")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

@main
struct DWBarWidgets: WidgetBundle {
    var body: some Widget {
        DWBarUsageWidget()
        DWBarRingWidget()
        DWBarBluetoothWidget()
        // A bundle's builder takes at most 10 widgets, so the 小工具 come as a bundle of their own.
        DWBarToolWidgets().body
    }
}

struct DWBarToolWidgets: WidgetBundle {
    var body: some Widget {
        DWBarCountdownWidget()
        DWBarMixWidget()
        DWBarCodeWidget()
        DWBarClockWidget()
        DWBarPomodoroWidget()
        DWBarProgressWidget()
        DWBarBoardWidget()
    }
}

/// The widget's panel: solid night in dark, white in light (follows the system appearance).
struct WidgetBackground: View {
    var body: some View {
        Palette.widgetBg
    }
}

// MARK: - States without data

/// Signed out, waiting, or an error, for any family.
struct WidgetStatusView: View {
    enum Kind { case signedOut, waiting, empty }
    var kind: Kind
    var message: String?
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: symbol)
                    .font(.system(size: 20, weight: .semibold))
                    .widgetAccentable()
            }
        case .accessoryInline:
            Label {
                Text(verbatim: shortText)
            } icon: {
                Image(systemName: symbol)
            }
        case .accessoryRectangular:
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 18, weight: .semibold))
                    .widgetAccentable()
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: "DW Bar").font(.headline).lineLimit(1)
                    Text(verbatim: shortText)
                        .font(.caption)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                }
                Spacer(minLength: 0)
            }
        default:
            VStack(spacing: 8) {
                LogoPlate(size: 34)
                Text(verbatim: longText)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Palette.text)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.8)
                if let message, kind != .signedOut {
                    Text(verbatim: message)
                        .font(.caption2)
                        .foregroundStyle(Palette.muted)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var symbol: String {
        switch kind {
        case .signedOut: return "person.crop.circle.badge.exclamationmark"
        case .waiting: return "hourglass"
        case .empty: return "laptopcomputer.slash"
        }
    }

    private var shortText: String {
        switch kind {
        case .signedOut: return String(localized: "打開 App 登入")
        case .waiting: return String(localized: "等待同步…")
        case .empty: return String(localized: "沒有資料")
        }
    }

    private var longText: String {
        switch kind {
        case .signedOut: return String(localized: "打開 DW Bar App 登入，就會顯示你的用量")
        case .waiting: return String(localized: "等待同步…")
        case .empty: return String(localized: "還沒有電腦回報用量")
        }
    }
}

// MARK: - Shared pieces

/// When the shown quota comes back: a live countdown or the clock time.
struct ResetLabel: View {
    var window: UsageWindow?
    var now: Date
    var style: ResetStyle
    var alignment: TextAlignment = .leading

    var body: some View {
        if let w = window {
            if w.hasReset(at: now) {
                Text("已重置")
            } else if let r = w.resetDate {
                switch style {
                case .countdown:
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 8, weight: .bold))
                            .accessibilityLabel(Text("恢復"))
                        CountdownText(until: r, didReset: false, now: now, alignment: alignment)
                    }
                case .clock:
                    Text(verbatim: String(format: String(localized: "%@ 恢復"), Names.clock(r, now: now)))
                }
            } else if w.left(at: now) >= 99.5 {
                Text("未開始計時")
            } else {
                Text(verbatim: " ")
            }
        } else {
            Text(verbatim: " ")
        }
    }
}

/// "82%" sized for widgets: shrinks instead of being cut ("10…").
struct WidgetPercent: View {
    var value: Double?
    var size: CGFloat
    var color: Color
    /// Shown instead of "–" when there is no percentage (an AI with a balance).
    var instead: String? = nil

    var body: some View {
        Text(verbatim: value.map { "\(Int($0.rounded()))%" } ?? instead ?? "–")
            .font(.system(size: size, weight: .heavy, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(value == nil ? (instead == nil ? Palette.muted : Palette.text) : color)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
    }
}

extension AISlice {
    /// "Claude/GPT · 5 小時" or "5 小時".
    func caption(_ q: QuotaKind) -> String {
        if agent.balanceText != nil { return String(localized: "API 餘額") }
        let w = window(q)?.displayName ?? ""
        if let g = groupShort { return w.isEmpty ? g : "\(g) · \(w)" }
        return w
    }

    /// The colour of the number for the chosen quota.
    func color(_ q: QuotaKind, at now: Date) -> Color {
        let g = Gauge(agent, now: now)
        if q == .fiveHour && g.blocked { return Palette.off }
        return Palette.color(Level(remaining: remaining(q, at: now)))
    }

    /// The widget's short name: "Antigravity" plus its group when there is one.
    var widgetName: String {
        groupShort.map { "\(name) \($0)" } ?? name
    }
}

// MARK: - AI 用量

struct UsageWidgetView: View {
    var entry: FeedEntry<UsageOptions>
    @Environment(\.widgetFamily) private var family

    var body: some View {
        content
            .containerBackground(for: .widget) { WidgetBackground() }
    }

    @ViewBuilder
    private var content: some View {
        switch entry.feed {
        case .signedOut:
            WidgetStatusView(kind: .signedOut)
        case .waiting(let message):
            WidgetStatusView(kind: .waiting, message: message)
        case .ready(let state, _, _, _):
            let slices = entry.options.ordered(state, now: entry.date)
            if let first = slices.first {
                layout(first: first, slices: slices, state: state)
            } else {
                WidgetStatusView(kind: .empty)
            }
        }
    }

    @ViewBuilder
    private func layout(first: AISlice, slices: [AISlice], state: CloudState) -> some View {
        let o = entry.options
        let now = entry.date
        switch family {
        case .systemSmall:
            switch o.style {
            case .number: SmallNumberView(slice: first, options: o, now: now)
            case .ring: SmallRingView(slice: first, options: o, now: now)
            case .bar: BarListView(slices: Array(slices.prefix(3)), options: o, now: now, compact: true)
            }
        case .systemMedium:
            switch o.style {
            case .number:
                HStack(spacing: 14) {
                    SmallNumberView(slice: first, options: o, now: now)
                    Rectangle().fill(Palette.border).frame(width: 1)
                    CompactList(slices: Array(slices.dropFirst().prefix(4)), options: o, now: now)
                }
            case .ring: RingRowView(slices: Array(slices.prefix(4)), options: o, now: now)
            case .bar:
                VStack(alignment: .leading, spacing: 8) {
                    WidgetHeader(title: String(localized: "AI 用量"), trailing: o.deviceName(in: state))
                    BarListView(slices: Array(slices.prefix(4)), options: o, now: now, compact: false)
                }
            }
        case .systemLarge:
            VStack(alignment: .leading, spacing: 10) {
                WidgetHeader(title: String(localized: "AI 用量"), trailing: o.deviceName(in: state))
                switch o.style {
                case .ring:
                    RingGridView(slices: Array(slices.prefix(6)), options: o, now: now)
                default:
                    LargeHero(slice: first, options: o, now: now)
                    Rectangle().fill(Palette.border).frame(height: 1)
                    LargeList(slices: Array(slices.dropFirst().prefix(5)), options: o, now: now)
                }
                Spacer(minLength: 0)
            }
        case .accessoryCircular:
            CircularView(slice: first, options: o, now: now)
        case .accessoryRectangular:
            RectangularView(slices: Array(slices.prefix(3)), options: o, now: now)
        case .accessoryInline:
            InlineView(slice: first, options: o, now: now)
        default:
            SmallNumberView(slice: first, options: o, now: now)
        }
    }
}

/// "AI 用量 ····· 所有電腦"
struct WidgetHeader: View {
    var title: String
    var trailing: String

    var body: some View {
        HStack(spacing: 6) {
            LogoPlate(size: 16)
            Text(verbatim: title)
                .font(.system(size: 13, weight: .heavy))
                .foregroundStyle(Palette.text)
                .lineLimit(1)
            Spacer(minLength: 4)
            Text(verbatim: trailing)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Palette.muted)
                .lineLimit(1)
        }
    }
}

/// Small, 數字: the label, the AI, a big number, its window, the bar and the reset.
struct SmallNumberView: View {
    var slice: AISlice
    var options: UsageOptions
    var now: Date

    var body: some View {
        let q = options.quota
        let value = slice.remaining(q, at: now)
        let color = slice.color(q, at: now)
        VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: options.modeLabel)
                .font(.system(size: 11, weight: .heavy))
                .foregroundStyle(Palette.accentText)
                .lineLimit(1)
            HStack(spacing: 6) {
                AgentLogo(agent: slice.agent.agent)
                    .frame(width: 18, height: 18)
                Text(verbatim: slice.name)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Palette.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            BigPercent(value: value, size: 38, color: color, instead: slice.agent.balanceText)
            Text(verbatim: slice.caption(q))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Palette.secondaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 0)
            // A balance has no "how full": an empty bar would read as used up.
            if slice.agent.balanceText == nil {
                QuotaBar(value: value, color: color, height: 8)
            }
            if q == .both, let w = slice.agent.weeklyWindow {
                WeeklyBar(value: w.left(at: now), height: 4)
            }
            ResetLabel(window: slice.window(q), now: now, style: options.reset)
                .font(.system(size: 10, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(Palette.muted)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// Small, 圓環: the AI's rings with its icon in the middle and the number under them.
struct SmallRingView: View {
    var slice: AISlice
    var options: UsageOptions
    var now: Date

    var body: some View {
        let q = options.quota
        VStack(spacing: 4) {
            HStack(spacing: 4) {
                Text(verbatim: slice.widgetName)
                    .font(.system(size: 13, weight: .heavy))
                    .foregroundStyle(Palette.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 2)
                Text(verbatim: options.modeLabel)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Palette.accentText)
                    .lineLimit(1)
            }
            QuotaRing(slice: slice, quota: q, now: now)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            WidgetPercent(value: slice.remaining(q == .both ? .fiveHour : q, at: now), size: 18,
                          color: slice.color(q == .both ? .fiveHour : q, at: now), instead: slice.agent.balanceText)
        }
    }
}

/// The rings for a quota choice: both windows (two rings), or one window (one ring), with the
/// AI's icon in the middle.
struct QuotaRing: View {
    var slice: AISlice
    var quota: QuotaKind
    var now: Date

    var body: some View {
        if quota == .both {
            DualRing(agent: slice.agent, now: now)
        } else {
            PercentRing(value: slice.remaining(quota, at: now), color: quota == .weekly ? Palette.weekly : slice.color(quota, at: now), thickness: 0.11) {
                AgentLogo(agent: slice.agent.agent)
                    .padding(14)
            }
        }
    }
}

/// Rows of AIs with a bar each (small and medium 額度條).
struct BarListView: View {
    var slices: [AISlice]
    var options: UsageOptions
    var now: Date
    var compact: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 7 : 8) {
            if compact {
                Text(verbatim: options.modeLabel)
                    .font(.system(size: 11, weight: .heavy))
                    .foregroundStyle(Palette.accentText)
            }
            ForEach(slices) { s in
                if compact {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 4) {
                            AgentLogo(agent: s.agent.agent).frame(width: 13, height: 13)
                            Text(verbatim: s.widgetName)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Palette.text)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                            Spacer(minLength: 2)
                            WidgetPercent(value: s.remaining(options.quota, at: now), size: 12, color: s.color(options.quota, at: now), instead: s.agent.balanceText)
                                .fixedSize()
                        }
                        if s.agent.balanceText == nil {
                            QuotaBar(value: s.remaining(options.quota, at: now), color: s.color(options.quota, at: now), height: 6)
                        }
                    }
                } else {
                    MediumBarRow(slice: s, options: options, now: now)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// Medium row: icon and name, the bar, the number (room for "100%") and the reset.
struct MediumBarRow: View {
    var slice: AISlice
    var options: UsageOptions
    var now: Date

    var body: some View {
        let q = options.quota
        let value = slice.remaining(q, at: now)
        let color = slice.color(q, at: now)
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                AgentLogo(agent: slice.agent.agent).frame(width: 14, height: 14)
                Text(verbatim: slice.widgetName)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Palette.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .frame(width: 92, alignment: .leading)
            VStack(spacing: 2) {
                if slice.agent.balanceText != nil {
                    Text("API 餘額")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Palette.muted)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    QuotaBar(value: value, color: color, height: 8)
                }
                if q == .both, let w = slice.agent.weeklyWindow {
                    WeeklyBar(value: w.left(at: now), height: 3)
                }
            }
            WidgetPercent(value: value, size: 13, color: color, instead: slice.agent.balanceText)
                .frame(width: slice.agent.balanceText == nil ? 44 : 72, alignment: .trailing)
            ResetLabel(window: slice.window(q), now: now, style: options.reset, alignment: .trailing)
                .font(.system(size: 10, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(Palette.muted)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: slice.agent.balanceText == nil ? 54 : 26, alignment: .trailing)
        }
    }
}

/// Medium 數字's right side: the next AIs as name and number.
struct CompactList: View {
    var slices: [AISlice]
    var options: UsageOptions
    var now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(slices) { s in
                HStack(spacing: 6) {
                    AgentLogo(agent: s.agent.agent).frame(width: 16, height: 16)
                    Text(verbatim: s.widgetName)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Palette.text)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Spacer(minLength: 4)
                    WidgetPercent(value: s.remaining(options.quota, at: now), size: 14, color: s.color(options.quota, at: now), instead: s.agent.balanceText)
                        .fixedSize()
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// Medium 圓環: up to four AIs side by side.
struct RingRowView: View {
    var slices: [AISlice]
    var options: UsageOptions
    var now: Date

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            ForEach(slices) { s in
                RingCell(slice: s, options: options, now: now)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Large 圓環: up to six AIs, three to a row.
struct RingGridView: View {
    var slices: [AISlice]
    var options: UsageOptions
    var now: Date

    var body: some View {
        let rows = stride(from: 0, to: slices.count, by: 3).map { Array(slices[$0..<min($0 + 3, slices.count)]) }
        VStack(spacing: 14) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(alignment: .top, spacing: 12) {
                    ForEach(row) { s in RingCell(slice: s, options: options, now: now) }
                    ForEach(0..<(3 - row.count), id: \.self) { _ in Color.clear.frame(maxWidth: .infinity) }
                }
            }
        }
    }
}

struct RingCell: View {
    var slice: AISlice
    var options: UsageOptions
    var now: Date

    var body: some View {
        let shown: QuotaKind = options.quota == .both ? .fiveHour : options.quota
        VStack(spacing: 4) {
            QuotaRing(slice: slice, quota: options.quota, now: now)
                .frame(maxWidth: 70)
            WidgetPercent(value: slice.remaining(shown, at: now), size: 14, color: slice.color(shown, at: now), instead: slice.agent.balanceText)
            Text(verbatim: slice.widgetName)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Palette.secondaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
    }
}

/// Large: the chosen AI with every window it has.
struct LargeHero: View {
    var slice: AISlice
    var options: UsageOptions
    var now: Date

    var body: some View {
        let q = options.quota
        let value = slice.remaining(q, at: now)
        let color = slice.color(q, at: now)
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 10) {
                AgentLogo(agent: slice.agent.agent).frame(width: 34, height: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: options.modeLabel)
                        .font(.system(size: 11, weight: .heavy))
                        .foregroundStyle(Palette.accentText)
                    Text(verbatim: slice.name)
                        .font(.system(size: 16, weight: .heavy))
                        .foregroundStyle(Palette.text)
                        .lineLimit(1)
                    Text(verbatim: slice.caption(q))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Palette.secondaryText)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                BigPercent(value: value, size: 36, color: color, instead: slice.agent.balanceText)
                    .fixedSize()
            }
            if slice.agent.balanceText == nil {
                QuotaBar(value: value, color: color, height: 10)
            }
            HStack {
                ResetLabel(window: slice.window(q), now: now, style: options.reset)
                Spacer(minLength: 4)
                if let w = slice.agent.weeklyWindow, q != .weekly {
                    Text(verbatim: "\(w.displayName) \(Int(w.left(at: now).rounded()))%")
                }
            }
            .font(.system(size: 11, weight: .medium))
            .monospacedDigit()
            .foregroundStyle(Palette.muted)
            .lineLimit(1)
        }
    }
}

/// Large: the other AIs, each with its bars.
struct LargeList: View {
    var slices: [AISlice]
    var options: UsageOptions
    var now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(slices) { s in
                MediumBarRow(slice: s, options: options, now: now)
            }
        }
    }
}

/// Lock Screen circle: the ring and the number.
struct CircularView: View {
    var slice: AISlice
    var options: UsageOptions
    var now: Date

    var body: some View {
        let q = options.quota == .both ? QuotaKind.fiveHour : options.quota
        let value = slice.remaining(q, at: now)
        ZStack {
            AccessoryWidgetBackground()
            if options.style == .ring || options.quota == .both {
                DWRing(agent: slice.agent, now: now, showLogo: false).padding(2)
            } else {
                PercentRing(value: value, color: .white, thickness: 0.1) { EmptyView() }
                    .padding(2)
            }
            VStack(spacing: -2) {
                Text(verbatim: value.map { "\(Int($0.rounded()))" } ?? slice.agent.balanceText ?? "–")
                    .font(.system(size: slice.agent.balanceText == nil ? 16 : 11, weight: .heavy, design: .rounded))
                    .monospacedDigit()
                    .minimumScaleFactor(0.6)
                Text(verbatim: String(slice.agent.name.prefix(3)))
                    .font(.system(size: 8, weight: .semibold))
                    .lineLimit(1)
            }
        }
        .widgetAccentable()
    }
}

/// Lock Screen rectangle: one AI with its bar and reset, or a few as rows (額度條).
struct RectangularView: View {
    var slices: [AISlice]
    var options: UsageOptions
    var now: Date

    var body: some View {
        let q = options.quota
        if options.style == .bar, slices.count > 1 {
            VStack(alignment: .leading, spacing: 3) {
                ForEach(slices) { s in
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 4) {
                            Text(verbatim: s.widgetName)
                                .font(.system(size: 11, weight: .semibold))
                                .lineLimit(1)
                            Spacer(minLength: 2)
                            Text(verbatim: s.remaining(q, at: now).map { "\(Int($0.rounded()))%" } ?? s.agent.balanceText ?? "–")
                                .font(.system(size: 11, weight: .heavy, design: .rounded))
                                .monospacedDigit()
                                .fixedSize()
                        }
                        if s.agent.balanceText == nil {
                            QuotaBar(value: s.remaining(q, at: now), color: .white, height: 4)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else if let s = slices.first {
            HStack(spacing: 8) {
                if options.style == .ring {
                    DWRing(agent: s.agent, now: now, showLogo: false)
                        .frame(width: 40, height: 40)
                }
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 4) {
                        Text(verbatim: s.widgetName)
                            .font(.system(size: 13, weight: .bold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        Spacer(minLength: 2)
                        Text(verbatim: s.remaining(q, at: now).map { "\(Int($0.rounded()))%" } ?? s.agent.balanceText ?? "–")
                            .font(.system(size: 15, weight: .heavy, design: .rounded))
                            .monospacedDigit()
                            .fixedSize()
                            .widgetAccentable()
                    }
                    if s.agent.balanceText == nil {
                        QuotaBar(value: s.remaining(q, at: now), color: .white, height: 6)
                    }
                    ResetLabel(window: s.window(q), now: now, style: options.reset)
                        .font(.system(size: 11, weight: .medium))
                        .monospacedDigit()
                        .lineLimit(1)
                        .opacity(0.8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}

/// Lock Screen line: "Claude 82% · 15:40 恢復".
struct InlineView: View {
    var slice: AISlice
    var options: UsageOptions
    var now: Date

    var body: some View {
        let q = options.quota
        let pct = slice.remaining(q, at: now).map { "\(Int($0.rounded()))%" } ?? slice.agent.balanceText ?? "–"
        var text = "\(slice.widgetName) \(pct)"
        if let w = slice.window(q), let r = w.upcomingReset(at: now) {
            text += " · " + String(format: String(localized: "%@ 恢復"), Names.clock(r, now: now))
        }
        return Label {
            Text(verbatim: text)
        } icon: {
            Image(systemName: "gauge.with.dots.needle.33percent")
        }
    }
}

// MARK: - 雙圓環

struct RingWidgetView: View {
    var entry: FeedEntry<UsageOptions>

    var body: some View {
        Group {
            switch entry.feed {
            case .signedOut:
                WidgetStatusView(kind: .signedOut)
            case .waiting(let message):
                WidgetStatusView(kind: .waiting, message: message)
            case .ready(let state, _, _, _):
                if let s = entry.options.ordered(state, now: entry.date).first {
                    DualRingSmall(slice: s, options: entry.options, now: entry.date)
                } else {
                    WidgetStatusView(kind: .empty)
                }
            }
        }
        .containerBackground(for: .widget) { WidgetBackground() }
    }
}

/// The AI's name and the choice on top, the two rings with its icon in the middle, and
/// what's left of the 5-hour window under them.
struct DualRingSmall: View {
    var slice: AISlice
    var options: UsageOptions
    var now: Date

    var body: some View {
        let g = Gauge(slice.agent, now: now)
        VStack(spacing: 4) {
            HStack(spacing: 4) {
                Text(verbatim: slice.widgetName)
                    .font(.system(size: 13, weight: .heavy))
                    .foregroundStyle(Palette.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 2)
                Text(verbatim: options.modeLabel)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Palette.accentText)
                    .lineLimit(1)
            }
            DualRing(agent: slice.agent, now: now)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            WidgetPercent(value: g.main, size: 18, color: g.blocked ? Palette.muted : Palette.color(g.level), instead: slice.agent.balanceText)
        }
    }
}

// MARK: - 藍牙裝置

struct BluetoothWidgetView: View {
    var entry: FeedEntry<UsageOptions>
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            switch entry.feed {
            case .signedOut:
                WidgetStatusView(kind: .signedOut)
            case .waiting(let message):
                WidgetStatusView(kind: .waiting, message: message)
            case .ready(let state, _, _, _):
                content(state)
            }
        }
        .containerBackground(for: .widget) { WidgetBackground() }
    }

    private var capacity: (columns: Int, rows: Int) {
        switch family {
        case .systemSmall: return (1, 3)
        case .systemLarge: return (2, 6)
        default: return (2, 2)
        }
    }

    @ViewBuilder
    private func content(_ state: CloudState) -> some View {
        // Devices read by an offline computer go last and say 斷線 (their numbers are old).
        let offlineIds = Set(state.devices.filter { !$0.isOnline(at: entry.date) }.map(\.id))
        let all = state.bluetooth(onlyDevice: entry.options.deviceId)
        let items = all.filter { !offlineIds.contains($0.sourceId) } + all.filter { offlineIds.contains($0.sourceId) }
        let cap = capacity
        let shown = Array(items.prefix(cap.columns * cap.rows))
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text("藍牙裝置")
                    .font(.system(size: 13, weight: .heavy))
                    .foregroundStyle(Palette.text)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if family != .systemSmall {
                    Text(verbatim: entry.options.deviceName(in: state))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Palette.muted)
                        .lineLimit(1)
                }
            }
            if shown.isEmpty {
                Spacer(minLength: 0)
                Text("沒有藍牙裝置")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Palette.muted)
                    .frame(maxWidth: .infinity)
                Spacer(minLength: 0)
            } else {
                let rows = stride(from: 0, to: shown.count, by: cap.columns).map {
                    Array(shown[$0..<min($0 + cap.columns, shown.count)])
                }
                VStack(alignment: .leading, spacing: family == .systemLarge ? 12 : 10) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        HStack(spacing: 10) {
                            ForEach(row) { item in
                                BluetoothCell(item: item, compact: family == .systemSmall, offline: offlineIds.contains(item.sourceId))
                            }
                            if row.count < cap.columns {
                                Color.clear.frame(maxWidth: .infinity)
                            }
                        }
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// A ring with the battery percent in it, the device's name, and the computer that read it.
struct BluetoothCell: View {
    var item: BluetoothItem
    var compact: Bool
    var offline = false

    var body: some View {
        let p = offline ? nil : item.device.percent
        let color = Palette.color(Level(remaining: p.map(Double.init)))
        HStack(spacing: 8) {
            PercentRing(value: p.map(Double.init), color: color, thickness: 0.13) {
                Text(verbatim: offline ? String(localized: "斷線") : (p.map { "\($0)" } ?? "–"))
                    .font(.system(size: compact ? 10 : 11, weight: .heavy, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Palette.text)
                    .minimumScaleFactor(0.6)
            }
            .frame(width: compact ? 30 : 36, height: compact ? 30 : 36)
            .overlay(alignment: .bottomTrailing) {
                if !offline, item.device.charging == true {
                    ChargingBolt(size: compact ? 9 : 10)
                        .padding(2)
                        .background(Circle().fill(Palette.widgetBg))
                        .offset(x: 3, y: 3)
                }
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: item.device.name)
                    .font(.system(size: compact ? 11 : 12, weight: .semibold))
                    .foregroundStyle(Palette.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(verbatim: item.sourceName)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
