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

/// One AI: ring with its icon, the remaining % below, then the countdown (icons first, text second).
struct AgentTile: View {
    var agent: Agent
    var now: Date
    var ringSize: CGFloat
    var showCountdown = true

    var body: some View {
        let g = Gauge(agent, now: now)
        VStack(spacing: 2) {
            DWRing(agent: agent, now: now)
                .frame(width: ringSize, height: ringSize)
            Text(g.main.map { "\(Int($0.rounded()))%" } ?? "–")
                .font(.system(size: ringSize * 0.27, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(g.blocked ? .secondary : .primary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            if showCountdown {
                CountdownText(until: g.reset, didReset: g.didReset, now: now)
                    .font(.system(size: max(9, ringSize * 0.17), weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

struct BatteryTile: View {
    var battery: SyncSnapshot.Battery
    var os: String
    var ringSize: CGFloat
    var showCountdown = true

    var body: some View {
        VStack(spacing: 2) {
            BatteryRing(battery: battery, os: os)
                .frame(width: ringSize, height: ringSize)
            Text("\(battery.percent)%")
                .font(.system(size: ringSize * 0.27, weight: .bold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
            if showCountdown {
                Text(battery.charging ? String(localized: "充電中") : String(localized: "電腦"))
                    .font(.system(size: max(9, ringSize * 0.17), weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// DW Bar's mark and a status dot (grey when the computer hasn't uploaded for a while).
struct BrandMark: View {
    var snapshot: SyncSnapshot?
    var now: Date
    var size: CGFloat = 16

    var body: some View {
        HStack(spacing: 5) {
            Image("DWLogo")
                .resizable()
                .fullColorInWidgets()
                .scaledToFit()
                .frame(width: size, height: size)
            if let s = snapshot {
                Circle()
                    .fill(s.isStale(now: now) ? Color.secondary : Palette.ok)
                    .frame(width: 5, height: 5)
            }
        }
    }
}

struct NotPairedView: View {
    var body: some View {
        VStack(spacing: 6) {
            Image("DWLogo").resizable().scaledToFit().frame(width: 34, height: 34)
            Text("打開 DW Bar App 配對電腦")
                .font(.caption.weight(.semibold))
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
                VStack(spacing: 4) {
                    BrandMark(snapshot: nil, now: entry.date)
                    Text(entry.error ?? String(localized: "等待電腦同步…"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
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

    /// Battery first (when the computer has one), then the AIs.
    private enum Item: Identifiable {
        case battery(SyncSnapshot.Battery, String)
        case agent(Agent)
        var id: String {
            switch self {
            case .battery: return "#battery"
            case .agent(let a): return a.agent
            }
        }
    }

    private func items(_ s: SyncSnapshot) -> [Item] {
        var out: [Item] = []
        if let b = s.battery { out.append(.battery(b, s.device.os)) }
        out += s.agents.map { .agent($0) }
        return out
    }

    @ViewBuilder
    private func tile(_ item: Item, ring: CGFloat, countdown: Bool = true) -> some View {
        switch item {
        case .battery(let b, let os): BatteryTile(battery: b, os: os, ringSize: ring, showCountdown: countdown)
        case .agent(let a): AgentTile(agent: a, now: entry.date, ringSize: ring, showCountdown: countdown)
        }
    }

    private func small(_ s: SyncSnapshot) -> some View {
        let list = Array(items(s).prefix(4))
        return VStack(spacing: 6) {
            HStack(spacing: 4) {
                ForEach(list.prefix(2)) { tile($0, ring: 40, countdown: false) }
            }
            HStack(spacing: 4) {
                ForEach(list.dropFirst(2)) { tile($0, ring: 40, countdown: false) }
                if list.count == 3 { Color.clear.frame(maxWidth: .infinity) }
            }
        }
    }

    private func medium(_ s: SyncSnapshot) -> some View {
        let list = Array(items(s).prefix(5))
        return VStack(spacing: 6) {
            HStack(alignment: .top, spacing: 2) {
                ForEach(list) { tile($0, ring: list.count > 4 ? 50 : 56) }
            }
            HStack {
                BrandMark(snapshot: s, now: entry.date, size: 12)
                Text(s.device.name)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                Text(s.updated, style: .time)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func large(_ s: SyncSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                BrandMark(snapshot: s, now: entry.date, size: 20)
                Text("DW Bar").font(.headline)
                Spacer()
                if let b = s.battery {
                    Image(systemName: b.charging ? "battery.100.bolt" : "battery.75")
                        .foregroundStyle(Palette.color(Level(remaining: Double(b.percent))))
                    Text("\(b.percent)%").font(.subheadline.weight(.semibold)).monospacedDigit()
                }
            }
            ForEach(s.agents.prefix(5)) { a in
                LargeRow(agent: a, now: entry.date)
            }
            Spacer(minLength: 0)
            HStack {
                Text(s.device.name).lineLimit(1)
                Spacer()
                Text(s.updated, style: .time)
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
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
                Text(Gauge(a, now: now).main.map { "\(Int($0.rounded()))" } ?? "–")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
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
        } else {
            rectangularRings(shown)
        }
    }

    private func rectangularRings(_ shown: [Agent]) -> some View {
        HStack(spacing: 6) {
            ForEach(shown) { a in
                VStack(spacing: 1) {
                    DWRing(agent: a, now: entry.date, showLogo: false)
                        .overlay {
                            Text(Monogram.of(a.agent)).font(.system(size: 10, weight: .bold, design: .rounded))
                        }
                        .frame(width: 30, height: 30)
                    Text(Gauge(a, now: entry.date).main.map { "\(Int($0.rounded()))%" } ?? "–")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                }
            }
        }
    }
}

/// Large widget row: ring, name, then a 5-hour and a weekly bar with countdowns.
struct LargeRow: View {
    var agent: Agent
    var now: Date

    var body: some View {
        let g = Gauge(agent, now: now)
        HStack(spacing: 10) {
            DWRing(agent: agent, now: now).frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(agent.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Spacer()
                    Text(g.main.map { "\(Int($0.rounded()))%" } ?? "–")
                        .font(.subheadline.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(g.blocked ? .secondary : .primary)
                }
                if agent.ok {
                    // The same two windows the ring draws (short, then long).
                    let shown = [agent.shortWindow, agent.longWindow].compactMap { $0 }
                    ForEach(Array(shown.enumerated()), id: \.offset) { _, w in
                        WindowBar(window: w, color: w.isLong && g.mode == .split ? Palette.weekly : Palette.color(Level(remaining: w.left(at: now))), now: now)
                    }
                } else {
                    Text(agent.notice ?? String(localized: "沒有資料"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
    }
}

struct WindowBar: View {
    var window: UsageWindow
    var color: Color
    var now: Date

    var body: some View {
        HStack(spacing: 6) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Palette.track)
                    Capsule().fill(color).frame(width: geo.size.width * window.left(at: now) / 100)
                }
            }
            .frame(height: 5)
            CountdownText(until: window.upcomingReset(at: now), didReset: window.hasReset(at: now), now: now, alignment: .trailing)
                .font(.system(size: 10, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 58, alignment: .trailing)
                .lineLimit(1)
        }
    }
}

/// DW Bar's dark-glass panel look (follows the system appearance).
struct WidgetBackground: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if scheme == .dark {
            LinearGradient(colors: [Color(UIColor(hex: 0x23212C)), Color(UIColor(hex: 0x15141B))], startPoint: .top, endPoint: .bottom)
        } else {
            LinearGradient(colors: [Color(UIColor(hex: 0xFAF9FC)), Color(UIColor(hex: 0xEDEBF3))], startPoint: .top, endPoint: .bottom)
        }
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
