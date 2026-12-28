import SwiftUI

/// 小工具: 組合看板, countdowns, QR／barcodes, 電量｜AI, world clocks, a pomodoro timer and progress,
/// filed under categories. The same list as on the computers (synced with the account).
struct ToolsView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var tools: WidgetsStore
    /// nil = 全部; else a group id.
    @State private var filter: String?
    @State private var editing: ToolItem?
    @State private var adding = false
    @State private var groupPrompt: GroupPrompt?
    @State private var groupName = ""
    @State private var deletingGroup: ToolGroup?

    enum GroupPrompt: Identifiable {
        case add
        case rename(ToolGroup)

        var id: String {
            switch self {
            case .add: return "add"
            case .rename(let g): return "rename-\(g.id)"
            }
        }
    }

    /// Sections in this order (the mockup's): 倒數日, QR／條碼, 電量｜AI, then the rest.
    private static let sections: [ToolKind] = [.board, .countdown, .code, .mix, .clock, .pomodoro, .progress]

    var body: some View {
        TimelineView(.everyMinute) { ctx in
            List {
                chipsSection
                let shown = visible
                if shown.isEmpty {
                    emptySection
                }
                ForEach(Self.sections) { kind in
                    kindSection(kind, rows: shown.filter { $0.kind == kind }, now: ctx.date)
                }
                footerSection
            }
        }
        .scrollContentBackground(.hidden)
        .background(Palette.page.ignoresSafeArea())
        .navigationTitle(Text("小工具"))
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                if !tools.items.isEmpty { EditButton() }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    adding = true
                } label: {
                    Image(systemName: "plus")
                        .font(.body.weight(.bold))
                        .foregroundStyle(Palette.onAmber)
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(Palette.amber))
                }
                .accessibilityLabel(Text("新增小工具"))
            }
        }
        .refreshable { await tools.pull() }
        .sheet(isPresented: $adding) {
            NewToolSheet(group: filter ?? "") { adding = false }
                .environmentObject(model)
                .environmentObject(tools)
        }
        .sheet(item: $editing) { item in
            NavigationStack {
                ToolEditor(item: item, isNew: false) { editing = nil }
            }
            .environmentObject(model)
            .environmentObject(tools)
        }
        .alert(groupPromptTitle, isPresented: Binding(get: { groupPrompt != nil }, set: { if !$0 { groupPrompt = nil } })) {
            TextField(String(localized: "分類名稱"), text: $groupName)
            Button("取消", role: .cancel) { groupPrompt = nil }
            Button("儲存") { saveGroupPrompt() }
        }
        .confirmationDialog(deleteGroupTitle, isPresented: Binding(get: { deletingGroup != nil }, set: { if !$0 { deletingGroup = nil } }),
                            titleVisibility: .visible) {
            Button("刪除分類", role: .destructive) {
                if let g = deletingGroup {
                    if filter == g.id { filter = nil }
                    tools.deleteGroup(g.id)
                }
                deletingGroup = nil
            }
        } message: {
            Text("分類裡的小工具會留著，改成沒有分類。")
        }
        .onChange(of: tools.groups) { _, groups in
            if let f = filter, !groups.contains(where: { $0.id == f }) { filter = nil }
        }
    }

    private var chipsSection: some View {
        Section {
            chips
        }
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
    }

    private var emptySection: some View {
        Section {
            emptyCard
        }
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
    }

    private var footerSection: some View {
        Section {
            footer
        }
        .listRowBackground(Color.clear)
    }

    @ViewBuilder
    private func kindSection(_ kind: ToolKind, rows: [ToolItem], now: Date) -> some View {
        if !rows.isEmpty {
            Section {
                ForEach(rows) { item in
                    ToolRow(item: item, now: now, groupName: groupLabel(for: item))
                        .contentShape(Rectangle())
                        .onTapGesture { editing = item }
                        .listRowBackground(Palette.card)
                }
                .onDelete { offsets in
                    tools.delete(offsets.map { rows[$0].id })
                }
                .onMove { from, to in
                    var ids = rows.map(\.id)
                    ids.move(fromOffsets: from, toOffset: to)
                    tools.reorder(ids)
                }
            } header: {
                Text(verbatim: kind.title)
            }
        }
    }

    private var visible: [ToolItem] {
        tools.items.filter { item in
            guard item.kind != nil else { return false }
            guard let filter else { return true }
            return item.group == filter
        }
    }

    private func groupLabel(for item: ToolItem) -> String? {
        guard filter == nil, !item.group.isEmpty else { return nil }
        return tools.doc.group(item.group)?.name
    }

    // MARK: Categories

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ToolChip(title: Text("全部"), selected: filter == nil) { filter = nil }
                ForEach(tools.groups) { g in
                    ToolChip(title: Text(verbatim: g.name), selected: filter == g.id) { filter = g.id }
                        .contextMenu {
                            Button {
                                groupName = g.name
                                groupPrompt = .rename(g)
                            } label: {
                                Label("重新命名", systemImage: "pencil")
                            }
                            Button(role: .destructive) {
                                deletingGroup = g
                            } label: {
                                Label("刪除分類", systemImage: "trash")
                            }
                        }
                }
                Button {
                    groupName = ""
                    groupPrompt = .add
                } label: {
                    Image(systemName: "plus")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(Palette.secondaryText)
                        .frame(width: 34, height: 34)
                        .background(Circle().strokeBorder(Palette.outline, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("新增分類"))
            }
            .padding(.vertical, 6)
            .padding(.horizontal, 2)
        }
    }

    private var groupPromptTitle: String {
        switch groupPrompt {
        case .rename: return String(localized: "重新命名分類")
        default: return String(localized: "新增分類")
        }
    }

    private var deleteGroupTitle: String {
        String(format: String(localized: "刪除分類「%@」？"), deletingGroup?.name ?? "")
    }

    private func saveGroupPrompt() {
        switch groupPrompt {
        case .add:
            if let g = tools.addGroup(groupName) { filter = g.id }
        case .rename(let g):
            tools.renameGroup(g.id, to: groupName)
        case .none:
            break
        }
        groupPrompt = nil
    }

    // MARK: Empty and footer

    private var emptyCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            (filter == nil ? Text("還沒有小工具") : Text("這個分類還沒有小工具"))
                .font(.headline)
                .foregroundStyle(Palette.text)
            Text("點右上角的 ＋ 新增倒數日、QR／條碼、世界時鐘、番茄鐘等，再到主畫面加入 DW Bar 的小工具。")
                .font(.subheadline)
                .foregroundStyle(Palette.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .card()
    }

    @ViewBuilder
    private var footer: some View {
        VStack(alignment: .leading, spacing: 4) {
            if model.isDemo && !StoreShots.on {
                Text("示範模式：小工具只存在這支 iPhone，登入後會和電腦同步。")
            } else {
                Text("登入同一個帳號的 Windows、Mac 和 iPhone 共用這份清單。")
            }
            if let e = tools.syncError, !model.isDemo {
                Text(verbatim: String(format: String(localized: "同步失敗：%@"), e))
                    .foregroundStyle(Palette.crit)
            }
        }
        .font(.footnote)
        .foregroundStyle(Palette.muted)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A category chip: amber when selected.
struct ToolChip: View {
    var title: Text
    var selected: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            title
                .font(.subheadline.weight(.bold))
                .lineLimit(1)
                .padding(.horizontal, 16)
                .frame(height: 34)
                .foregroundStyle(selected ? Palette.onAmber : Palette.text)
                .background(Capsule().fill(selected ? Palette.amber : Palette.card))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - Rows

/// One 小工具: its icon, name, a line about it and its live value.
struct ToolRow: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var tools: WidgetsStore
    var item: ToolItem
    var now: Date
    var groupName: String?

    var body: some View {
        HStack(spacing: 14) {
            ToolIcon(kind: item.kind ?? .countdown, color: iconColor)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: item.displayName)
                    .font(.headline)
                    .foregroundStyle(Palette.text)
                    .lineLimit(1)
                Text(verbatim: subtitle)
                    .font(.subheadline)
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.vertical, 6)
    }

    private var iconColor: Color {
        item.kind == .countdown ? Palette.tool(item.color) : Palette.amber
    }

    private var subtitle: String {
        var parts: [String] = []
        switch item.kind {
        case .countdown:
            let r = CountdownMath.read(item, now: now)
            if r.up { parts.append(String(localized: "正數")) }
            parts.append(DayString.short(item.date) + (item.time.isEmpty ? "" : " \(item.time)"))
            if let rep = ToolLabels.repeatName(item.repeatRule), item.repeatRule != "none" { parts.append(rep) }
        case .code:
            parts.append(CodeContent.formatLabel(item))
        case .mix:
            let cells = MixResolver.cells(item.entries, state: model.state, thisDevice: model.deviceId,
                                          thisName: model.thisDeviceName, localBattery: model.localBattery, now: now)
            let names = cells.filter { $0.kind != .divider }.map(\.name)
            parts.append(names.isEmpty ? String(localized: "還沒有選擇內容") : names.joined(separator: "、"))
        case .clock:
            parts.append(item.zones.map(\.displayName).joined(separator: "、"))
        case .pomodoro:
            parts.append(String(format: String(localized: "專注 %1$lld 分 · 休息 %2$lld 分 · %3$lld 輪"),
                                item.workMinutes, item.shortMinutes, item.rounds))
        case .progress:
            parts.append(ProgressMath.label(item, now: now))
        case .board:
            parts.append(String(format: String(localized: "%1$lld 格 · %2$lld 欄"), item.cells.count, item.cols))
        case .none:
            break
        }
        if let groupName { parts.append(groupName) }
        if item.local { parts.append(String(localized: "只在這支 iPhone")) }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var trailing: some View {
        switch item.kind {
        case .countdown:
            let r = CountdownMath.read(item, now: now)
            Text(verbatim: r.valueText)
                .font(.system(.title3, design: .rounded).weight(.heavy))
                .monospacedDigit()
                .foregroundStyle(Palette.toolText(item.color))
                .lineLimit(1)
                .fixedSize()
        case .clock:
            if let z = item.zones.first {
                Text(verbatim: ClockText.time(now, zone: z.timeZone, h24: item.h24))
                    .font(.system(.title3, design: .rounded).weight(.heavy))
                    .monospacedDigit()
                    .foregroundStyle(Palette.text)
                    .fixedSize()
            }
        case .progress:
            Text(verbatim: ProgressMath.percentText(ProgressMath.fraction(item, now: now)))
                .font(.system(.title3, design: .rounded).weight(.heavy))
                .monospacedDigit()
                .foregroundStyle(Palette.accentText)
                .fixedSize()
        case .code:
            if item.format == "qr" {
                CodePlate(format: item.format, content: item.content, caption: false, cornerRadius: 6, padding: 3)
                    .frame(width: 44, height: 44)
            } else {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Palette.muted)
            }
        case .pomodoro:
            PomodoroControl(item: item)
        default:
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Palette.muted)
        }
    }
}

