import AppIntents
import SwiftUI
import WidgetKit

// The 小工具 widgets (DW Bar 2.0.3): 倒數日, 電量｜AI, QR／條碼, 世界時鐘, 番茄鐘, 年度進度.

// MARK: - Entry

struct ToolEntry: TimelineEntry {
    let date: Date
    let doc: ToolsDoc
    /// The chosen item (nil = the first of its kind).
    var itemId: String?
    /// 倒數日: the chosen category ("all" = every countdown).
    var groupId: String?
    /// 電量｜AI: the account's state.
    var feed: WidgetFeed?
    /// The widget gallery's sample.
    var sample = false
}

enum ToolSamples {
    static func doc(now: Date = Date()) -> ToolsDoc {
        let cal = DayString.calendar
        func day(_ offset: Int) -> String {
            DayString.string(from: cal.date(byAdding: .day, value: offset, to: now) ?? now)
        }
        var d = ToolsDoc()
        var g = ToolGroup(name: String(localized: "生活"))
        g.raw["id"] = .string("g_sample")
        d.groups = [g]
        func countdown(_ id: String, _ name: String, _ offset: Int, _ color: String, up: Bool = false, start: Int? = nil) -> ToolItem {
            var i = ToolItem(kind: .countdown, group: "g_sample")
            i.id = id
            i.name = name
            i.date = day(offset)
            i.color = color
            if up { i.mode = "up" }
            if let start { i.start = day(start) }
            return i
        }
        var items = [
            countdown("w_s1", String(localized: "寒假回家"), 23, "amber", start: -54),
            countdown("w_s2", String(localized: "期末報告"), 9, "red"),
            countdown("w_s3", String(localized: "生日"), 41, "purple"),
            countdown("w_s4", "Dreamsworld", -412, "green", up: true),
        ]
        for n in items.indices { items[n].order = Double(n) }
        var code = ToolItem(kind: .code)
        code.id = "w_s5"
        code.name = "Dreamsworld"
        code.content = "https://dreamsworld.top"
        items.append(code)
        var clock = ToolItem(kind: .clock)
        clock.id = "w_s6"
        clock.zones = [ClockZone(tz: "Asia/Taipei", label: ""), ClockZone(tz: "Asia/Tokyo", label: ""),
                       ClockZone(tz: "Europe/London", label: ""), ClockZone(tz: "America/Los_Angeles", label: "")]
        items.append(clock)
        var progress = ToolItem(kind: .progress)
        progress.id = "w_s7"
        items.append(progress)
        var mix = ToolItem(kind: .mix)
        mix.id = "w_s8"
        mix.entries = [.battery(device: "demo-pc"), .bluetooth(device: "demo-mac", id: "bt:demo01"), .divider,
                       .ai("claude"), .ai("codex")]
        items.append(mix)
        d.items = items
        return d
    }

    static func entry(_ kind: ToolKind) -> ToolEntry {
        let d = doc()
        let id = d.items(of: kind).first?.id
        return ToolEntry(date: Date(), doc: d, itemId: id, groupId: nil, feed: WidgetLoader.sample, sample: true)
    }
}

/// The widget's own reload of the list, then the file the app keeps.
private func loadDoc(network: Bool) async -> ToolsDoc {
    if network { await ToolsSync.pullForWidget() }
    return ToolsFile.load()
}

// MARK: - Shared widget pieces

/// Nothing of this kind was added yet.
struct ToolEmptyView: View {
    var kind: ToolKind
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: kind.symbol)
                    .font(.system(size: 20, weight: .semibold))
                    .widgetAccentable()
            }
        case .accessoryInline:
            Label {
                Text("在 App 新增小工具")
            } icon: {
                Image(systemName: kind.symbol)
            }
        case .accessoryRectangular:
            HStack(spacing: 6) {
                Image(systemName: kind.symbol)
                    .font(.system(size: 18, weight: .semibold))
                    .widgetAccentable()
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: kind.title).font(.headline).lineLimit(1)
                    Text("在 App 新增小工具").font(.caption).lineLimit(2)
                }
                Spacer(minLength: 0)
            }
        default:
            VStack(spacing: 8) {
                Image(systemName: kind.symbol)
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(Palette.accentText)
                Text(verbatim: kind.title)
                    .font(.caption.weight(.heavy))
                    .foregroundStyle(Palette.text)
                Text("在 DW Bar App 的小工具頁新增")
                    .font(.caption2)
                    .foregroundStyle(Palette.muted)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// "📅 倒數日" in amber over a widget.
struct ToolHeader: View {
    var symbol: String
    var title: String
    var trailing: String? = nil
    var color: Color = Palette.accentText

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .bold))
            Text(verbatim: title)
                .font(.system(size: 13, weight: .heavy))
                .lineLimit(1)
            Spacer(minLength: 4)
            if let trailing {
                Text(verbatim: trailing)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)
            }
        }
        .foregroundStyle(color)
    }
}

