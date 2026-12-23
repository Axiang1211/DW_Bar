import SwiftUI

struct WatchRootView: View {
    @EnvironmentObject private var model: WatchModel

    var body: some View {
        #if DEBUG
        if let shot = UserDefaults.standard.string(forKey: "dwgallery") {
            FaceGallery(part: shot)
        } else {
            main
        }
        #else
        main
        #endif
    }

    @ViewBuilder
    private var main: some View {
        switch model.phase {
        case .signedIn, .demo:
            TimelineView(.everyMinute) { ctx in
                TabView(selection: $model.page) {
                    NavigationStack { WatchOverview(now: ctx.date) }.tag(WatchPage.overview)
                    NavigationStack { WatchBatteryPage(now: ctx.date) }.tag(WatchPage.battery)
                    NavigationStack { WatchAIPage(now: ctx.date) }.tag(WatchPage.ai)
                }
                .tabViewStyle(.verticalPage)
            }
            .tint(Palette.accent)
        case .connecting:
            ConnectView(message: nil)
        case .disconnected(let why):
            ConnectView(message: why)
        }
    }
}

/// Before the watch has the account: it comes from the iPhone app, nothing to type here.
struct ConnectView: View {
    @EnvironmentObject private var model: WatchModel
    var message: String?

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                LogoPlate(size: 52)
                if let message {
                    Text(verbatim: message)
                        .font(.footnote)
                        .foregroundStyle(Palette.secondaryText)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    Button {
                        Task { await model.connect() }
                    } label: {
                        Text("連接 iPhone").fontWeight(.bold)
                    }
                    .tint(Palette.accent)
                } else {
                    ProgressView()
                    Text("正在連接 iPhone…")
                        .font(.footnote)
                        .foregroundStyle(Palette.secondaryText)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 8)
        }
    }
}

// MARK: - 總覽

/// Everything in one look: the batteries and the AIs that run out first.
struct WatchOverview: View {
    @EnvironmentObject private var model: WatchModel
    var now: Date

    var body: some View {
        let batteries = model.batteries(at: now).filter { $0.percent != nil }
        let ais = model.state?.watchTopAIs(now: now) ?? []
        VStack(spacing: 6) {
            section("電量", page: .battery, empty: batteries.isEmpty) {
                BatteryRowFace(batteries: Array(batteries.prefix(4)))
            }
            section("AI", page: .ai, empty: ais.isEmpty) {
                HStack(alignment: .top, spacing: 6) {
                    ForEach(ais.prefix(4)) { s in
                        VStack(spacing: 2) {
                            DualRing(agent: s.agent, now: now)
                            Text(verbatim: s.remaining(at: now).map { "\(Int($0.rounded()))%" } ?? "–")
                                .font(.system(size: 13, weight: .heavy, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(Palette.text)
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                        }
                        .frame(maxWidth: 46)
                        .frame(maxWidth: .infinity)
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel(Text(verbatim: s.fullName))
                    }
                }
            }
        }
        .padding(.horizontal, 4)
        .padding(.bottom, 10)
        .ignoresSafeArea(edges: .bottom)
        .navigationTitle(Text("總覽"))
        .containerBackground(Palette.page, for: .tabView)
    }

    private func section<C: View>(_ title: LocalizedStringKey, page: WatchPage, empty: Bool, @ViewBuilder content: () -> C) -> some View {
        Button {
            withAnimation { model.page = page }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Palette.accentText)
                if empty {
                    Text(model.loading ? "讀取中…" : "還沒有資料")
                        .font(.footnote)
                        .foregroundStyle(Palette.muted)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    content()
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Palette.card))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 電量

struct WatchBatteryPage: View {
    @EnvironmentObject private var model: WatchModel
    var now: Date

    var body: some View {
        let all = model.batteries(at: now)
        ScrollView {
            VStack(spacing: 6) {
                if all.isEmpty { EmptyNote() }
                ForEach(all) { BatteryRow(battery: $0, now: now) }
                UpdatedLine(now: now)
            }
            .padding(.horizontal, 4)
        }
        .navigationTitle(Text("電量"))
        .containerBackground(Palette.page, for: .tabView)
    }
}

struct BatteryRow: View {
    var battery: WatchBattery
    var now: Date

    var body: some View {
        HStack(spacing: 8) {
            DeviceSymbol(name: battery.symbol)
                .frame(width: 22, height: 22)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 4) {
                    Text(verbatim: battery.name)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Palette.text)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Spacer(minLength: 2)
                    if battery.charging { ChargingBolt(size: 11) }
                    if let p = battery.percent {
                        Text(verbatim: "\(p)%")
                            .font(.system(size: 17, weight: .heavy, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(battery.color)
                            .lowPowerLabel(battery.saving, "\(p)%")
                    } else {
                        Text("斷線")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Palette.muted)
                    }
                }
                QuotaBar(value: battery.percent.map(Double.init), color: battery.color, height: 7)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.card))
        .accessibilityElement(children: .combine)
    }
}

// MARK: - AI

struct WatchAIPage: View {
    @EnvironmentObject private var model: WatchModel
    var now: Date

