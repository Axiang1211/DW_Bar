import SwiftUI

/// Sign-in, or the app. The app picks its layout by the available width, not by the device
/// (Apple's guidance for iPhone Duo):
/// * compact width (iPhone, iPhone Duo closed, a narrow window): tabs 總覽 / 裝置 / 小工具 / 設定;
/// * regular width (iPad, iPhone Duo open): a sidebar with the same sections.
struct ContentView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var body: some View {
        Group {
            if model.phase == .signedOut {
                SignInView()
            } else if horizontalSizeClass == .regular {
                WideMainView()
            } else {
                MainTabView()
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if model.isDemo && !StoreShots.on { DemoBanner() }
        }
        .alert(model.notice ?? "", isPresented: Binding(get: { model.notice != nil }, set: { if !$0 { model.notice = nil } })) {
            Button("好") { model.notice = nil }
        }
        .tint(Palette.accent)
    }
}

/// The tabs on iPhone: 總覽 / 裝置 / 小工具 / 設定.
struct MainTabView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        TabView(selection: $model.tab) {
            NavigationStack { OverviewView() }
                .tabItem { Label("總覽", systemImage: "gauge.with.dots.needle.33percent") }
                .tag(AppModel.Tab.overview)
            NavigationStack { DevicesView() }
                .tabItem { Label("裝置", systemImage: "laptopcomputer.and.iphone") }
                .tag(AppModel.Tab.devices)
            NavigationStack { ToolsView() }
                .tabItem { Label("小工具", systemImage: "square.grid.2x2") }
                .tag(AppModel.Tab.widgets)
            NavigationStack { SettingsView() }
                .tabItem { Label("設定", systemImage: "gearshape") }
                .tag(AppModel.Tab.settings)
        }
    }
}

/// Shown on every screen of the demo, with the way back to sign-in.
struct DemoBanner: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "play.rectangle.on.rectangle")
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("示範中")
                    .font(.subheadline.weight(.heavy))
                Text("這是範例資料，不是你的用量")
                    .font(.caption)
                    .opacity(0.85)
            }
            Spacer(minLength: 8)
            Button {
                model.endDemo()
            } label: {
                Text("結束示範")
                    .font(.subheadline.weight(.bold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(Palette.purple))
                    .foregroundStyle(Color.white)
            }
            .buttonStyle(.plain)
            .accessibilityHint(Text("回到登入畫面"))
        }
        .foregroundStyle(Palette.onAmber)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(Palette.amber.ignoresSafeArea(edges: .top))
    }
}

// MARK: - Shared pieces

extension View {
    /// DW Bar's rounded card.
    func card(padding: CGFloat = 16, fill: Color = Palette.card) -> some View {
        self
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(fill))
    }

    /// Keeps a column readable when the window is wide.
    func readableColumn(_ width: CGFloat = 620) -> some View {
        self.frame(maxWidth: width).frame(maxWidth: .infinity)
    }
}

/// An AI's model group as a small amber tag ("Claude / GPT 模型").
struct GroupTag: View {
    var text: String

    var body: some View {
        Text(verbatim: text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(Palette.accentText)
            .lineLimit(1)
    }
}

/// "82%" in a level colour, scaled with Dynamic Type.
struct PercentLabel: View {
    var value: Double?
    var color: Color
    var style: Font.TextStyle = .title2
    /// Shown instead of "–" when there is no percentage (an AI with a balance).
    var instead: String? = nil

    var body: some View {
        Text(verbatim: value.map { "\(Int($0.rounded()))%" } ?? instead ?? "–")
            .font(.system(style, design: .rounded).weight(.heavy))
            .monospacedDigit()
            .foregroundStyle(value == nil ? (instead == nil ? Palette.muted : Palette.text) : color)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .fixedSize(horizontal: true, vertical: false)
    }
}

/// The circle with the account's initial (top right of 總覽).
struct AccountBadge: View {
    var email: String?
    var size: CGFloat = 40

    var body: some View {
        let initial = email?.first.map { String($0).uppercased() } ?? "D"
        Text(verbatim: initial)
            .font(.system(size: size * 0.42, weight: .bold, design: .rounded))
            .foregroundStyle(Color.white)
            .frame(width: size, height: size)
            .background(Circle().fill(Palette.purple))
            .overlay(Circle().stroke(Palette.outline, lineWidth: 1))
    }
}

/// The notes at the bottom of a screen: DW Bar is unofficial.
struct DisclaimerText: View {
    var body: some View {
        Text("DW Bar 是獨立開發的非官方工具，與 Anthropic、OpenAI、Google 等 AI 服務沒有關聯；各服務的名稱與圖示屬於其公司。")
            .font(.caption)
            .foregroundStyle(Palette.muted)
            .fixedSize(horizontal: false, vertical: true)
    }
}