// MARK: - 倒數日

struct CountdownProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> ToolEntry { ToolSamples.entry(.countdown) }

    func snapshot(for configuration: CountdownConfigIntent, in context: Context) async -> ToolEntry {
        let doc = await loadDoc(network: false)
        if context.isPreview && doc.items(of: .countdown).isEmpty { return ToolSamples.entry(.countdown) }
        return ToolEntry(date: Date(), doc: doc, itemId: configuration.item?.id, groupId: configuration.group?.id)
    }

    func timeline(for configuration: CountdownConfigIntent, in context: Context) async -> Timeline<ToolEntry> {
        let doc = await loadDoc(network: true)
        let now = Date()
        let pick = CountdownPick(doc: doc, itemId: configuration.item?.id, groupId: configuration.group?.id)
        let shown = (pick.hero.map { [$0] } ?? []) + pick.list
        let entries = CountdownMath.refreshDates(for: shown, from: now).map {
            ToolEntry(date: $0, doc: doc, itemId: configuration.item?.id, groupId: configuration.group?.id)
        }
        return Timeline(entries: entries, policy: .after(now.addingTimeInterval(2 * 3600)))
    }
}

/// Which countdown leads and which are listed.
struct CountdownPick {
    var hero: ToolItem?
    var list: [ToolItem]
    var title: String

    init(doc: ToolsDoc, itemId: String?, groupId: String?) {
        let all = doc.items(of: .countdown)
        let chosen = itemId.flatMap { id in all.first { $0.id == id } }
        var group: String? = nil
        if let groupId, groupId != ToolGroupEntity.allId {
            group = groupId
        } else if groupId == nil, let c = chosen, !c.group.isEmpty {
            group = c.group
        }
        if let group {
            list = all.filter { $0.group == group }
            title = doc.group(group)?.name ?? ToolKind.countdown.title
        } else {
            list = all
            title = ToolKind.countdown.title
        }
        hero = chosen ?? list.first ?? all.first
    }

    /// The others in the list (without the hero).
    var others: [ToolItem] { list.filter { $0.id != hero?.id } }
}

extension CountdownReading {
    /// What the bar under a countdown shows: the real progress when there is one, else how
    /// close the day is (full within a day, empty 100 days out).
    var barValue: Double {
        if up { return 1 }
        if let progress { return progress }
        return max(0.04, 1 - Double(min(days, 100)) / 100)
    }
}

