import SwiftUI

/// The layout for regular width (iPad, iPhone Duo open): a sidebar with 總覽 / 裝置 / 小工具 / 設定 and
/// every AI, and the selected section beside it. Built from the system split view, so on
/// iPhone Duo the system fits the columns to the fold and moves the bars to the side.
struct WideMainView: View {
    @EnvironmentObject private var model: AppModel
    @State private var selection: Item? = .overview

    enum Item: Hashable {
        case overview, devices, widgets, settings
        case ai(String)
    }

    var body: some View {
        NavigationSplitView {
            TimelineView(.everyMinute) { ctx in
                List(selection: $selection) {
                    Section {
                        Label("總覽", systemImage: "gauge.with.dots.needle.33percent")
                            .tag(Item.overview)
                        Label("裝置", systemImage: "laptopcomputer.and.iphone")
                            .tag(Item.devices)
                        Label("小工具", systemImage: "square.grid.2x2")
                            .tag(Item.widgets)
                        Label("設定", systemImage: "gearshape")
                            .tag(Item.settings)
                    }
                    let entries = model.entries
                    if !entries.isEmpty {
                        Section {
                            ForEach(entries) { e in
                                SidebarAIRow(entry: e, now: ctx.date)
                                    .tag(Item.ai(e.id))
                            }
                        } header: {
                            Text("AI 額度")
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Palette.sidebar.ignoresSafeArea())
            .navigationTitle(Text(verbatim: "DW Bar"))
            .refreshable { await Task { await model.refresh() }.value }
        } detail: {
            NavigationStack {
                detail
            }
        }
        .onAppear {
            selection = item(for: model.tab)
            if let a = StoreShots.detail, let e = model.entries.first(where: { $0.agent.agent == a }) { selection = .ai(e.id) }
        }
        .onChange(of: model.tab) { _, tab in
            // The account button on 總覽 asks for 設定.
            if selection != item(for: tab) { selection = item(for: tab) }
        }
        .onChange(of: selection) { _, item in
            switch item {
            case .devices: model.tab = .devices
            case .widgets: model.tab = .widgets
            case .settings: model.tab = .settings
            case .overview: model.tab = .overview
            case .ai, .none: break
            }
        }
    }

    private func item(for tab: AppModel.Tab) -> Item {
        switch tab {
        case .overview: return .overview
        case .devices: return .devices
        case .widgets: return .widgets
        case .settings: return .settings
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch selection {
        case .devices:
            DevicesView()
        case .widgets:
            ToolsView()
        case .settings:
            SettingsView()
        case .ai(let id):
            if let e = model.entries.first(where: { $0.id == id }) {
                AIDetailContent(entry: e)
            } else {
                OverviewView()
            }
        case .overview, .none:
            OverviewView()
        }
    }
}

/// One AI in the sidebar: icon, name, what's left and a small bar.
struct SidebarAIRow: View {
    var entry: AIEntry
    var now: Date

    var body: some View {
        let slice = entry.tightestSlice(at: now)
        let g = Gauge(slice.agent, now: now)
        HStack(spacing: 12) {
            AgentLogo(agent: entry.agent.agent)
                .frame(width: 28, height: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(verbatim: entry.displayName)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(verbatim: g.main.map { "\(Int($0.rounded()))%" } ?? slice.agent.balanceText ?? "–")
                        .font(.subheadline.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(slice.agent.balanceText != nil ? Palette.text : g.blocked ? Palette.muted : Palette.color(g.level))
                        .fixedSize()
                }
                if slice.agent.balanceText == nil {
                    QuotaBar(value: slice.agent.ok ? slice.agent.primaryWindow?.left(at: now) : nil,
                             color: Palette.color(slice.agent.barLevel(at: now)), height: 6)
                }
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}
