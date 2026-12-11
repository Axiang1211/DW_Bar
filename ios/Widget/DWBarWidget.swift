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
        if context.isPreview {
            completion(placeholder(in: context))
            return
        }
        let store = SyncStore.shared
        completion(UsageEntry(date: .now, snapshot: store.cached ?? .demo, paired: store.pairing != nil, error: nil))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<UsageEntry>) -> Void) {
        Task {
            let store = SyncStore.shared
            var snapshot = store.cached
            var message: String?
            if store.pairing != nil {
                do {
                    snapshot = try await store.fetch()
                } catch {
                    message = error.localizedDescription
                }
            }
            // Countdowns are drawn as text: one entry every 10 minutes for the next hour,
            // then WidgetKit asks again (it decides the real refresh budget).
            let now = Date()
            let entries = (0..<6).map { i in
                UsageEntry(date: now.addingTimeInterval(Double(i) * 600), snapshot: snapshot,
                           paired: store.pairing != nil, error: message)
            }
            completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(15 * 60))))
        }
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
        let g = Gauge(agent)
        VStack(spacing: 2) {
            DWRing(agent: agent)
                .frame(width: ringSize, height: ringSize)
            Text(g.main.map { "\(Int($0.rounded()))%" } ?? "–")
                .font(.system(size: ringSize * 0.27, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(g.blocked ? .secondary : .primary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            if showCountdown {
                Text(Countdown.text(until: g.reset, now: now) ?? " ")
                    .font(.system(size: max(9, ringSize * 0.17), weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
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
                .scaledToFit()
                .frame(width: size, height: size)
                .widgetAccentedRenderingIfAvailable()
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

// MARK: - Families

struct UsageWidgetView: View {
    @Environment(\.widgetFamily) private var family
    var entry: UsageEntry

    var body: some View {
        Group {
            if !entry.paired {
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
        let a = s.agents.filter(\.ok).min { (Gauge($0).main ?? 101) < (Gauge($1).main ?? 101) }
        return ZStack {
            AccessoryWidgetBackground()
            if let a {
                DWRing(agent: a, showLogo: false).padding(3)
                Text(Gauge(a).main.map { "\(Int($0.rounded()))" } ?? "–")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .monospacedDigit()
            } else {
                Image("DWLogo").resizable().scaledToFit().padding(8)
            }
        }
    }

    private func rectangular(_ s: SyncSnapshot) -> some View {
        HStack(spacing: 6) {
            ForEach(s.agents.filter(\.ok).prefix(3)) { a in
                VStack(spacing: 1) {
                    DWRing(agent: a, showLogo: false)
                        .overlay {
                            Text(Monogram.of(a.agent)).font(.system(size: 10, weight: .bold, design: .rounded))
                        }
                        .frame(width: 30, height: 30)
                    Text(Gauge(a).main.map { "\(Int($0.rounded()))%" } ?? "–")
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
        let g = Gauge(agent)
        HStack(spacing: 10) {
            DWRing(agent: agent).frame(width: 40, height: 40)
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
                    ForEach(Array(agent.windows.prefix(2).enumerated()), id: \.offset) { _, w in
                        WindowBar(window: w, color: w.isLong && g.mode == .split ? Palette.weekly : Palette.color(Level(remaining: w.left)), now: now)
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
                    Capsule().fill(color).frame(width: geo.size.width * window.left / 100)
                }
            }
            .frame(height: 5)
            Text(Countdown.text(until: window.resetDate, now: now) ?? "")
                .font(.system(size: 10, weight: .medium))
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
