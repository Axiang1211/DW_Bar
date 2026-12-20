import SwiftUI
import WidgetKit

// MARK: - Timeline

struct UsageEntry: TimelineEntry {
    let date: Date
    let snapshot: SyncSnapshot?
    let paired: Bool
    let error: String?
}

struct UsageProvider: TimelineProvider {
    func placeholder(in context: Context) -> UsageEntry {
        UsageEntry(date: .now, snapshot: .demo, paired: true, error: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (UsageEntry) -> Void) {
        let store = SyncStore.shared
        let paired = store.pairing != nil
        // The widget gallery shows sample numbers until a computer is paired; once paired,
        // only real data (or the waiting state when nothing has arrived yet).
        if context.isPreview && !paired {
            completion(placeholder(in: context))
            return
        }
        completion(UsageEntry(date: .now, snapshot: store.cached, paired: paired, error: nil))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<UsageEntry>) -> Void) {
        Task {
            let store = SyncStore.shared
            let paired = store.pairing != nil
            var snapshot = store.cached
            var message: String?
            if paired {
                do {
                    snapshot = try await store.fetch()
                } catch {
                    message = error.localizedDescription
                }
            }
            let now = Date()
            let entries = Self.entryDates(from: now, snapshot: snapshot).map {
                UsageEntry(date: $0, snapshot: snapshot, paired: paired, error: message)
            }
            // Ask again in 30 minutes (≈48 refreshes a day, inside WidgetKit's budget). The
            // entries run for hours, so the widget stays right even if WidgetKit waits longer.
            completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(30 * 60))))

            // Missing icons only, with a short timeout, after the timeline is handed over.
            // They show from the next refresh on; the app downloads the rest.
            if let agents = snapshot?.agents.map(\.agent), !agents.isEmpty {
                await LogoStore.shared.prefetch(agents, refreshOld: false, timeout: 5)
            }
        }
    }

    /// When the widget needs redrawing: every 10 minutes for the next 6 hours, plus the exact
    /// moments a window resets, a countdown drops under a day (it turns into a live timer),
    /// and the computer counts as offline.
    static func entryDates(from now: Date, snapshot: SyncSnapshot?) -> [Date] {
        let horizon = now.addingTimeInterval(6 * 3600)
        var dates = (0..<36).map { now.addingTimeInterval(Double($0) * 600) }
        if let s = snapshot {
            for a in s.agents {
                for w in a.windows {
                    guard let r = w.resetDate else { continue }
                    dates.append(r)
                    dates.append(r.addingTimeInterval(-24 * 3600))
                }
            }
            dates.append(s.updated.addingTimeInterval(50 * 60 + 1))
        }
        // Exact reset moments are kept even when close to a periodic entry; only real
        // duplicates (under a second apart) are dropped.
        var out: [Date] = []
        for d in dates.filter({ $0 >= now && $0 <= horizon }).sorted() {
            if let last = out.last, d.timeIntervalSince(last) < 1 { continue }
            out.append(d)
        }
        return out
    }
}

// MARK: - Pieces

extension Agent {
    /// The colour of the thick bar: grey while a spent long window blocks the short one.
    func barColor(_ g: Gauge) -> Color {
        g.blocked ? Palette.off : Palette.color(g.level)
    }
}

extension SyncSnapshot {
    /// The AI that runs out first (the one with the least left), else the first one.
    func lowestAgent(at now: Date) -> Agent? {
        let ok = agents.filter(\.ok)
        return ok.min { (Gauge($0, now: now).main ?? 101) < (Gauge($1, now: now).main ?? 101) } ?? agents.first
    }
}

struct NotPairedView: View {
    var body: some View {
        VStack(spacing: 8) {
            Image("DWLogo")
                .resizable()
                .fullColorInWidgets()
                .scaledToFit()
                .frame(width: 38, height: 38)
            Text("打開 DW Bar App 配對電腦")
                .font(.caption.weight(.bold))
                .foregroundStyle(Palette.text)
                .multilineTextAlignment(.center)
        }
    }
}

/// Not paired / waiting / error on the Lock Screen: a symbol in the circle, a short line
/// in the rectangle (the home screen views are far too big there).
struct AccessoryStatusView: View {
    enum Kind { case notPaired, waiting, error }
    var kind: Kind
    var message: String?
    var family: WidgetFamily

