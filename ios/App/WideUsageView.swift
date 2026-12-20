import SwiftUI

/// The iPad layout, used whenever the width is regular: on iPad, and on iPhone Duo when it's open.
/// A sidebar (the computer, an overview and each AI) with the selected item beside it, like the
/// iPadOS apps. Built from the system split view, so on iPhone Duo the system adjusts the columns
/// to the fold and moves the bars to the side by itself.
struct WideUsageView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var selection: SidebarItem? = .overview
    @State private var confirmUnpair = false

    enum SidebarItem: Hashable {
        case overview
        case agent(String)
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                if let s = model.snapshot {
                    Section {
                        DeviceCard(snapshot: s, filled: false)
                            .padding(.vertical, 4)
                    }
                    Section {
                        Label("總覽", systemImage: "square.grid.2x2")
                            .tag(SidebarItem.overview)
                        ForEach(s.agents) { a in
                            SidebarAgentRow(agent: a)
                                .tag(SidebarItem.agent(a.id))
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
            }
            .scrollContentBackground(.hidden)
            .background(Palette.sidebar.ignoresSafeArea())
            .navigationTitle(model.listTitle)
            .refreshable { await model.refresh() }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    OptionsMenu(confirmUnpair: $confirmUnpair)
                }
            }
        } detail: {
            detail
        }
        .task { await model.refresh() }
        .onChange(of: scenePhase) { _, phase in
            // Back from the background: show the latest, not what was there when it left.
            if phase == .active { Task { await model.refresh() } }
        }
        .confirmationDialog("取消配對這台電腦？", isPresented: $confirmUnpair, titleVisibility: .visible) {
            Button("取消配對", role: .destructive) { model.unpair() }
        }
    }

    @ViewBuilder
    private var detail: some View {
        if let s = model.snapshot {
            if case .agent(let id)? = selection, let a = s.agents.first(where: { $0.id == id }) {
                AgentDetailView(agent: a)
            } else {
                OverviewView(snapshot: s)
            }
        } else {
            ContentUnavailableView("等待電腦同步…", systemImage: "laptopcomputer.and.iphone")
                .foregroundStyle(Palette.muted)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Palette.page.ignoresSafeArea())
        }
    }
}

/// One AI in the sidebar: its icon, name, what's left and a small quota bar.
struct SidebarAgentRow: View {
    var agent: Agent

    var body: some View {
        TimelineView(.everyMinute) { ctx in
            let g = Gauge(agent, now: ctx.date)
            HStack(spacing: 12) {
                AgentLogo(agent: agent.agent)
                    .frame(width: 26, height: 26)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(verbatim: agent.name)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text(verbatim: g.main.map { "\(Int($0.rounded()))%" } ?? "–")
                            .font(.subheadline.weight(.bold))
                            .monospacedDigit()
                            .foregroundStyle(g.blocked ? Palette.muted : Palette.text)
                    }
                    QuotaBar(value: agent.ok ? agent.primaryWindow?.left(at: ctx.date) : nil,
                             color: g.blocked ? Palette.off : Palette.color(g.level), height: 6)
                }
            }
            .padding(.vertical, 2)
        }
    }
}

/// Every AI at once, as the same cards as on iPhone in two columns. An even number of columns,
/// so that on iPhone Duo the cards divide cleanly at the fold (Apple's guidance for grids on
/// iPhone Duo).
struct OverviewView: View {
    @EnvironmentObject private var model: AppModel
    var snapshot: SyncSnapshot

    private let columns = [GridItem(.flexible(), spacing: 14, alignment: .top), GridItem(.flexible(), spacing: 14, alignment: .top)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                UsageHeader(snapshot: snapshot)
                LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
                    ForEach(snapshot.agents) { a in
                        AgentCard(agent: a)
                    }
                }
                if let e = model.error {
                    ErrorCard(text: e)
                }
                DisclaimerText(demo: model.pairing?.isDemo == true)
                    .padding(.horizontal, 4)
            }
            .padding(20)
        }
        .background(Palette.page.ignoresSafeArea())
        .navigationTitle(Text("總覽"))
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await model.refresh() }
    }
}

/// One AI on its own: its icon and a large number, then its card.
struct AgentDetailView: View {
    var agent: Agent

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                TimelineView(.everyMinute) { ctx in
                    let g = Gauge(agent, now: ctx.date)
                    VStack(spacing: 8) {
                        AgentLogo(agent: agent.agent)
                            .frame(width: 64, height: 64)
                            .accessibilityHidden(true)
                        BigPercent(value: g.main, size: 56, dim: g.blocked)
                    }
                }
                .padding(.top, 12)
                AgentCard(agent: agent, numberSize: 24)
            }
            // Keep the column readable when the detail is wide.
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
            .padding(20)
        }
        .background(Palette.page.ignoresSafeArea())
        .navigationTitle(agent.name)
    }
}

/// The notes under the list: demo data or encrypted, and that DW Bar is unofficial.
struct DisclaimerText: View {
    var demo: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if demo {
                Text("這是示範資料。配對電腦後就會顯示你的用量。")
            } else {
                Text("用量在電腦上加密，只有配對的裝置解得開。")
            }
            Text("DW Bar 是獨立開發的非官方工具，與 Anthropic、OpenAI、Google 等 AI 服務沒有關聯；各服務的名稱與圖示屬於其公司。")
        }
        .font(.caption)
        .foregroundStyle(Palette.muted)
    }
}
