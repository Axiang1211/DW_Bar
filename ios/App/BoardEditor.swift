import SwiftUI

// 組合看板 (2.0.6) in the 小工具 editor: a live preview where cells are dragged to another spot
// and tapped to set up, the list of cells (order, add, delete) and the number of columns.

struct BoardFields: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var tools: WidgetsStore
    @Binding var item: ToolItem
    /// The cell open in the cell editor. Owned by ToolEditor, which pushes the editor from the
    /// Form itself: a sheet presented from inside the Form's lazy rows closed every sheet.
    @Binding var editing: CellKey?
    @State private var medium = false
    @State private var drag: CellDrag?
    @State private var editMode: EditMode = .inactive

    struct CellKey: Identifiable, Hashable { var id: String }

    struct CellDrag: Equatable {
        var key: String
        var target: CellPlace
    }

    private func context(_ now: Date) -> BoardContext {
        BoardContext(doc: tools.doc, state: model.state, thisDevice: model.deviceId, thisName: model.thisDeviceName,
                     localBattery: model.localBattery, now: now)
    }

    var body: some View {
        let maxRows = BoardLayout.maxRows(medium: medium)
        let hidden = BoardLayout.hiddenKeys(item.cells, cols: item.cols, medium: medium).count
        Section {
            Picker(selection: $medium) {
                Text("大").tag(false)
                Text("中").tag(true)
            } label: {
                Text("尺寸")
            }
            .pickerStyle(.segmented)
            TimelineView(.everyMinute) { ctx in
                preview(now: ctx.date, maxRows: maxRows)
            }
            .aspectRatio(medium ? 2.15 : 0.95, contentMode: .fit)
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Palette.widgetBg))
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
        } header: {
            Text("預覽")
        } footer: {
            if hidden > 0 {
                Text(String(format: String(localized: "拖曳格子換位置，點一下設定它。這個尺寸放不下 %lld 格，它們不會顯示。"), hidden))
            } else {
                Text("拖曳格子換位置，點一下設定它。")
            }
        }
        cellsSection
        Section {
            Stepper(value: Binding(get: { item.cols }, set: { setCols($0) }), in: 2...6) {
                HStack {
                    Text("欄數")
                    Spacer()
                    Text(verbatim: "\(item.cols)")
                        .monospacedDigit()
                        .foregroundStyle(Palette.secondaryText)
                }
            }
            Button("全部自動排列") {
                var cells = item.cells
                for i in cells.indices { cells[i].autoPlace() }
                item.cells = cells
            }
            .disabled(!item.cells.contains { $0.isPlaced })
        } header: {
            Text("版面")
        } footer: {
            Text("自動排列會照清單的順序，從左上角開始放進空位。格子多的時候每列會變矮，中尺寸最多 3 列，大尺寸最多 6 列。")
        }
    }

    // MARK: Preview with dragging

    private func preview(now: Date, maxRows: Int) -> some View {
        let cells = item.cells
        let layout = BoardLayout.place(cells, cols: item.cols)
        let rows = max(1, min(layout.rows, maxRows))
        let spacing: CGFloat = 6
        return GeometryReader { geo in
            let cols = CGFloat(item.cols)
            let uw = (geo.size.width - spacing * (cols - 1)) / cols
            let uh = (geo.size.height - spacing * CGFloat(rows - 1)) / CGFloat(rows)
            ZStack(alignment: .topLeading) {
                BoardGridView(board: item, context: context(now), maxRows: maxRows, spacing: spacing,
                              selected: editing?.id, dragging: drag?.key)
                if let d = drag {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Palette.amber, style: StrokeStyle(lineWidth: 2.5, dash: [6, 4]))
                        .frame(width: uw * CGFloat(d.target.w) + spacing * CGFloat(d.target.w - 1),
                               height: uh * CGFloat(d.target.h) + spacing * CGFloat(d.target.h - 1))
                        .offset(x: (uw + spacing) * CGFloat(d.target.x), y: (uh + spacing) * CGFloat(d.target.y))
                        .allowsHitTesting(false)
                }
                ForEach(Array(cells.prefix(BoardLayout.maxCells).enumerated()), id: \.element.key) { n, cell in
                    if n < layout.places.count, let p = layout.places[n], p.y + p.h <= rows {
                        Color.clear
                            .contentShape(Rectangle())
                            .frame(width: uw * CGFloat(p.w) + spacing * CGFloat(p.w - 1),
                                   height: uh * CGFloat(p.h) + spacing * CGFloat(p.h - 1))
                            .offset(x: (uw + spacing) * CGFloat(p.x), y: (uh + spacing) * CGFloat(p.y))
                            .onTapGesture { editing = CellKey(id: cell.key) }
                            .gesture(
                                DragGesture(minimumDistance: 8)
                                    .onChanged { g in
                                        let tx = Int((CGFloat(p.x) + g.translation.width / (uw + spacing)).rounded())
                                        let ty = Int((CGFloat(p.y) + g.translation.height / (uh + spacing)).rounded())
                                        let x = max(0, min(item.cols - p.w, tx))
                                        let y = max(0, min(max(rows, maxRows) - 1, ty))
                                        drag = CellDrag(key: cell.key, target: CellPlace(x: x, y: y, w: p.w, h: p.h))
                                    }
                                    .onEnded { _ in
                                        if let d = drag { move(d) }
                                        drag = nil
                                    }
                            )
                            .accessibilityElement()
                            .accessibilityLabel(Text(verbatim: cell.label.isEmpty ? (cell.type?.title ?? "") : cell.label))
                            .accessibilityAddTraits(.isButton)
                            .accessibilityHint(Text("點兩下設定這一格"))
                    }
                }
            }
        }
    }

    /// Put the dragged cell at its new spot; cells that were there are placed again automatically.
    private func move(_ d: CellDrag) {
        var cells = item.cells
        let layout = BoardLayout.place(cells, cols: item.cols)
        for i in cells.indices where cells[i].key != d.key {
            guard i < layout.places.count, let p = layout.places[i] else { continue }
            let overlaps = p.x < d.target.x + d.target.w && d.target.x < p.x + p.w
                && p.y < d.target.y + d.target.h && d.target.y < p.y + p.h
            if overlaps { cells[i].autoPlace() }
        }
        if let i = cells.firstIndex(where: { $0.key == d.key }) {
            cells[i].x = d.target.x
            cells[i].y = d.target.y
        }
        item.cells = cells
    }

    private func setCols(_ n: Int) {
        item.cols = n
        var cells = item.cells
        for i in cells.indices where cells[i].w > n { cells[i].w = n }
        item.cells = cells
    }

    /// One cell of the board being edited, read and written in place.
    static func cellBinding(_ item: Binding<ToolItem>, key: String) -> Binding<BoardCell> {
        Binding(get: {
            item.wrappedValue.cells.first { $0.key == key } ?? BoardCell(type: .countdown)
        }, set: { new in
            var cells = item.wrappedValue.cells
            if let i = cells.firstIndex(where: { $0.key == key }) {
                cells[i] = new
                item.wrappedValue.cells = cells
            }
        })
    }

    // MARK: The list

    private var cellsSection: some View {
        let cells = item.cells
        let ctx = context(Date())
        let hiddenKeys = BoardLayout.hiddenKeys(cells, cols: item.cols, medium: medium)
        return Section {
            ForEach(cells) { cell in
                let d = BoardResolver.data(cell, doc: ctx.doc, state: ctx.state, thisDevice: ctx.thisDevice,
                                           thisName: ctx.thisName, localBattery: ctx.localBattery, now: ctx.now)
                Button {
                    editing = CellKey(id: cell.key)
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: cell.type?.symbol ?? "square")
                            .frame(width: 26)
                            .foregroundStyle(Palette.accentText)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: cell.label.isEmpty ? d.name : cell.label)
                                .foregroundStyle(Palette.text)
                                .lineLimit(1)
                            Text(verbatim: [cell.type?.title ?? "", cell.style.title, "\(cell.w)×\(cell.h)"].joined(separator: " · "))
                                .font(.caption)
                                .foregroundStyle(Palette.muted)
                            if hiddenKeys.contains(cell.key) {
                                Text("這個尺寸放不下，不會顯示")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Palette.crit)
                            }
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Palette.muted)
                    }
                }
            }
            .onMove { from, to in
                var list = item.cells
                list.move(fromOffsets: from, toOffset: to)
                item.cells = list
            }
            .onDelete { offsets in
                var list = item.cells
                list.remove(atOffsets: offsets)
                item.cells = list
            }
            Menu {
                ForEach(BoardCellType.allCases) { t in
                    Button {
                        add(t)
                    } label: {
                        Label(t.title, systemImage: t.symbol)
                    }
                }
            } label: {
                Label("加入格子", systemImage: "plus.circle.fill")
                    .foregroundStyle(Palette.accentText)
            }
            .disabled(cells.count >= BoardLayout.maxCells)
        } header: {
            HStack {
                Text(String(format: String(localized: "格子（最多 %lld 個）"), BoardLayout.maxCells))
                Spacer()
                Button(editMode == .active ? String(localized: "完成") : String(localized: "排序")) {
                    withAnimation { editMode = editMode == .active ? .inactive : .active }
                }
                .font(.footnote.weight(.semibold))
                .textCase(nil)
            }
        }
        .environment(\.editMode, $editMode)
    }

    /// A new cell, pointing at the first thing of its type that the account has.
    private func add(_ t: BoardCellType) {
        var c = BoardCell(type: t)
        switch t {
        case .ai:
            if let a = model.state?.entries().first { c.agent = a.agent.agent }
        case .bt:
            if let b = model.state?.bluetooth().first {
                c.device = b.sourceId
                c.btId = b.device.id
            }
        default:
            break
        }
        var cells = item.cells
        guard cells.count < BoardLayout.maxCells else { return }
        cells.append(c)
        item.cells = cells
        editing = CellKey(id: c.key)
    }
}