struct CountdownWidgetView: View {
    var entry: ToolEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        let pick = CountdownPick(doc: entry.doc, itemId: entry.itemId, groupId: entry.groupId)
        Group {
            if let hero = pick.hero {
                content(hero: hero, pick: pick)
            } else {
                ToolEmptyView(kind: .countdown)
            }
        }
        .containerBackground(for: .widget) { WidgetBackground() }
    }

    @ViewBuilder
    private func content(hero: ToolItem, pick: CountdownPick) -> some View {
        let now = entry.date
        let r = CountdownMath.read(hero, now: now)
        switch family {
        case .systemMedium:
            VStack(alignment: .leading, spacing: 8) {
                ToolHeader(symbol: "calendar", title: pick.title,
                           trailing: String(format: String(localized: "%lld 個"), pick.list.count))
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(Array(pick.list.prefix(4))) { item in
                        CountdownBarRow(item: item, now: now)
                    }
                }
                Spacer(minLength: 0)
            }
        case .systemLarge:
            VStack(alignment: .leading, spacing: 10) {
                ToolHeader(symbol: "calendar", title: hero.displayName, color: Palette.text)
                VStack(spacing: 0) {
                    Text(verbatim: r.number)
                        .font(.system(size: 92, weight: .heavy, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(Palette.tool(hero.color))
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                    Text(verbatim: r.up ? String(localized: "天（正數）") : (r.detailText ?? r.unitText))
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(Palette.secondaryText)
                }
                .frame(maxWidth: .infinity)
                QuotaBar(value: r.barValue * 100, color: Palette.tool(hero.color), height: 10)
                HStack {
                    Text(verbatim: hero.start.isEmpty ? Self.dateLine(r.target)
                         : String(format: String(localized: "%@ 開始倒數"), Self.monthDay(hero.start)))
                    Spacer()
                    if let p = r.progress {
                        Text(verbatim: String(format: String(localized: "已過 %@"), ProgressMath.percentText(p)))
                    }
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Palette.muted)
                let others = Array(pick.others.prefix(4))
                if !others.isEmpty {
                    Rectangle().fill(Palette.border).frame(height: 1)
                    VStack(spacing: 8) {
                        ForEach(others) { item in
                            let o = CountdownMath.read(item, now: now)
                            HStack {
                                Text(verbatim: item.displayName)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(Palette.text)
                                    .lineLimit(1)
                                Spacer(minLength: 6)
                                Text(verbatim: o.valueText)
                                    .font(.system(size: 13, weight: .heavy, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(Palette.tool(item.color))
                            }
                        }
                    }
                }
                Spacer(minLength: 0)
            }
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                PercentRing(value: r.barValue * 100, color: .white, thickness: 0.1) {
                    VStack(spacing: -2) {
                        Text(verbatim: r.number)
                            .font(.system(size: 17, weight: .heavy, design: .rounded))
                            .monospacedDigit()
                            .minimumScaleFactor(0.5)
                        Text(verbatim: r.unitText)
                            .font(.system(size: 9, weight: .semibold))
                    }
                }
                .padding(2)
            }
            .widgetAccentable()
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Text(verbatim: hero.displayName)
                        .font(.system(size: 13, weight: .bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Spacer(minLength: 2)
                    Text(verbatim: r.valueText)
                        .font(.system(size: 15, weight: .heavy, design: .rounded))
                        .monospacedDigit()
                        .fixedSize()
                        .widgetAccentable()
                }
                QuotaBar(value: r.barValue * 100, color: .white, height: 6)
                Text(verbatim: Self.dateLine(r.target))
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                    .opacity(0.8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .accessoryInline:
            let parts = ([hero] + pick.others).prefix(2).map { item -> String in
                "\(item.displayName) \(CountdownMath.read(item, now: now).valueText)"
            }
            Label {
                Text(verbatim: parts.joined(separator: " · "))
            } icon: {
                Image(systemName: "calendar")
            }
        default:
            VStack(alignment: .leading, spacing: 2) {
                ToolHeader(symbol: "calendar", title: ToolKind.countdown.title)
                Spacer(minLength: 2)
                Text(verbatim: hero.displayName)
                    .font(.system(size: 14, weight: .heavy))
                    .foregroundStyle(Palette.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(verbatim: r.up ? String(localized: "已") : "")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Palette.secondaryText)
                    Text(verbatim: r.number)
                        .font(.system(size: 46, weight: .heavy, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(Palette.tool(hero.color))
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                    Text(verbatim: r.unitText)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Palette.secondaryText)
                }
                Text(verbatim: Self.dateLine(r.target))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    /// "1月13日 星期三"
    static func dateLine(_ d: Date) -> String {
        d.formatted(.dateTime.month(.defaultDigits).day().weekday(.wide))
    }

    /// "12/1" from "2026-12-01".
    static func monthDay(_ s: String) -> String {
        guard let p = DayString.parts(s) else { return s }
        return "\(p.m)/\(p.d)"
    }
}

/// A dot, the name, a bar and the value (中尺寸).
struct CountdownBarRow: View {
    var item: ToolItem
    var now: Date

    var body: some View {
        let r = CountdownMath.read(item, now: now)
        let color = Palette.tool(item.color)
        HStack(spacing: 8) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(verbatim: item.displayName)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Palette.text)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            QuotaBar(value: r.barValue * 100, color: color, height: 6)
                .frame(width: 70)
            Text(verbatim: r.valueText)
                .font(.system(size: 13, weight: .heavy, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(color)
                .lineLimit(1)
                .frame(minWidth: 52, alignment: .trailing)
        }
    }
}

struct DWBarCountdownWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "DWBarCountdown", intent: CountdownConfigIntent.self, provider: CountdownProvider()) { entry in
            CountdownWidgetView(entry: entry)
        }
        .configurationDisplayName("倒數日")
        .description("到某一天還有幾天。每天 0 點自動換日，不用網路。")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge,
                            .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

// MARK: - 電量｜AI

struct MixProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> ToolEntry { ToolSamples.entry(.mix) }

    func snapshot(for configuration: MixConfigIntent, in context: Context) async -> ToolEntry {
        let doc = await loadDoc(network: false)
        let feed = await WidgetLoader.load(network: false)
        if context.isPreview, case .signedOut = feed { return ToolSamples.entry(.mix) }
        return ToolEntry(date: Date(), doc: doc, itemId: configuration.item?.id, feed: feed)
    }

    func timeline(for configuration: MixConfigIntent, in context: Context) async -> Timeline<ToolEntry> {
        let doc = await loadDoc(network: true)
        let feed = await WidgetLoader.load(network: true)
        let now = Date()
        let dates = (0..<4).map { now.addingTimeInterval(Double($0) * 900) }
        let entries = dates.map { ToolEntry(date: $0, doc: doc, itemId: configuration.item?.id, feed: feed) }
        return Timeline(entries: entries, policy: .after(now.addingTimeInterval(15 * 60)))
    }
}

struct MixWidgetView: View {
    var entry: ToolEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            switch entry.feed {
            case .signedOut, .none:
                WidgetStatusView(kind: .signedOut)
            case .waiting(let message):
                WidgetStatusView(kind: .waiting, message: message)
            case .ready(let state, _, _, _):
                content(state: state)
            }
        }
        .containerBackground(for: .widget) { WidgetBackground() }
    }

    @ViewBuilder
    private func content(state: CloudState) -> some View {
        let item = entry.itemId.flatMap { entry.doc.item($0) } ?? entry.doc.items(of: .mix).first
        let entries = item?.entries ?? MixResolver.defaultEntries(state)
        let thisName = String(localized: "這支 iPhone")
        let cells = MixResolver.cells(entries, state: state, thisDevice: CloudStore.shared.deviceId,
                                      thisName: thisName, now: entry.date)
        let batteries = cells.filter { $0.kind == .battery }
        let ais = cells.filter { $0.kind == .ai }
        switch family {
        case .systemMedium:
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text("電量").foregroundStyle(Palette.accentText)
                    Rectangle().fill(Palette.outline).frame(width: 1.5, height: 12)
                    Text("AI 用量").foregroundStyle(Palette.accentText)
                    Spacer(minLength: 4)
                    if let item {
                        Text(verbatim: item.displayName)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Palette.muted)
                            .lineLimit(1)
                    }
                }
                .font(.system(size: 13, weight: .heavy))
                HStack(alignment: .top, spacing: 10) {
                    MixColumn(cells: Array(batteries.prefix(3)), caption: String(localized: "電量"))
                    Rectangle().fill(Palette.border).frame(width: 1)
                    MixColumn(cells: Array(ais.prefix(3)), caption: String(localized: "AI 用量"))
                }
            }
        case .accessoryRectangular:
            let pair = Array(batteries.prefix(1)) + Array(ais.prefix(1))
            HStack(spacing: 8) {
                ForEach(Array(pair.enumerated()), id: \.offset) { n, c in
                    if n > 0 {
                        Rectangle().frame(width: 1).opacity(0.5)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 3) {
                            Text(verbatim: "\(c.name) \(c.percentText)")
                                .font(.system(size: 12, weight: .bold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                            if c.charging && c.kind == .battery {
                                Image(systemName: "bolt.fill")
                                    .font(.system(size: 10, weight: .bold))
                                    .accessibilityLabel(Text("充電中"))
                            }
                        }
                        QuotaBar(value: c.percent, color: .white, height: 5)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        default:
            let first = batteries.first
            let ai = ais.first
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Text("電量")
                    Rectangle().fill(Palette.outline).frame(width: 1.5, height: 11)
                    Text(verbatim: "AI")
                }
                .font(.system(size: 13, weight: .heavy))
                .foregroundStyle(Palette.accentText)
                HStack(spacing: 8) {
                    MixRingCell(cell: first)
                    Rectangle().fill(Palette.outline).frame(width: 1.5).padding(.vertical, 14)
                    MixRingCell(cell: ai)
                }
                .frame(maxHeight: .infinity)
            }
        }
    }
}

/// One ring with its percent under it (small 電量｜AI).
struct MixRingCell: View {
    var cell: MixCell?

    var body: some View {
        VStack(spacing: 5) {
            PercentRing(value: cell?.percent, color: cell?.color ?? Palette.off, thickness: 0.13) {
                if let c = cell, c.kind == .ai, let a = c.agent {
                    AgentLogo(agent: a.agent).padding(9)
                } else {
                    Image(systemName: cell?.symbol ?? "battery.0")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Palette.text)
                }
            }
            HStack(spacing: 2) {
                if let c = cell, c.charging && c.kind == .battery {
                    ChargingBolt(size: 11)
                }
                Text(verbatim: cell?.percentText ?? "–")
                    .font(.system(size: 14, weight: .heavy, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(cell?.textColor ?? Palette.text)
                    .lowPowerLabel(cell?.saver ?? false, cell?.percentText ?? "–")
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// Rows of a 電量｜AI column: icon, name, percent and a bar.
struct MixColumn: View {
    var cells: [MixCell]
    var caption: String

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(cells) { c in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        if c.kind == .ai, let a = c.agent {
                            AgentLogo(agent: a.agent).frame(width: 18, height: 18)
                        } else {
                            Image(systemName: c.symbol)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Palette.secondaryText)
                                .frame(width: 18)
                        }
                        Text(verbatim: c.name)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Palette.text)
                            .lineLimit(1)
                        Spacer(minLength: 2)
                        if c.charging && c.kind == .battery {
                            ChargingBolt(size: 10)
                        }
                        Text(verbatim: c.percentText)
                            .font(.system(size: 12, weight: .heavy, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(c.textColor)
                            .lowPowerLabel(c.saver, c.percentText)
                            .fixedSize()
                    }
                    QuotaBar(value: c.percent, color: c.color, height: 5)
                }
            }
            Spacer(minLength: 0)
            Text(verbatim: caption)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Palette.muted)
                .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct DWBarMixWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "DWBarMix", intent: MixConfigIntent.self, provider: MixProvider()) { entry in
            MixWidgetView(entry: entry)
        }
        .configurationDisplayName("電量｜AI")
        .description("電量和 AI 用量放在一起，沿用帳號同步的資料。")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular])
    }
}

