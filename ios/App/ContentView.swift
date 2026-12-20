import SwiftUI
import UIKit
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
            VStack(spacing: 20) {
                Image("DWLogo")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 96, height: 96)
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .shadow(color: Palette.purple.opacity(0.2), radius: 10, x: 0, y: 8)
                    .padding(.top, 30)
                    .accessibilityHidden(true)
                VStack(spacing: 6) {
                    Text("把 AI 用量放上主畫面")
                        .font(.system(size: 22, weight: .black))
                        .foregroundStyle(Palette.heading)
                        .multilineTextAlignment(.center)
                    Text("DW Bar 會把電腦上讀到的用量加密後傳到這台裝置，顯示在小組件裡。")
                        .font(.subheadline)
                        .foregroundStyle(Palette.muted)
                        .multilineTextAlignment(.center)
                }
                VStack(alignment: .leading, spacing: 12) {
                    Step(n: 1, text: "在電腦打開 DW Bar → 設定 → iPhone，打開「同步到 iPhone」。")
                    Step(n: 2, text: "用相機掃描電腦上的 QR Code，點跳出的連結。")
                    Step(n: 3, text: "長按主畫面 → 編輯 → 加入小工具 → DW Bar。")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Palette.card))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Palette.border, lineWidth: 1))
                VStack(spacing: 10) {
                    Text("或在電腦上複製配對連結，再按「貼上」。")
                        .font(.footnote)
                        .foregroundStyle(Palette.muted)
                        .multilineTextAlignment(.center)
                    // The system paste control reads the clipboard only when tapped, so iOS
                    // doesn't ask "Allow Paste?". Amber with purple text, as the primary button.
                    AmberPasteButton { providers in
                        Task { @MainActor in
                            model.pasted(await Self.pastedText(providers))
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    Button {
                        model.pair(.demo)
                    } label: {
                        Text("先看示範")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(Palette.heading)
                            .padding(.vertical, 8)
                            .padding(.horizontal, 16)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Text("DW Bar 是獨立開發的非官方工具，與 Anthropic、OpenAI、Google 等 AI 服務沒有關聯；各服務的名稱與圖示屬於其公司。")
                    .font(.caption2)
                    .foregroundStyle(Palette.muted)
                    .multilineTextAlignment(.center)
            }
            // Keep the column readable on iPad.
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 22)
            .padding(.bottom, 30)
        }
        .background(Palette.page.ignoresSafeArea())
    }

    /// The first URL or text the paste control handed over.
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
            HStack(alignment: .top, spacing: 10) {
                Text(verbatim: "\(n)")
                    .font(.system(size: 13, weight: .heavy, design: .rounded))
                    .foregroundStyle(Palette.onAmber)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(Palette.amber))
                Text(text)
                    .font(.subheadline)
                    .foregroundStyle(Palette.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
            }
        }
    }
}

/// The system paste control (UIPasteControl, the same secure control as SwiftUI's PasteButton)
/// styled as DW Bar's primary button: amber capsule with purple text. Its title is set by the
/// system ("Paste" / 「貼上」) and can't be changed; the line above it explains what to copy.
struct AmberPasteButton: UIViewRepresentable {
    var onPaste: ([NSItemProvider]) -> Void

    func makeCoordinator() -> PasteTarget {
        PasteTarget()
    }

    func makeUIView(context: Context) -> UIPasteControl {
        var config = UIPasteControl.Configuration()
        config.displayMode = .iconAndLabel
        config.cornerStyle = .capsule
        config.baseBackgroundColor = UIColor(hex: 0xF8A628)
        config.baseForegroundColor = UIColor(hex: 0x32226B)
        let control = UIPasteControl(configuration: config)
        context.coordinator.onPaste = onPaste
        control.target = context.coordinator
        return control
    }

    func updateUIView(_ uiView: UIPasteControl, context: Context) {
        context.coordinator.onPaste = onPaste
    }

