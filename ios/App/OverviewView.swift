import SwiftUI

/// 總覽: whether the devices are synced, the AI that runs out first, every AI's quota, and
/// the batteries.
struct OverviewView: View {
    @EnvironmentObject private var model: AppModel
    @State private var detail: DetailRef?
    /// The sidebar layout has no tab bar; its avatar button selects 設定 there instead.
    var showsAccountButton = true

    struct DetailRef: Identifiable { var id: String }

    var body: some View {
        TimelineView(.everyMinute) { ctx in
            content(now: ctx.date)
        }
        .background(Palette.page.ignoresSafeArea())
        .navigationTitle(Text("總覽"))
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            if showsAccountButton {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        model.tab = .settings
                    } label: {
                        AccountBadge(email: model.session?.account.email, size: 34)
                    }
                    .accessibilityLabel(Text("帳號與設定"))
                }
            }
        }
        .refreshable { await Task { await model.refresh() }.value }
        .task {
            guard let a = StoreShots.detail, let e = model.entries.first(where: { $0.agent.agent == a }), showsAccountButton else { return }
            if UIDevice.current.userInterfaceIdiom == .phone, UIScreen.main.bounds.width < 600 { detail = DetailRef(id: e.id) }
        }
        .sheet(item: $detail) { ref in
            AIDetailSheet(entryId: ref.id)
                .environmentObject(model)
        }
    }

    private func content(now: Date) -> some View {
        let entries = model.entries
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                SyncStatusLine(now: now)
                if let e = model.error {
                    Label(e, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(Palette.secondaryText)
                        .card(padding: 14)
                }
                if let state = model.state, let low = state.lowestWindow(at: now) {
                    Button {
                        detail = DetailRef(id: low.slice.entry.id)
                    } label: {
                        HeroCard(slice: low.slice, window: low.window, now: now)
                    }
                    .buttonStyle(.plain)
                }
                if entries.isEmpty {
                    EmptyUsageCard()
                } else {
                    HStack(alignment: .firstTextBaseline) {
                        Text("AI 額度")
                            .font(.title3.weight(.heavy))
                            .foregroundStyle(Palette.heading)
                        Spacer()
                        Text("剩餘")
                            .font(.subheadline)
                            .foregroundStyle(Palette.muted)
                    }
                    .padding(.top, 4)
                    .accessibilityAddTraits(.isHeader)
                    ForEach(entries) { e in
                        Button {
                            detail = DetailRef(id: e.id)
                        } label: {
                            AIRow(entry: e, now: now)
                        }
                        .buttonStyle(.plain)
                    }
                }
                BatteryStrip()
                DisclaimerText()
                    .padding(.top, 4)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
            .readableColumn()
        }
    }
}

/// "● 3 台裝置已同步 · 剛剛更新", or what is wrong.
struct SyncStatusLine: View {
    @EnvironmentObject private var model: AppModel
    var now: Date

    var body: some View {
        let online = model.state?.devices.filter { $0.isOnline(at: now) }.count ?? 0
        HStack(spacing: 6) {
            if model.loading {
                ProgressView().controlSize(.mini)
            } else {
                StatusDot(online: online > 0 && model.error == nil, size: 8)
            }
            Text(verbatim: line(online: online))
                .font(.subheadline)
                .foregroundStyle(Palette.secondaryText)
                .lineLimit(2)
        }
        .accessibilityElement(children: .combine)
    }

    private func line(online: Int) -> String {
        let synced = String(format: String(localized: "%lld 台裝置已同步"), online)
        guard let f = model.lastFetch else {
            return model.loading ? String(localized: "讀取中…") : synced
        }
        let when = now.timeIntervalSince(f) < 60
            ? String(localized: "剛剛更新")
            : String(format: String(localized: "%@更新"), Names.ago(f, now: now))
        return "\(synced) · \(when)"
    }
}