/// The kind's symbol on a rounded tile.
struct ToolIcon: View {
    var kind: ToolKind
    var color: Color

    var body: some View {
        Image(systemName: kind.symbol)
            .font(.system(size: 18, weight: .semibold))
            .foregroundStyle(color)
            .frame(width: 40, height: 40)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(color.opacity(0.16)))
            .accessibilityHidden(true)
    }
}

/// The time left and the start / pause button of a 番茄鐘 (this iPhone's own timer).
struct PomodoroControl: View {
    @EnvironmentObject private var tools: WidgetsStore
    var item: ToolItem
    var large = false

    var body: some View {
        // Read again whenever a timer changes here.
        let _ = tools.pomodoroTick
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let run = PomodoroStore.run(item.id)
            let now = ctx.date
            HStack(spacing: 10) {
                VStack(alignment: .trailing, spacing: 1) {
                    Text(verbatim: run.isFinished(at: now) ? String(localized: "完成") : PomodoroRun.clock(run.secondsLeft(item, now: now)))
                        .font(.system(large ? .largeTitle : .title3, design: .rounded).weight(.heavy))
                        .monospacedDigit()
                        .foregroundStyle(run.isRunning(at: now) ? Palette.accentText : Palette.text)
                    Text(verbatim: run.phaseTitle)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Palette.muted)
                }
                Button {
                    tools.togglePomodoro(item)
                } label: {
                    Image(systemName: run.isRunning(at: now) ? "pause.fill" : (run.isFinished(at: now) ? "forward.fill" : "play.fill"))
                        .font(.system(size: large ? 22 : 15, weight: .bold))
                        .foregroundStyle(Palette.onAmber)
                        .frame(width: large ? 56 : 36, height: large ? 56 : 36)
                        .background(Circle().fill(Palette.amber))
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(run.isRunning(at: now) ? Text("暫停") : Text("開始"))
            }
        }
    }
}

