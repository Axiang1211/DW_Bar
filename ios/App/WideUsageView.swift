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
                        ComputerRow(snapshot: s)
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
        }
    }
}

/// One AI in the sidebar: its ring, name and what's left.
struct SidebarAgentRow: View {
    var agent: Agent

    var body: some View {
        TimelineView(.everyMinute) { ctx in
            let g = Gauge(agent, now: ctx.date)
            HStack(spacing: 12) {
                DWRing(agent: agent, now: ctx.date).frame(width: 30, height: 30)
                Text(agent.name)
                Spacer()
                Text(g.main.map { "\(Int($0.rounded()))%" } ?? "–")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// Every AI at once, as cards in two columns. An even number of columns, so that on iPhone Duo
/// the cards divide cleanly at the fold (Apple's guidance for grids on iPhone Duo).
struct OverviewView: View {
    @EnvironmentObject private var model: AppModel
    var snapshot: SyncSnapshot

    private let columns = [GridItem(.flexible(), spacing: 16), GridItem(.flexible(), spacing: 16)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                LazyVGrid(columns: columns, alignment: .leading, spacing: 16) {
                    ForEach(snapshot.agents) { a in
                        AgentRow(agent: a)
                            .padding(16)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 18).fill(Color(.secondarySystemGroupedBackground)))
                    }
                }
                if let e = model.error {
                    Label(e, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
                }
                DisclaimerText(demo: model.pairing?.isDemo == true)
            }
            .padding(20)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(Text("總覽"))
        .refreshable { await model.refresh() }
    }
}

/// One AI on its own: a large ring with its limits under it.
struct AgentDetailView: View {
    var agent: Agent

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                TimelineView(.everyMinute) { ctx in
                    DWRing(agent: agent, now: ctx.date).frame(width: 180, height: 180)
                }
                .padding(.top, 12)
                AgentRow(agent: agent)
                    .padding(16)
                    .background(RoundedRectangle(cornerRadius: 18).fill(Color(.secondarySystemGroupedBackground)))
            }
            // Keep the column readable when the detail is wide.
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
            .padding(20)
        }
        .background(Color(.systemGroupedBackground))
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
        .font(.footnote)
        .foregroundStyle(.secondary)
    }
}