/// "最快用完": the one window, across every AI, with the least left.
struct HeroCard: View {
    private static let percentSign = "%"
    var slice: AISlice
    var window: UsageWindow
    var now: Date

    var body: some View {
        let left = window.left(at: now)
        let color = Palette.color(Level(remaining: left))
        VStack(alignment: .leading, spacing: 12) {
            Text("最快用完")
                .font(.subheadline.weight(.heavy))
                .foregroundStyle(Palette.accentText)
            HStack(alignment: .center, spacing: 14) {
                AgentLogo(agent: slice.agent.agent)
                    .frame(width: 48, height: 48)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: slice.name)
                        .font(.title3.weight(.heavy))
                        .foregroundStyle(Palette.text)
                        .lineLimit(1)
                    if let g = slice.groupName {
                        GroupTag(text: g)
                    }
                    Text(verbatim: subtitle)
                        .font(.subheadline)
                        .foregroundStyle(Palette.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 0) {
                    Text(verbatim: "\(Int(left.rounded()))")
                        .font(.system(.largeTitle, design: .rounded).weight(.heavy))
                        .monospacedDigit()
                        .foregroundStyle(color)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    Text("\(Self.percentSign) 剩餘")
                        .font(.caption)
                        .foregroundStyle(Palette.muted)
                }
            }
            QuotaBar(value: left, color: color, height: 12)
        }
        .card(padding: 18, fill: Palette.raised)
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(Palette.outline, lineWidth: 1.5))
        .accessibilityElement(children: .combine)
    }

    private var subtitle: String {
        if let r = window.resetText(at: now) { return "\(window.quotaName) · \(r)" }
        return window.quotaName
    }
}

/// One AI: icon, name, plan, its model group when it has several, the big number (5-hour
/// window left, by level), and the 5-hour and weekly bars.
struct AIRow: View {
    var entry: AIEntry
    var now: Date
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let slice = entry.tightestSlice(at: now)
        let a = slice.agent
        let g = Gauge(a, now: now)
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                AgentLogo(agent: a.agent)
                    .frame(width: 40, height: 40)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(verbatim: entry.displayName)
                            .font(.headline)
                            .foregroundStyle(Palette.text)
                            .lineLimit(1)
                        if let plan = a.plan { PlanChip(plan: plan) }
                    }
                    if entry.isGrouped, let gname = slice.groupName {
                        GroupTag(text: gname)
                    }
                }
                Spacer(minLength: 6)
                PercentLabel(value: g.main, color: g.blocked ? Palette.muted : Palette.color(g.level), instead: a.balanceText)
            }
            if a.balanceText != nil {
                Text(verbatim: a.notice ?? String(localized: "API 餘額"))
                    .font(.caption)
                    .foregroundStyle(Palette.muted)
            } else if a.ok {
                bars(a, g)
                if g.blocked {
                    Text("每週額度已用完，要等每週重置後才能再用")
                        .font(.caption)
                        .foregroundStyle(Palette.muted)
                }
            } else {
                Text(verbatim: a.notice ?? String(localized: "沒有資料"))
                    .font(.caption)
                    .foregroundStyle(Palette.muted)
            }
        }
        .card()
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text("查看詳情"))
    }

    @ViewBuilder
    private func bars(_ a: Agent, _ g: Gauge) -> some View {
        let primary = a.primaryWindow
        let weekly = a.weeklyWindow
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 10))
        layout {
            if let primary {
                HStack(spacing: 8) {
                    Text(verbatim: primary.displayName)
                        .font(.caption)
                        .foregroundStyle(Palette.muted)
                        .fixedSize()
                    QuotaBar(value: primary.left(at: now), color: g.blocked ? Palette.off : (primary.isLong ? Palette.weekly : Palette.color(g.level)), height: 8)
                }
            }
            if let weekly {
                HStack(spacing: 8) {
                    Text(verbatim: weekly.displayName)
                        .font(.caption)
                        .foregroundStyle(Palette.muted)
                        .fixedSize()
                    WeeklyBar(value: weekly.left(at: now), height: 8)
                    Text(verbatim: "\(Int(weekly.left(at: now).rounded()))%")
                        .font(.subheadline.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(Palette.secondaryText)
                        .fixedSize()
                }
            }
        }
    }
}

