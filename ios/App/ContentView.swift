import SwiftUI
import UniformTypeIdentifiers

/// Picks the layout by the available width, not by the device (Apple's guidance for iPhone Duo):
/// * compact width (iPhone, iPhone Duo closed, a narrow Split View window): the iPhone list;
/// * regular width (iPad, iPhone Duo open): the iPad layout, a sidebar with the details beside it.
/// Folding or unfolding switches between the two on its own; the data and the pairing stay the same.
/// Bars and the Back button stay in the system's places, so on iPhone Duo they move to the side
/// with the system controls when the system puts them there.
struct ContentView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var body: some View {
        Group {
            if horizontalSizeClass == .regular && model.pairing != nil {
                WideUsageView()
            } else {
                NavigationStack {
                    if model.pairing == nil {
                        OnboardingView()
                    } else {
                        UsageListView()
                    }
                }
            }
        }
        .alert(model.notice ?? "", isPresented: Binding(get: { model.notice != nil }, set: { if !$0 { model.notice = nil } })) {
            Button("好") { model.notice = nil }
        }
        .tint(Palette.accent)
    }
}

extension AppModel {
    /// The title of the usage list: the paired computer's name.
    var listTitle: String {
        if pairing?.isDemo == true { return String(localized: "示範") }
        if let name = pairing?.name, !name.isEmpty { return name }
        return "DW Bar"
    }
}

/// The options menu in the toolbar. It has a title and a symbol so that the system can show it
/// on the side bar of iPhone Duo and in the overflow menu (Apple: give every toolbar item both, and
/// keep the ellipsis symbol for the system's overflow menu).
struct OptionsMenu: View {
    @EnvironmentObject private var model: AppModel
    @Binding var confirmUnpair: Bool

    var body: some View {
        Menu {
            Button("重新整理", systemImage: "arrow.clockwise") { Task { await model.refresh() } }
            Button("取消配對", systemImage: "trash", role: .destructive) { confirmUnpair = true }
        } label: {
            Label("選項", systemImage: "gearshape")
        }
    }
}

// MARK: - Not paired yet

struct OnboardingView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                Image("DWLogo")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 120, height: 120)
                    .padding(.top, 30)
                VStack(spacing: 8) {
                    Text("把 AI 用量放上主畫面")
                        .font(.title2.weight(.bold))
                    Text("DW Bar 會把電腦上讀到的用量加密後傳到這台裝置，顯示在小組件裡。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                VStack(alignment: .leading, spacing: 14) {
                    Step(n: 1, text: "在電腦上打開 DW Bar → 設定 → iPhone，打開「同步到 iPhone」。")
                    Step(n: 2, text: "用相機掃描電腦上的 QR Code，點跳出的連結。")
                    Step(n: 3, text: "長按主畫面 → 編輯 → 加入小工具 → DW Bar。")
                }
                .padding(18)
                .background(RoundedRectangle(cornerRadius: 18).fill(Color(.secondarySystemBackground)))
                VStack(spacing: 10) {
                    Text("或在電腦上複製配對連結，再按「貼上」。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    // The system Paste button reads the clipboard only when tapped, so iOS
                    // doesn't ask "Allow Paste?".
                    PasteButton(supportedContentTypes: [.url, .plainText]) { providers in
                        Task { @MainActor in
                            model.pasted(await Self.pastedText(providers))
                        }
                    }
                    .buttonBorderShape(.capsule)
                    .labelStyle(.titleAndIcon)
                    .controlSize(.large)
                    Button("先看示範") { model.pair(.demo) }
                        .controlSize(.large)
                }
                Text("DW Bar 是獨立開發的非官方工具，與 Anthropic、OpenAI、Google 等 AI 服務沒有關聯；各服務的名稱與圖示屬於其公司。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            // Keep the column readable on iPad.
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24)
            .padding(.bottom, 30)
        }
    }

    /// The first URL or text the Paste button handed over.
    static func pastedText(_ providers: [NSItemProvider]) async -> String? {
        for p in providers {
            if p.canLoadObject(ofClass: URL.self) {
                let url: URL? = await withCheckedContinuation { c in
                    _ = p.loadObject(ofClass: URL.self) { value, _ in c.resume(returning: value) }
                }
                if let url { return url.absoluteString }
            }
            if p.canLoadObject(ofClass: String.self) {
                let text: String? = await withCheckedContinuation { c in
                    _ = p.loadObject(ofClass: String.self) { value, _ in c.resume(returning: value) }
                }
                if let text { return text }
            }
        }
        return nil
    }

    struct Step: View {
        var n: Int
        var text: LocalizedStringKey

        var body: some View {
            HStack(alignment: .top, spacing: 12) {
                Text("\(n)")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(Palette.accent))
                Text(text).font(.subheadline)
            }
        }
    }
}

// MARK: - Paired