// MARK: - QR／條碼

struct CodeProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> ToolEntry { ToolSamples.entry(.code) }

    func snapshot(for configuration: CodeConfigIntent, in context: Context) async -> ToolEntry {
        let doc = await loadDoc(network: false)
        if context.isPreview && doc.items(of: .code).isEmpty { return ToolSamples.entry(.code) }
        return ToolEntry(date: Date(), doc: doc, itemId: configuration.item?.id)
    }

    func timeline(for configuration: CodeConfigIntent, in context: Context) async -> Timeline<ToolEntry> {
        let doc = await loadDoc(network: true)
        let now = Date()
        return Timeline(entries: [ToolEntry(date: now, doc: doc, itemId: configuration.item?.id)],
                        policy: .after(now.addingTimeInterval(6 * 3600)))
    }
}

struct CodeWidgetView: View {
    var entry: ToolEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        let item = entry.itemId.flatMap { entry.doc.item($0) } ?? entry.doc.items(of: .code).first
        Group {
            if let item, item.kind == .code {
                content(item)
            } else {
                ToolEmptyView(kind: .code)
            }
        }
        .containerBackground(for: .widget) { WidgetBackground() }
    }

    @ViewBuilder
    private func content(_ item: ToolItem) -> some View {
        let isBar = item.format == "code128" || item.format == "ean13"
        switch family {
        case .systemMedium:
            if isBar {
                VStack(alignment: .leading, spacing: 8) {
                    ToolHeader(symbol: "barcode", title: item.displayName, trailing: CodeContent.formatLabel(item))
                    CodePlate(format: item.format, content: item.content, cornerRadius: 14, padding: 10)
                }
            } else {
                HStack(spacing: 14) {
                    CodePlate(format: item.format, content: item.content, cornerRadius: 14, padding: 8)
                        .aspectRatio(1, contentMode: .fit)
                    VStack(alignment: .leading, spacing: 4) {
                        ToolHeader(symbol: "qrcode", title: CodeContent.formatLabel(item))
                        Text(verbatim: item.displayName)
                            .font(.system(size: 17, weight: .heavy))
                            .foregroundStyle(Palette.text)
                            .lineLimit(2)
                            .minimumScaleFactor(0.7)
                        Text(verbatim: Self.summary(item))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Palette.muted)
                            .lineLimit(2)
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        default:
            VStack(spacing: 6) {
                CodePlate(format: item.format, content: item.content, caption: false, cornerRadius: 12, padding: isBar ? 6 : 5)
                Text(verbatim: item.displayName)
                    .font(.system(size: 12, weight: .heavy))
                    .foregroundStyle(Palette.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
    }

    /// A line about what the code holds, never a password.
    static func summary(_ item: ToolItem) -> String {
        switch item.qrType {
        case "wifi": return item.field("ssid")
        case "contact": return item.field("name")
        case "url": return item.field("url")
        case "text": return item.field("text")
        default: return ""
        }
    }
}

struct DWBarCodeWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "DWBarCode", intent: CodeConfigIntent.self, provider: CodeProvider()) { entry in
            CodeWidgetView(entry: entry)
        }
        .configurationDisplayName("QR／條碼")
        .description("存好的 Wi-Fi、會員卡或網址，結帳時直接給人掃。")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

// MARK: - 世界時鐘

struct ClockProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> ToolEntry { ToolSamples.entry(.clock) }

    func snapshot(for configuration: ClockConfigIntent, in context: Context) async -> ToolEntry {
        let doc = await loadDoc(network: false)
        if context.isPreview && doc.items(of: .clock).isEmpty { return ToolSamples.entry(.clock) }
        return ToolEntry(date: Date(), doc: doc, itemId: configuration.item?.id)
    }

    /// A clock with minutes needs an entry each minute: an hour of them, then a reload.
    func timeline(for configuration: ClockConfigIntent, in context: Context) async -> Timeline<ToolEntry> {
        let doc = await loadDoc(network: true)
        let now = Date()
        let cal = Calendar(identifier: .gregorian)
        let minuteStart = cal.dateInterval(of: .minute, for: now)?.start ?? now
        var entries = [ToolEntry(date: now, doc: doc, itemId: configuration.item?.id)]
        for m in 1...60 {
            entries.append(ToolEntry(date: minuteStart.addingTimeInterval(Double(m) * 60), doc: doc, itemId: configuration.item?.id))
        }
        return Timeline(entries: entries, policy: .atEnd)
    }
}

struct ClockWidgetView: View {
    var entry: ToolEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        let item = entry.itemId.flatMap { entry.doc.item($0) } ?? entry.doc.items(of: .clock).first
        let zones: [ClockZone] = {
            let z = item?.zones ?? []
            return z.isEmpty ? [ClockZone(tz: TimeZone.current.identifier, label: "")] : z
        }()
        let h24 = item?.h24 ?? true
        content(zones: zones, h24: h24, title: item?.displayName ?? ToolKind.clock.title)
            .containerBackground(for: .widget) { WidgetBackground() }
    }

    @ViewBuilder
    private func content(zones: [ClockZone], h24: Bool, title: String) -> some View {
        let now = entry.date
        switch family {
        case .systemMedium:
            VStack(alignment: .leading, spacing: 8) {
                ToolHeader(symbol: "globe.asia.australia", title: title)
                HStack(spacing: 8) {
                    ForEach(Array(zones.prefix(4).enumerated()), id: \.offset) { _, z in
                        VStack(spacing: 3) {
                            Text(verbatim: z.displayName)
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(Palette.secondaryText)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                            Text(verbatim: ClockText.time(now, zone: z.timeZone, h24: h24))
                                .font(.system(size: 24, weight: .heavy, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(Palette.text)
                                .lineLimit(1)
                                .minimumScaleFactor(0.5)
                            Text(verbatim: Self.dayLine(now, z))
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(Palette.muted)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.card))
                    }
                }
                Spacer(minLength: 0)
            }
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                ForEach(Array(zones.prefix(3).enumerated()), id: \.offset) { _, z in
                    HStack {
                        Text(verbatim: z.displayName)
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text(verbatim: ClockText.time(now, zone: z.timeZone, h24: h24))
                            .font(.system(size: 13, weight: .heavy, design: .rounded))
                            .monospacedDigit()
                            .widgetAccentable()
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .accessoryInline:
            let text = zones.prefix(2).map { "\($0.displayName) \(ClockText.time(now, zone: $0.timeZone, h24: h24))" }
            Label {
                Text(verbatim: text.joined(separator: " · "))
            } icon: {
                Image(systemName: "globe")
            }
        default:
            if zones.count == 1, let z = zones.first {
                VStack(alignment: .leading, spacing: 4) {
                    ToolHeader(symbol: "globe.asia.australia", title: z.displayName)
                    Spacer(minLength: 0)
                    Text(verbatim: ClockText.time(now, zone: z.timeZone, h24: h24))
                        .font(.system(size: 40, weight: .heavy, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(Palette.text)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                    Text(verbatim: Self.dayLine(now, z))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Palette.muted)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    ToolHeader(symbol: "globe.asia.australia", title: title)
                    ForEach(Array(zones.prefix(3).enumerated()), id: \.offset) { _, z in
                        HStack(alignment: .firstTextBaseline) {
                            VStack(alignment: .leading, spacing: 0) {
                                Text(verbatim: z.displayName)
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(Palette.text)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                                Text(verbatim: ClockText.day(now, zone: z.timeZone))
                                    .font(.system(size: 9, weight: .medium))
                                    .foregroundStyle(Palette.muted)
                            }
                            Spacer(minLength: 4)
                            Text(verbatim: ClockText.time(now, zone: z.timeZone, h24: h24))
                                .font(.system(size: 17, weight: .heavy, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(Palette.text)
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }

    /// "明天 · +8 小時"
    static func dayLine(_ now: Date, _ z: ClockZone) -> String {
        let off = ClockText.offset(now, zone: z.timeZone)
        let day = ClockText.day(now, zone: z.timeZone)
        return off.isEmpty ? day : "\(day) · \(off)"
    }
}

struct DWBarClockWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "DWBarClock", intent: ClockConfigIntent.self, provider: ClockProvider()) { entry in
            ClockWidgetView(entry: entry)
        }
        .configurationDisplayName("世界時鐘")
        .description("最多 4 個時區的時間。")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline])
    }
}

// MARK: - 番茄鐘

struct PomodoroProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> ToolEntry {
        ToolEntry(date: Date(), doc: ToolsDoc(), itemId: PomodoroStore.defaultId, sample: true)
    }

    func snapshot(for configuration: PomodoroConfigIntent, in context: Context) async -> ToolEntry {
        let doc = await loadDoc(network: false)
        return ToolEntry(date: Date(), doc: doc, itemId: Self.itemId(configuration, doc))
    }

    func timeline(for configuration: PomodoroConfigIntent, in context: Context) async -> Timeline<ToolEntry> {
        let doc = await loadDoc(network: false)
        let now = Date()
        let id = Self.itemId(configuration, doc)
        var entries = [ToolEntry(date: now, doc: doc, itemId: id)]
        // Redraw when the running phase ends ("完成").
        if let e = PomodoroStore.run(id).endsAt, e > now {
            entries.append(ToolEntry(date: e, doc: doc, itemId: id))
        }
        return Timeline(entries: entries, policy: .after(now.addingTimeInterval(3600)))
    }

    /// The chosen one, else the first in the list, else the default 25 / 5.
    static func itemId(_ c: PomodoroConfigIntent, _ doc: ToolsDoc) -> String {
        if let id = c.item?.id, doc.item(id) != nil { return id }
        return doc.items(of: .pomodoro).first?.id ?? PomodoroStore.defaultId
    }
}

struct PomodoroWidgetView: View {
    var entry: ToolEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        let item = PomodoroStore.item(entry.itemId, in: entry.doc) ?? PomodoroStore.defaultItem
        let run = entry.sample ? PomodoroRun() : PomodoroStore.run(item.id)
        content(item: item, run: run)
            .containerBackground(for: .widget) { WidgetBackground() }
    }

    @ViewBuilder
    private func content(item: ToolItem, run: PomodoroRun) -> some View {
        let now = entry.date
        let running = run.isRunning(at: now)
        let finished = run.isFinished(at: now)
        let total = run.duration(item)
        let left = run.secondsLeft(item, now: now)
        switch family {
        case .accessoryCircular:
            Button(intent: PomodoroToggleIntent(widgetId: item.id)) {
                ZStack {
                    AccessoryWidgetBackground()
                    if running, let e = run.endsAt {
                        ProgressView(timerInterval: e.addingTimeInterval(-total)...e, countsDown: true) {
                            EmptyView()
                        } currentValueLabel: {
                            Image(systemName: "pause.fill")
                        }
                        .progressViewStyle(.circular)
                    } else {
                        PercentRing(value: finished ? 0 : left / max(total, 1) * 100, color: .white, thickness: 0.1) {
                            Image(systemName: finished ? "forward.fill" : "play.fill")
                                .font(.system(size: 15, weight: .bold))
                        }
                        .padding(2)
                    }
                }
            }
            .buttonStyle(.plain)
            .widgetAccentable()
        case .accessoryRectangular:
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: "\(item.displayName) · \(run.phaseTitle)")
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                    timeText(run: run, item: item, now: now, size: 22, alignment: .leading)
                    bar(run: run, total: total, left: left, now: now, vibrant: true)
                }
                Button(intent: PomodoroToggleIntent(widgetId: item.id)) {
                    Image(systemName: running ? "pause.fill" : (finished ? "forward.fill" : "play.fill"))
                        .font(.system(size: 16, weight: .bold))
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(Color.white.opacity(0.2)))
                }
                .buttonStyle(.plain)
            }
        default:
            VStack(alignment: .leading, spacing: 6) {
                ToolHeader(symbol: "timer", title: item.displayName,
                           trailing: String(format: String(localized: "第 %1$lld／%2$lld 輪"),
                                            min(run.done + (run.phase == "work" ? 1 : 0), item.rounds), item.rounds))
                Text(verbatim: run.phaseTitle)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(run.phase == "work" ? Palette.accentText : Palette.ok)
                timeText(run: run, item: item, now: now, size: 36, alignment: .leading)
                    .foregroundStyle(Palette.text)
                bar(run: run, total: total, left: left, now: now, vibrant: false)
                Spacer(minLength: 0)
                Button(intent: PomodoroToggleIntent(widgetId: item.id)) {
                    Label {
                        Text(LocalizedStringKey(running ? "暫停" : (finished ? "下一段" : (run.isPaused ? "繼續" : "開始"))))
                    } icon: {
                        Image(systemName: running ? "pause.fill" : (finished ? "forward.fill" : "play.fill"))
                    }
                    .font(.system(size: 13, weight: .heavy))
                    .foregroundStyle(Palette.onAmber)
                    .frame(maxWidth: .infinity)
                    .frame(height: 32)
                    .background(Capsule().fill(Palette.amber))
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private func timeText(run: PomodoroRun, item: ToolItem, now: Date, size: CGFloat, alignment: TextAlignment) -> some View {
        Group {
            if run.isRunning(at: now), let e = run.endsAt {
                Text(timerInterval: now...e, countsDown: true)
                    .multilineTextAlignment(alignment)
            } else if run.isFinished(at: now) {
                Text("完成")
            } else {
                Text(verbatim: PomodoroRun.clock(run.secondsLeft(item, now: now)))
            }
        }
        .font(.system(size: size, weight: .heavy, design: .rounded))
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.6)
    }

    @ViewBuilder
    private func bar(run: PomodoroRun, total: Double, left: Double, now: Date, vibrant: Bool) -> some View {
        if run.isRunning(at: now), let e = run.endsAt {
            ProgressView(timerInterval: e.addingTimeInterval(-total)...e, countsDown: true) {
                EmptyView()
            } currentValueLabel: {
                EmptyView()
            }
            .progressViewStyle(.linear)
            .tint(vibrant ? Color.white : Palette.amber)
        } else {
            QuotaBar(value: run.isFinished(at: now) ? 0 : left / max(total, 1) * 100,
                     color: vibrant ? .white : Palette.amber, height: 5)
        }
    }
}

struct DWBarPomodoroWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "DWBarPomodoro", intent: PomodoroConfigIntent.self, provider: PomodoroProvider()) { entry in
            PomodoroWidgetView(entry: entry)
        }
        .configurationDisplayName("番茄鐘")
        .description("專注和休息的計時器，在小工具上就能開始和暫停。")
        .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular])
    }
}