/// Names of the choices, shared by rows and editors.
enum ToolLabels {
    static func repeatName(_ rule: String) -> String? {
        switch rule {
        case "weekly": return String(localized: "每週")
        case "monthly": return String(localized: "每月")
        case "yearly": return String(localized: "每年")
        case "none": return String(localized: "不重複")
        default: return nil
        }
    }
}

// MARK: - New

/// Pick a kind, then fill it in.
struct NewToolSheet: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var tools: WidgetsStore
    @Environment(\.dismiss) private var dismiss
    var group: String
    var onDone: () -> Void

    var body: some View {
        NavigationStack {
            List {
                ForEach(ToolKind.allCases) { kind in
                    NavigationLink {
                        ToolEditor(item: newItem(kind), isNew: true, onDone: onDone)
                    } label: {
                        HStack(spacing: 14) {
                            ToolIcon(kind: kind, color: Palette.amber)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: kind.title)
                                    .font(.headline)
                                    .foregroundStyle(Palette.text)
                                Text(verbatim: kind.subtitle)
                                    .font(.subheadline)
                                    .foregroundStyle(Palette.muted)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .listRowBackground(Palette.card)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Palette.page.ignoresSafeArea())
            .navigationTitle(Text("新增小工具"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }

    private func newItem(_ kind: ToolKind) -> ToolItem {
        var item = ToolItem(kind: kind, group: group)
        if kind == .mix, let state = model.state {
            item.entries = MixResolver.defaultEntries(state)
        }
        if kind == .board {
            item.cells = BoardResolver.defaultCells(doc: tools.doc, state: model.state)
        }
        return item
    }
}