struct UsageListView: View {
    @EnvironmentObject private var model: AppModel
    @State private var confirmUnpair = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        List {
            if let s = model.snapshot {
                Section {
                    ComputerRow(snapshot: s)
                }
                Section {
                    ForEach(s.agents) { a in AgentRow(agent: a) }
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        if model.pairing?.isDemo == true {
                            Text("這是示範資料。配對電腦後就會顯示你的用量。")
                        } else {
                            Text("用量在電腦上加密，只有配對的裝置解得開。")
                        }
                        Text("DW Bar 是獨立開發的非官方工具，與 Anthropic、OpenAI、Google 等 AI 服務沒有關聯；各服務的名稱與圖示屬於其公司。")
                    }
                }
            } else {
                Section {
                    if model.loading {
                        HStack { ProgressView(); Text("讀取中…").foregroundStyle(.secondary) }
                    } else {
                        Text(model.error ?? String(localized: "等待電腦同步…"))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if let e = model.error, model.snapshot != nil {
                Section { Label(e, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary) }
            }
        }
        .navigationTitle(model.listTitle)
        .refreshable { await model.refresh() }
        .task { await model.refresh() }
        .onChange(of: scenePhase) { _, phase in
            // Back from the background: show the latest, not what was there when it left.
            if phase == .active { Task { await model.refresh() } }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                OptionsMenu(confirmUnpair: $confirmUnpair)
            }
        }
        .confirmationDialog("取消配對這台電腦？", isPresented: $confirmUnpair, titleVisibility: .visible) {
            Button("取消配對", role: .destructive) { model.unpair() }
        }
    }
}

struct ComputerRow: View {
    var snapshot: SyncSnapshot

    var body: some View {
        HStack(spacing: 14) {
            if let b = snapshot.battery {
                BatteryRing(battery: b, os: snapshot.device.os).frame(width: 52, height: 52)
            } else {
                Image(systemName: snapshot.device.os == "macos" ? "laptopcomputer" : "pc")
                    .font(.title)
                    .frame(width: 52, height: 52)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(snapshot.device.name).font(.headline)
                HStack(spacing: 6) {
                    Circle().fill(snapshot.isStale() ? Color.secondary : Palette.ok).frame(width: 7, height: 7)
                    Text(snapshot.isStale() ? String(localized: "電腦離線") : String(localized: "電腦在線上"))
                    Text("·")
                    Text(snapshot.updated, style: .relative)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            if let b = snapshot.battery {
                VStack(alignment: .trailing) {
                    Text("\(b.percent)%").font(.title3.weight(.bold)).monospacedDigit()
                    if b.charging {
                        Label("充電中", systemImage: "bolt.fill").font(.caption).foregroundStyle(Palette.ok)
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }
}

struct AgentRow: View {
    var agent: Agent

    var body: some View {
        // Redraw every minute so countdowns move and a passed reset shows as reset.
        TimelineView(.everyMinute) { ctx in
            row(now: ctx.date)
        }
    }

    private func row(now: Date) -> some View {
        let g = Gauge(agent, now: now)
        return HStack(alignment: .top, spacing: 14) {
            DWRing(agent: agent, now: now).frame(width: 52, height: 52)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(agent.name).font(.headline)
                    if let plan = agent.plan {
                        Text(plan)
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color(.tertiarySystemFill)))
                    }
                    Spacer()
                    Text(g.main.map { "\(Int($0.rounded()))%" } ?? "–")
                        .font(.title3.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(g.blocked ? .secondary : .primary)
                }
                if agent.ok {
                    if g.blocked {
                        Text("每週額度已用完，要等每週重置後才能再用")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(Array(agent.windows.enumerated()), id: \.offset) { _, w in
                        HStack {
                            Text(windowName(w)).font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            if w.hasReset(at: now) {
                                Text("已重置")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else if let c = Countdown.text(until: w.resetDate, now: now) {
                                Text(String(format: String(localized: "%@後重置"), c))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Text(String(format: String(localized: "剩 %lld%%"), Int(w.left(at: now).rounded())))
                                .font(.caption.weight(.semibold))
                                .monospacedDigit()
                        }
                        WindowBar(window: w, now: now, color: w.isLong && g.mode == .split ? Palette.weekly : Palette.color(Level(remaining: w.left(at: now))))
                    }
                } else {
                    Text(agent.notice ?? String(localized: "沒有資料"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 6)
    }

    private func windowName(_ w: UsageWindow) -> String {
        switch w.period {
        case "five_hour": return String(localized: "5 小時")
        case "day": return String(localized: "每日")
        case "week": return String(localized: "每週")
        case "month": return String(localized: "本期")
        default: return w.label
        }
    }

    struct WindowBar: View {
        var window: UsageWindow
        var now: Date
        var color: Color

        var body: some View {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Palette.track)
                    Capsule().fill(color).frame(width: geo.size.width * window.left(at: now) / 100)
                }
            }
            .frame(height: 6)
        }
    }
}