    var body: some View {
        let all = model.state?.slices() ?? []
        ScrollView {
            VStack(spacing: 6) {
                if all.isEmpty { EmptyNote() }
                ForEach(all) { s in
                    NavigationLink {
                        WatchAIDetail(slice: s, now: now)
                    } label: {
                        AIRow(slice: s, now: now)
                    }
                    .buttonStyle(.plain)
                }
                UpdatedLine(now: now)
            }
            .padding(.horizontal, 4)
        }
        .navigationTitle(Text("AI 用量"))
        .containerBackground(Palette.page, for: .tabView)
    }
}

struct AIRow: View {
    var slice: AISlice
    var now: Date

    var body: some View {
        let g = Gauge(slice.agent, now: now)
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                AgentLogo(agent: slice.agent.agent).frame(width: 24, height: 24)
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: slice.name)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Palette.text)
                    if let group = slice.groupShort {
                        Text(verbatim: group)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Palette.muted)
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                Spacer(minLength: 2)
                BigPercent(value: g.effective, size: 20, color: Palette.color(g.level))
            }
            QuotaBar(value: g.mode == .laps ? g.long : g.short, color: Palette.color(g.level), height: 8)
            if g.mode == .split { WeeklyBar(value: g.long, height: 4) }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.card))
        .accessibilityElement(children: .combine)
    }
}

/// Each quota of one AI, and when it comes back.
struct WatchAIDetail: View {
    var slice: AISlice
    var now: Date

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if let g = slice.groupName {
                    Text(verbatim: g).font(.footnote).foregroundStyle(Palette.muted)
                }
                if !slice.agent.ok, let n = slice.agent.notice {
                    Text(verbatim: n).font(.footnote).foregroundStyle(Palette.secondaryText)
                }
                ForEach(Array(slice.agent.windows.enumerated()), id: \.offset) { _, w in
                    let left = w.left(at: now)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(verbatim: w.quotaName).font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.text)
                            Spacer(minLength: 4)
                            BigPercent(value: left, size: 18, color: w.isLong && slice.agent.shortWindow != nil ? Palette.weekly : Palette.color(Level(remaining: left)))
                        }
                        QuotaBar(value: left, color: w.isLong && slice.agent.shortWindow != nil ? Palette.weekly : Palette.color(Level(remaining: left)), height: 8)
                        if let r = w.resetText(at: now) {
                            Text(verbatim: r).font(.system(size: 12)).foregroundStyle(Palette.muted)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
                if let s = slice.entry.sources.first {
                    Text(verbatim: "\(s.deviceName) · \(Names.ago(s.updatedDate, now: now))")
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.muted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 6)
        }
        .navigationTitle(Text(verbatim: slice.name))
        .background(Palette.page.ignoresSafeArea())
    }
}

// MARK: - Pieces

struct EmptyNote: View {
    @EnvironmentObject private var model: WatchModel

    var body: some View {
        Text(model.loading ? "讀取中…" : "還沒有資料")
            .font(.footnote)
            .foregroundStyle(Palette.muted)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 20)
    }
}

/// When the numbers were read; tapping reads them again.
struct UpdatedLine: View {
    @EnvironmentObject private var model: WatchModel
    var now: Date

    var body: some View {
        Button {
            Task { await model.refresh() }
        } label: {
            HStack(spacing: 4) {
                if model.loading { ProgressView().controlSize(.mini).frame(width: 12, height: 12) } else { Image(systemName: "arrow.clockwise") }
                Text(verbatim: line)
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Palette.muted)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
        }
        .buttonStyle(.plain)
        .disabled(model.phase == .demo)
    }

    private var line: String {
        if model.phase == .demo { return String(localized: "示範中") }
        if let e = model.error { return e }
        guard let f = model.lastFetch else { return String(localized: "讀取中…") }
        // The reading can be a few seconds newer than the minute the page was drawn for.
        return String(format: String(localized: "%@更新"), Names.ago(f, now: max(now, f)))
    }
}