    /// Receives what the control pasted: a pairing link (URL or text).
    @MainActor
    final class PasteTarget: NSObject, UIPasteConfigurationSupporting {
        var onPaste: ([NSItemProvider]) -> Void = { _ in }
        var pasteConfiguration: UIPasteConfiguration? = UIPasteConfiguration(
            acceptableTypeIdentifiers: [UTType.url.identifier, UTType.plainText.identifier]
        )

        func paste(itemProviders: [NSItemProvider]) {
            onPaste(itemProviders)
        }
    }
}

// MARK: - Paired

struct UsageListView: View {
    @EnvironmentObject private var model: AppModel
    @State private var confirmUnpair = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                UsageHeader(snapshot: model.snapshot)
                if let s = model.snapshot {
                    DeviceCard(snapshot: s, showStatus: false)
                    ForEach(s.agents) { a in AgentCard(agent: a) }
                    if let e = model.error {
                        ErrorCard(text: e)
                    }
                    DisclaimerText(demo: model.pairing?.isDemo == true)
                        .padding(.horizontal, 4)
                        .padding(.top, 4)
                } else {
                    WaitingCard()
                }
            }
            // Keep the column readable when the window is wide but still compact.
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .background(Palette.page.ignoresSafeArea())
        .navigationTitle(model.listTitle)
        .navigationBarTitleDisplayMode(.inline)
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

/// The top of the usage screen: DW Bar's mark on its plate, 用量, and whether the computer is online.
struct UsageHeader: View {
    var snapshot: SyncSnapshot?

    var body: some View {
        HStack(spacing: 10) {
            LogoPlate(size: 34)
            Text("用量")
                .font(.system(size: 28, weight: .black))
                .foregroundStyle(Palette.heading)
            Spacer(minLength: 8)
            if let s = snapshot {
                OnlineStatus(snapshot: s)
            }
        }
        .padding(.horizontal, 4)
        .padding(.top, 4)
    }
}

/// "● 電腦在線上" in green, or "● 電腦離線" in grey.
struct OnlineStatus: View {
    var snapshot: SyncSnapshot

    var body: some View {
        let stale = snapshot.isStale()
        HStack(spacing: 5) {
            StatusDot(snapshot: snapshot, size: 7)
            Text(stale ? String(localized: "電腦離線") : String(localized: "電腦在線上"))
        }
        .font(.caption.weight(.bold))
        .foregroundStyle(stale ? Palette.muted : Palette.ok)
    }
}

/// Nothing to show yet: loading, waiting for the computer, or why it failed.
struct WaitingCard: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        HStack(spacing: 10) {
            if model.loading {
                ProgressView()
                Text("讀取中…")
            } else {
                Image(systemName: model.error == nil ? "hourglass" : "exclamationmark.triangle")
                Text(model.error ?? String(localized: "等待電腦同步…"))
            }
            Spacer(minLength: 0)
        }
        .font(.subheadline)
        .foregroundStyle(Palette.muted)
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Palette.card))
    }
}

/// The last refresh failed, but older numbers are still shown.
struct ErrorCard: View {
    var text: String

    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle")
            .font(.footnote)
            .foregroundStyle(Palette.secondaryText)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Palette.card))
    }
}