// MARK: - 年度進度

struct ProgressProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> ToolEntry { ToolSamples.entry(.progress) }

    func snapshot(for configuration: ProgressConfigIntent, in context: Context) async -> ToolEntry {
        let doc = await loadDoc(network: false)
        return ToolEntry(date: Date(), doc: doc, itemId: configuration.item?.id)
    }

    func timeline(for configuration: ProgressConfigIntent, in context: Context) async -> Timeline<ToolEntry> {
        let doc = await loadDoc(network: true)
        let now = Date()
        let item = ProgressWidgetView.item(doc, configuration.item?.id)
        let entries = ProgressMath.refreshDates(item, from: now).map {
            ToolEntry(date: $0, doc: doc, itemId: configuration.item?.id)
        }
        return Timeline(entries: entries, policy: .atEnd)
    }
}

struct ProgressWidgetView: View {
    var entry: ToolEntry
    @Environment(\.widgetFamily) private var family

    /// The chosen progress, else the first, else this year.
    static func item(_ doc: ToolsDoc, _ id: String?) -> ToolItem {
        if let id, let i = doc.item(id), i.kind == .progress { return i }
        return doc.items(of: .progress).first ?? ToolItem(kind: .progress)
    }

    var body: some View {
        let item = Self.item(entry.doc, entry.itemId)
        content(item)
            .containerBackground(for: .widget) { WidgetBackground() }
    }