    var body: some View {
        if family == .accessoryCircular {
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: symbol)
                    .font(.system(size: 20, weight: .semibold))
                    .widgetAccentable()
            }
        } else {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 18, weight: .semibold))
                    .widgetAccentable()
                VStack(alignment: .leading, spacing: 1) {
                    Text("DW Bar").font(.headline).lineLimit(1)
                    Text(text)
                        .font(.caption)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                }
                Spacer(minLength: 0)
            }
        }
    }

    private var symbol: String {
        switch kind {
        case .notPaired: return "link"
        case .waiting: return "hourglass"
        case .error: return "exclamationmark.triangle"
        }
    }

    private var text: String {
        switch kind {
        case .notPaired: return String(localized: "打開 App 配對電腦")
        case .waiting: return String(localized: "等待電腦同步…")
        case .error: return message ?? String(localized: "沒有資料")
        }
    }
}

/// Small: one AI (the one that runs out first) with a big number and its quota bar.
struct SmallAgentView: View {
    var agent: Agent
    var snapshot: SyncSnapshot
    var now: Date

    var body: some View {
        let g = Gauge(agent, now: now)
        let shown = agent.primaryWindow
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                AgentLogo(agent: agent.agent)
                    .frame(width: 18, height: 18)
                Text(verbatim: agent.name)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Palette.text)
                    .lineLimit(1)
                Spacer(minLength: 0)
                StatusDot(snapshot: snapshot, now: now)
            }
            BigPercent(value: g.main, size: 40, dim: g.blocked)
                .padding(.top, 2)
            Group {
                if agent.ok, let shown {
                    Text(verbatim: String(format: String(localized: "%@剩餘"), shown.displayName))
                } else {
                    Text(verbatim: agent.notice ?? String(localized: "沒有資料"))
                }
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(Palette.muted)
            .lineLimit(1)
            Spacer(minLength: 0)
            QuotaBar(value: agent.ok ? shown?.left(at: now) : nil, color: agent.barColor(g), height: 10)
            if agent.ok {
                CountdownText(until: g.reset, didReset: g.didReset, now: now, alignment: .leading)
                    .font(.system(size: 10, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// Small with no AI at all: the computer's battery.
struct SmallBatteryView: View {
    var battery: SyncSnapshot.Battery
    var snapshot: SyncSnapshot
    var now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Image(systemName: snapshot.device.os == "macos" ? "laptopcomputer" : "pc")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Palette.heading)
                Text(verbatim: snapshot.device.name)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Palette.text)
                    .lineLimit(1)
                Spacer(minLength: 0)
                StatusDot(snapshot: snapshot, now: now)
            }
            BigPercent(value: Double(battery.percent), size: 40)
                .padding(.top, 2)
            Text(battery.charging ? String(localized: "充電中") : String(localized: "電腦"))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Palette.muted)
            Spacer(minLength: 0)
            QuotaBar(value: Double(battery.percent), color: Palette.color(Level(remaining: Double(battery.percent))), height: 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// Medium row: name, quota bar, what's left and when it resets.
struct MediumRow: View {
    var agent: Agent
    var now: Date

    var body: some View {
        let g = Gauge(agent, now: now)
        HStack(spacing: 8) {
            Text(verbatim: agent.name)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Palette.text)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: 60, alignment: .leading)
            QuotaBar(value: agent.ok ? agent.primaryWindow?.left(at: now) : nil, color: agent.barColor(g), height: 10)
            Text(verbatim: g.main.map { "\(Int($0.rounded()))%" } ?? "–")
                .font(.system(size: 12, weight: .heavy, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(g.blocked ? Palette.muted : Palette.text)
                .lineLimit(1)
                .frame(width: 36, alignment: .trailing)
            CountdownText(until: g.reset, didReset: g.didReset, now: now, alignment: .trailing)
                .font(.system(size: 10, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(Palette.muted)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(width: 52, alignment: .trailing)
        }
    }
}

/// Large widget row: icon, name, %, the thick quota bar, then the thin weekly bar, each with
/// its countdown.
struct LargeRow: View {
    var agent: Agent
    var now: Date

    var body: some View {
        let g = Gauge(agent, now: now)
        let primary = agent.primaryWindow
        let weekly = agent.weeklyWindow
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                AgentLogo(agent: agent.agent)
                    .frame(width: 18, height: 18)
                Text(verbatim: agent.name)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Palette.text)
                    .lineLimit(1)
                if let plan = agent.plan {
                    PlanChip(plan: plan)
                }
                Spacer(minLength: 4)
                BigPercent(value: g.main, size: 17, dim: g.blocked)
            }
            if agent.ok {
                HStack(spacing: 6) {
                    QuotaBar(value: primary?.left(at: now), color: agent.barColor(g), height: 9)
                    CountdownText(until: primary?.upcomingReset(at: now), didReset: primary?.hasReset(at: now) ?? false, now: now, alignment: .trailing)
                        .font(.system(size: 10, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(Palette.muted)
                        .lineLimit(1)
                        .frame(width: 58, alignment: .trailing)
                }
                if let weekly {
                    HStack(spacing: 6) {
                        WeeklyBar(value: weekly.left(at: now), height: 4)
                        CountdownText(until: weekly.upcomingReset(at: now), didReset: weekly.hasReset(at: now), now: now, alignment: .trailing)
                            .font(.system(size: 10, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(Palette.muted)
                            .lineLimit(1)
                            .frame(width: 58, alignment: .trailing)
                    }
                }
            } else {
                Text(verbatim: agent.notice ?? String(localized: "沒有資料"))
                    .font(.caption2)
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)
            }
        }
    }
}

// MARK: - Families

struct UsageWidgetView: View {
    @Environment(\.widgetFamily) private var family
    var entry: UsageEntry

    var body: some View {
        Group {
            if isAccessory && (!entry.paired || entry.snapshot == nil) {
                AccessoryStatusView(kind: accessoryKind, message: entry.error, family: family)
            } else if !entry.paired {
                NotPairedView()
            } else if let s = entry.snapshot {
                switch family {
                case .systemSmall: small(s)
                case .systemLarge: large(s)
                case .accessoryCircular: circular(s)
                case .accessoryRectangular: rectangular(s)
                default: medium(s)
                }
            } else {
                VStack(spacing: 6) {
                    LogoPlate(size: 22)
                    Text(entry.error ?? String(localized: "等待電腦同步…"))
                        .font(.caption2)
                        .foregroundStyle(Palette.muted)
                        .multilineTextAlignment(.center)
                }
            }
        }
        .containerBackground(for: .widget) { WidgetBackground() }
    }

    private var accessoryKind: AccessoryStatusView.Kind {
        if !entry.paired { return .notPaired }
        return entry.error == nil ? .waiting : .error
    }

    private var isAccessory: Bool {
        family == .accessoryCircular || family == .accessoryRectangular || family == .accessoryInline
    }

    @ViewBuilder
    private func small(_ s: SyncSnapshot) -> some View {
        if let a = s.lowestAgent(at: entry.date) {
            SmallAgentView(agent: a, snapshot: s, now: entry.date)
        } else if let b = s.battery {
            SmallBatteryView(battery: b, snapshot: s, now: entry.date)
        } else {
            Text("沒有資料")
                .font(.caption)
                .foregroundStyle(Palette.muted)
        }
    }

    private func medium(_ s: SyncSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                LogoPlate(size: 16)
                Text("AI 用量")
                    .font(.system(size: 12, weight: .heavy))
                    .foregroundStyle(Palette.text)
                StatusDot(snapshot: s, now: entry.date, size: 5)
                Spacer(minLength: 4)
                if let b = s.battery {
                    if b.charging {
                        Image(systemName: "bolt.fill")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(Palette.ok)
                    }
                    Text(verbatim: "\(s.device.name) \(b.percent)%")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Palette.muted)
                        .lineLimit(1)
                } else {
                    Text(s.updated, style: .time)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Palette.muted)
                }
            }
            ForEach(s.agents.prefix(4)) { a in
                MediumRow(agent: a, now: entry.date)
            }
            Spacer(minLength: 0)
        }
    }

    private func large(_ s: SyncSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                LogoPlate(size: 20)
                Text("DW Bar").font(.system(size: 15, weight: .heavy)).foregroundStyle(Palette.text)
                StatusDot(snapshot: s, now: entry.date)
                Spacer()
                Text(s.updated, style: .time)
                    .font(.caption2)
                    .foregroundStyle(Palette.muted)
            }
            if let b = s.battery {
                HStack(spacing: 6) {
                    Image(systemName: s.device.os == "macos" ? "laptopcomputer" : "pc")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Palette.heading)
                    Text(verbatim: s.device.name)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Palette.text)
                        .lineLimit(1)
                    if b.charging {
                        Image(systemName: "bolt.fill")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(Palette.ok)
                    }
                    QuotaBar(value: Double(b.percent), color: Palette.color(Level(remaining: Double(b.percent))), height: 7)
                    Text(verbatim: "\(b.percent)%")
                        .font(.system(size: 11, weight: .heavy, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(Palette.text)
                }
            } else {
                Text(verbatim: s.device.name)
                    .font(.caption2)
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)
            }
            ForEach(s.agents.prefix(5)) { a in
                LargeRow(agent: a, now: entry.date)
            }
            Spacer(minLength: 0)
        }
    }

    private func circular(_ s: SyncSnapshot) -> some View {
        // The AI that runs out first.
        let now = entry.date
        let a = s.agents.filter(\.ok).min { (Gauge($0, now: now).main ?? 101) < (Gauge($1, now: now).main ?? 101) }
        return ZStack {
            AccessoryWidgetBackground()
            if let a {
                DWRing(agent: a, now: now, showLogo: false).padding(3)
                Text(verbatim: Gauge(a, now: now).main.map { "\(Int($0.rounded()))" } ?? "–")
                    .font(.system(size: 15, weight: .heavy, design: .rounded))
                    .monospacedDigit()
            } else {
                // The transparent mark, so the Lock Screen tints its shape rather than a filled tile.
                Image("DWLogoMark").resizable().scaledToFit().padding(8)
            }
        }
    }

    @ViewBuilder
    private func rectangular(_ s: SyncSnapshot) -> some View {
        let shown = Array(s.agents.filter(\.ok).prefix(3))
        if shown.isEmpty {
            AccessoryStatusView(kind: .error, message: String(localized: "沒有資料"), family: family)
        } else if shown.count == 1, let a = shown.first {
            rectangularSingle(a)
        } else {
            rectangularRows(shown)
        }
    }

    /// One AI: "Claude 82%", its bar and when it resets.
    private func rectangularSingle(_ a: Agent) -> some View {
        let g = Gauge(a, now: entry.date)
        let pct = g.main.map { "\(Int($0.rounded()))%" } ?? "–"
        return VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: "\(a.name) \(pct)")
                .font(.system(size: 14, weight: .bold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .widgetAccentable()
            QuotaBar(value: a.primaryWindow?.left(at: entry.date), color: a.barColor(g), height: 8)
            CountdownText(until: g.reset, didReset: g.didReset, now: entry.date, alignment: .leading)
                .font(.system(size: 11, weight: .medium))
                .monospacedDigit()
                .lineLimit(1)
                .opacity(0.8)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Two or three AIs: a line each with name, % and a thin bar.
    private func rectangularRows(_ shown: [Agent]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(shown) { a in
                let g = Gauge(a, now: entry.date)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        Text(verbatim: a.name)
                            .font(.system(size: 11, weight: .semibold))
                            .lineLimit(1)
                        Spacer(minLength: 2)
                        Text(verbatim: g.main.map { "\(Int($0.rounded()))%" } ?? "–")
                            .font(.system(size: 11, weight: .heavy, design: .rounded))
                            .monospacedDigit()
                    }
                    QuotaBar(value: a.primaryWindow?.left(at: entry.date), color: a.barColor(g), height: 4)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The widget's panel: solid night in dark, white in light (follows the system appearance).
struct WidgetBackground: View {
    var body: some View {
        Palette.widgetBg
    }
}

// MARK: - Widget

struct DWBarUsageWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "DWBarUsage", provider: UsageProvider()) { entry in
            UsageWidgetView(entry: entry)
        }
        .configurationDisplayName("AI 用量")
        .description("各 AI 的 5 小時與每週額度，加上電腦電量。")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryCircular, .accessoryRectangular])
    }
}

@main
struct DWBarWidgets: WidgetBundle {
    var body: some Widget {
        DWBarUsageWidget()
    }
}