/// The paired computer: its name, when it last uploaded, and its battery as a quota bar.
struct DeviceCard: View {
    var snapshot: SyncSnapshot
    /// Online / offline beside the time (the usage screen shows it in its header instead).
    var showStatus = true
    /// Drawn on its own raised card; off inside a list row.
    var filled = true

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: snapshot.device.os == "macos" ? "laptopcomputer" : "pc")
                .font(.title3.weight(.semibold))
                .foregroundStyle(Palette.heading)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: snapshot.device.name)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Palette.text)
                    .lineLimit(1)
                HStack(spacing: 5) {
                    if showStatus {
                        StatusDot(snapshot: snapshot)
                        Text(snapshot.isStale() ? String(localized: "電腦離線") : String(localized: "電腦在線上"))
                        Text(verbatim: "·")
                    }
                    Text(snapshot.updated, style: .relative)
                }
                .font(.caption)
                .foregroundStyle(Palette.muted)
                .lineLimit(1)
            }
            Spacer(minLength: 8)
            if let b = snapshot.battery {
                if b.charging {
                    Image(systemName: "bolt.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Palette.ok)
                        .accessibilityLabel(Text("充電中"))
                }
                QuotaBar(value: Double(b.percent), color: Palette.color(Level(remaining: Double(b.percent))), height: 10)
                    .frame(width: filled ? 90 : 56)
                Text(verbatim: "\(b.percent)%")
                    .font(.system(size: 16, weight: .heavy, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Palette.text)
            }
        }
        .padding(filled ? 14 : 0)
        .background {
            if filled {
                RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Palette.raised)
            }
        }
    }
}

/// One AI: name, plan, the big remaining %, the 5-hour quota bar in its status colour, the thin
/// weekly bar, when they reset, and any notice or error.
struct AgentCard: View {
    var agent: Agent
    var numberSize: CGFloat = 28

    var body: some View {
        // Redraw every minute so countdowns move and a passed reset shows as reset.
        TimelineView(.everyMinute) { ctx in
            card(now: ctx.date)
        }
    }

    private func card(now: Date) -> some View {
        let g = Gauge(agent, now: now)
        let primary = agent.primaryWindow
        let weekly = agent.weeklyWindow
        let others = agent.otherWindows
        let primaryReset = primary?.resetText(at: now)
        let weeklyReset = weekly?.resetText(at: now)
        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 10) {
                AgentLogo(agent: agent.agent)
                    .frame(width: 26, height: 26)
                    .accessibilityHidden(true)
                Text(verbatim: agent.name)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(Palette.text)
                    .lineLimit(1)
                if let plan = agent.plan {
                    PlanChip(plan: plan)
                }
                Spacer(minLength: 8)
                BigPercent(value: g.main, size: numberSize, dim: g.blocked)
            }
            if agent.ok {
                if g.blocked {
                    Text("每週額度已用完，要等每週重置後才能再用")
                        .font(.caption)
                        .foregroundStyle(Palette.muted)
                }
                if let primary {
                    QuotaBar(value: primary.left(at: now), color: g.blocked ? Palette.off : Palette.color(g.level), height: 12)
                }
                if let weekly {
                    WindowLine(window: weekly, now: now, color: Palette.weekly)
                }
                ForEach(Array(others.enumerated()), id: \.offset) { _, w in
                    WindowLine(window: w, now: now, color: Palette.color(Level(remaining: w.left(at: now))))
                }
                if primaryReset != nil || weeklyReset != nil {
                    HStack(spacing: 8) {
                        if let primary, let primaryReset {
                            Text(verbatim: "\(primary.displayName) · \(primaryReset)")
                        }
                        Spacer(minLength: 4)
                        if let weekly, let weeklyReset {
                            Text(verbatim: "\(weekly.displayName) · \(weeklyReset)")
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                }
                if let notice = agent.notice {
                    Text(verbatim: notice)
                        .font(.caption)
                        .foregroundStyle(Palette.muted)
                }
            } else {
                Text(agent.notice ?? String(localized: "沒有資料"))
                    .font(.caption)
                    .foregroundStyle(Palette.muted)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Palette.card))
    }

    /// A thin bar with the window's name and what's left ("每週 ━━━━ 61%").
    struct WindowLine: View {
        var window: UsageWindow
        var now: Date
        var color: Color

        var body: some View {
            HStack(spacing: 8) {
                Text(verbatim: window.displayName)
                    .font(.caption)
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)
                QuotaBar(value: window.left(at: now), color: color, height: 5)
                Text(verbatim: "\(Int(window.left(at: now).rounded()))%")
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(Palette.muted)
            }
        }
    }
}