// MARK: - One cell

struct CellEditor: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var tools: WidgetsStore
    @Binding var cell: BoardCell
    var cols: Int
    var context: BoardContext
    var remove: () -> Void
    var done: () -> Void

    var body: some View {
        let type = cell.type
        let d = BoardResolver.data(cell, doc: context.doc, state: context.state, thisDevice: context.thisDevice,
                                   thisName: context.thisName, localBattery: context.localBattery, now: Date())
        Form {
            Section {
                BoardCellView(cell: cell, data: d, now: Date(), wide: cell.w > cell.h, big: cell.w >= 2 && cell.h >= 2)
                    .frame(width: CGFloat(min(cell.w, 4)) * 78 + CGFloat(min(cell.w, 4) - 1) * 6,
                           height: CGFloat(cell.h) * 78 + CGFloat(cell.h - 1) * 6)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .listRowBackground(Palette.widgetBg)
            }
            if let type {
                sourceSection(type, data: d)
                Section {
                    Picker(selection: $cell.style) {
                        ForEach(type.styles) { s in
                            Text(verbatim: s.title).tag(s)
                        }
                    } label: {
                        Text("樣式")
                    }
                    .pickerStyle(.menu)
                } header: {
                    Text("樣式")
                }
            }
            Section {
                Stepper(value: $cell.w, in: 1...cols) {
                    HStack {
                        Text("寬")
                        Spacer()
                        Text(String(format: String(localized: "%lld 格"), cell.w)).foregroundStyle(Palette.secondaryText)
                    }
                }
                Stepper(value: $cell.h, in: 1...4) {
                    HStack {
                        Text("高")
                        Spacer()
                        Text(String(format: String(localized: "%lld 格"), cell.h)).foregroundStyle(Palette.secondaryText)
                    }
                }
                if cell.isPlaced {
                    Button("改回自動排列") { cell.autoPlace() }
                }
            } header: {
                Text("大小")
            } footer: {
                Text("在預覽裡拖曳格子可以放到指定位置。")
            }
            Section {
                TextField(String(localized: "標題"), text: $cell.label, prompt: Text(verbatim: d.name))
                HStack(spacing: 12) {
                    Text("顏色")
                    Spacer()
                    colorButton("auto")
                    ForEach(ToolColor.all, id: \.self) { colorButton($0) }
                }
                Toggle(isOn: $cell.showIcon) { Text("顯示圖示") }.tint(Palette.amber)
                Toggle(isOn: $cell.showLabel) { Text("顯示名稱") }.tint(Palette.amber)
                Toggle(isOn: $cell.showValue) { Text("顯示數值") }.tint(Palette.amber)
            } header: {
                Text("外觀")
            } footer: {
                Text("自動：倒數日用它自己的顏色，AI 和電量依剩餘多少變色。省電模式的裝置 20% 以上是橘黃色，19% 以下是紅色。")
            }
            Section {
                Button("刪除這一格", role: .destructive) { remove() }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Palette.page.ignoresSafeArea())
        .navigationTitle(Text(verbatim: type?.title ?? String(localized: "格子")))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("完成") { done() }.fontWeight(.bold)
            }
        }
    }

    private func colorButton(_ c: String) -> some View {
        Button {
            cell.color = c
        } label: {
            Group {
                if c == "auto" {
                    Circle()
                        .fill(AngularGradient(colors: [Palette.ok, Palette.warn, Palette.crit, Palette.ok], center: .center))
                } else {
                    Circle().fill(Palette.tool(c))
                }
            }
            .frame(width: 24, height: 24)
            .overlay(Circle().stroke(Palette.text, lineWidth: cell.color == c ? 2.5 : 0).padding(-4))
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(c == "auto" ? Text("自動") : Text(verbatim: c))
        .accessibilityAddTraits(cell.color == c ? .isSelected : [])
    }

    // MARK: What it shows

    @ViewBuilder
    private func sourceSection(_ type: BoardCellType, data: BoardCellData) -> some View {
        Section {
            switch type {
            case .countdown, .code, .clock, .progress:
                let kind = type.toolKind ?? .countdown
                let items = tools.doc.items(of: kind)
                Picker(selection: $cell.ref) {
                    Text(type == .progress ? String(localized: "今年") : String(localized: "第一個")).tag("")
                    ForEach(items) { it in
                        Text(verbatim: it.displayName).tag(it.id)
                    }
                    if !cell.ref.isEmpty && !items.contains(where: { $0.id == cell.ref }) {
                        Text("已刪除的小工具").tag(cell.ref)
                    }
                } label: {
                    Text("顯示")
                }
                if type == .clock && data.zones.count > 1 {
                    Picker(selection: $cell.zone) {
                        ForEach(Array(data.zones.enumerated()), id: \.offset) { n, z in
                            Text(verbatim: z.displayName).tag(n)
                        }
                    } label: {
                        Text("時區")
                    }
                }
                if items.isEmpty && type != .progress && type != .clock {
                    Text(String(format: String(localized: "還沒有%@。先在小工具頁新增一個。"), kind.title))
                        .font(.footnote)
                        .foregroundStyle(Palette.muted)
                }
            case .ai:
                let agents = uniqueAgents()
                Picker(selection: $cell.agent) {
                    ForEach(agents, id: \.agent) { a in
                        Text(verbatim: a.name).tag(a.agent)
                    }
                    if !agents.contains(where: { $0.agent == cell.agent }) {
                        Text(verbatim: cell.agent.isEmpty ? "–" : MixResolver.aiName(cell.agent)).tag(cell.agent)
                    }
                } label: {
                    Text("AI")
                }
            case .bt:
                let bt = model.state?.bluetooth() ?? []
                Picker(selection: Binding(get: { "\(cell.device)|\(cell.btId)" }, set: { v in
                    let parts = v.split(separator: "|", maxSplits: 1).map(String.init)
                    cell.device = parts.first ?? ""
                    cell.btId = parts.count > 1 ? parts[1] : ""
                })) {
                    ForEach(bt) { b in
                        Text(verbatim: "\(b.device.name) · \(b.sourceName)").tag("\(b.sourceId)|\(b.device.id)")
                    }
                    if !bt.contains(where: { $0.sourceId == cell.device && $0.device.id == cell.btId }) {
                        Text(verbatim: data.name).tag("\(cell.device)|\(cell.btId)")
                    }
                } label: {
                    Text("藍牙裝置")
                }
            case .battery:
                Picker(selection: $cell.device) {
                    Text(verbatim: model.thisDeviceName).tag("this")
                    ForEach((model.state?.sortedDevices ?? []).filter { $0.id != model.deviceId && $0.snapshot?.battery != nil }) { dev in
                        Text(verbatim: dev.name).tag(dev.id)
                    }
                    if cell.device != "this" && !(model.state?.devices ?? []).contains(where: { $0.id == cell.device }) {
                        Text("已移除的裝置").tag(cell.device)
                    }
                } label: {
                    Text("裝置")
                }
            }
        } header: {
            Text("顯示內容")
        }
    }

    private func uniqueAgents() -> [Agent] {
        var seen = Set<String>()
        var out: [Agent] = []
        for e in model.state?.entries() ?? [] where !seen.contains(e.agent.agent) {
            seen.insert(e.agent.agent)
            out.append(e.agent)
        }
        return out
    }
}