/// Signed in, but no computer has reported anything yet.
struct EmptyUsageCard: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("還沒有電腦回報用量", systemImage: "laptopcomputer.and.arrow.down")
                .font(.headline)
                .foregroundStyle(Palette.text)
            Text("在電腦上打開 DW Bar，用同一個帳號登入，用量就會出現在這裡。")
                .font(.subheadline)
                .foregroundStyle(Palette.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            if model.phase == .signedIn {
                NavigationLink {
                    DeepSeekView()
                } label: {
                    Label("在這台裝置登入 DeepSeek", systemImage: "key")
                        .font(.subheadline.weight(.bold))
                }
                .padding(.top, 4)
            }
            if model.loading {
                ProgressView()
            }
        }
        .card()
    }
}

/// 裝置電量: every device's battery (computers, iPhones, iPads) and each Bluetooth device, as chips.
struct BatteryStrip: View {
    @EnvironmentObject private var model: AppModel

    struct Chip: Identifiable {
        var id: String
        var name: String
        var value: String
        var color: Color
        var charging = false
        var saver = false
    }

    var body: some View {
        let chips = makeChips()
        if !chips.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("裝置電量")
                    .font(.title3.weight(.heavy))
                    .foregroundStyle(Palette.heading)
                    .accessibilityAddTraits(.isHeader)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(chips) { c in
                            HStack(spacing: 10) {
                                Text(verbatim: c.name)
                                    .foregroundStyle(Palette.text)
                                    .lineLimit(1)
                                if c.charging {
                                    ChargingBolt(size: 12)
                                }
                                Text(verbatim: c.value)
                                    .fontWeight(.heavy)
                                    .monospacedDigit()
                                    .foregroundStyle(c.color)
                                    .lowPowerLabel(c.saver, c.value)
                            }
                            .font(.subheadline)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                            .background(Capsule().fill(Palette.card))
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
            }
            .padding(.top, 4)
        }
    }

    private func makeChips() -> [Chip] {
        var out: [Chip] = []
        let now = Date()
        let devices = model.state?.sortedDevices ?? []
        for d in devices where d.id != model.deviceId {
            if !d.hasFreshBattery(at: now) {
                // Offline: its battery is old, so say 斷線 instead of a number.
                if d.isComputer ? d.snapshot != nil : d.snapshot?.battery != nil {
                    out.append(Chip(id: d.id, name: d.name, value: String(localized: "斷線"), color: Palette.muted))
                }
            } else if let b = d.snapshot?.battery {
                out.append(Chip(id: d.id, name: d.name, value: "\(b.percent)%", color: Palette.color(b.level), charging: b.charging, saver: b.isSaving))
            } else if d.isComputer, d.snapshot != nil {
                out.append(Chip(id: d.id, name: d.name, value: String(localized: "接電源"), color: Palette.ok))
            }
        }
        let online = Set(devices.filter { $0.isOnline(at: now) }.map(\.id))
        // Only Bluetooth devices read by a device that is online now.
        for item in model.state?.bluetooth() ?? [] where online.contains(item.sourceId) {
            if let p = item.device.percent {
                out.append(Chip(id: item.id, name: item.device.name, value: "\(p)%", color: Palette.color(Level(remaining: Double(p))), charging: item.device.charging == true))
            }
        }
        if let b = model.localBattery {
            out.append(Chip(id: "this-device", name: model.thisDeviceName, value: "\(b.percent)%", color: Palette.color(b.level), charging: b.charging, saver: b.isSaving))
        }
        return out
    }
}