    @ViewBuilder
    private func content(_ item: ToolItem) -> some View {
        let now = entry.date
        let f = ProgressMath.fraction(item, now: now)
        let label = ProgressMath.label(item, now: now)
        switch family {
        case .accessoryCircular:
            SwiftUI.Gauge(value: f ?? 0) {
                EmptyView()
            } currentValueLabel: {
                Text(verbatim: f.map { "\(Int(($0 * 100).rounded(.down)))" } ?? "–")
                    .monospacedDigit()
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .widgetAccentable()
        case .accessoryInline:
            Label {
                Text(verbatim: String(format: String(localized: "%1$@ 已過 %2$@"), label, ProgressMath.percentText(f)))
            } icon: {
                Image(systemName: "chart.bar.fill")
            }
        default:
            VStack(alignment: .leading, spacing: 6) {
                ToolHeader(symbol: "chart.bar.fill", title: label)
                PercentRing(value: (f ?? 0) * 100, color: Palette.amber, thickness: 0.12) {
                    Text(verbatim: ProgressMath.percentText(f))
                        .font(.system(size: 22, weight: .heavy, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(Palette.text)
                        .minimumScaleFactor(0.5)
                        .padding(10)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                if let left = Self.daysLeft(item, now: now) {
                    Text(verbatim: String(format: String(localized: "還剩 %lld 天"), left))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Palette.muted)
                        .frame(maxWidth: .infinity)
                }
            }
        }
    }

    /// Whole days left in the period (nil for 今天).
    static func daysLeft(_ item: ToolItem, now: Date) -> Int? {
        guard item.period != "day", let i = ProgressMath.interval(item, now: now) else { return nil }
        return max(0, DayString.days(from: now, to: i.end, calendar: DayString.calendar))
    }
}

struct DWBarProgressWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "DWBarProgress", intent: ProgressConfigIntent.self, provider: ProgressProvider()) { entry in
            ProgressWidgetView(entry: entry)
        }
        .configurationDisplayName("年度進度")
        .description("今年、本月、本週或今天已經過了多少。")
        .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryInline])
    }
}
