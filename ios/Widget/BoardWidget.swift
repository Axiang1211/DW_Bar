import AppIntents
import SwiftUI
import WidgetKit

// 組合看板 (DW Bar 2.0.6): one large widget with the cells the user arranged in the app.

struct BoardEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "組合看板"
    static let defaultQuery = BoardEntityQuery()
    var id: String
    var name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct BoardEntityQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [BoardEntity] {
        identifiers.map { BoardEntity(id: $0, name: ToolPick.name($0, kind: .board)) }
    }

    func suggestedEntities() async throws -> [BoardEntity] {
        ToolPick.entities(.board).map { BoardEntity(id: $0.id, name: $0.name) }
    }
}

struct BoardConfigIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "組合看板"
    static let description = IntentDescription("選一個在 App 小工具頁排好的組合看板。")

    @Parameter(title: "組合看板")
    var item: BoardEntity?
}

struct BoardProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> ToolEntry { Self.sample() }

    func snapshot(for configuration: BoardConfigIntent, in context: Context) async -> ToolEntry {
        let doc = ToolsFile.load()
        let feed = await WidgetLoader.load(network: false)
        if context.isPreview && doc.items(of: .board).isEmpty { return Self.sample() }
        return ToolEntry(date: Date(), doc: doc, itemId: configuration.item?.id, feed: feed)
    }

    func timeline(for configuration: BoardConfigIntent, in context: Context) async -> Timeline<ToolEntry> {
        await ToolsSync.pullForWidget()
        let doc = ToolsFile.load()
        let feed = await WidgetLoader.load(network: true)
        let now = Date()
        let board = BoardWidgetView.board(doc, configuration.item?.id, state: feed.state)
        let dates = BoardResolver.refreshDates(board, doc: doc, from: now)
        let entries = (dates.isEmpty ? [now] : dates).map {
            ToolEntry(date: $0, doc: doc, itemId: configuration.item?.id, feed: feed)
        }
        return Timeline(entries: entries, policy: .after(now.addingTimeInterval(board.cells.contains { $0.type == .clock } ? 3600 : 15 * 60)))
    }

    /// The widget gallery: the sample 小工具 on a board.
    static func sample() -> ToolEntry {
        var doc = ToolSamples.doc()
        var b = ToolItem(kind: .board)
        b.id = "w_s9"
        var cells: [BoardCell] = []
        func cell(_ t: BoardCellType, w: Int, h: Int, style: BoardStyle? = nil, _ edit: (inout BoardCell) -> Void = { _ in }) {
            var c = BoardCell(type: t)
            c.w = w
            c.h = h
            if let style { c.style = style }
            edit(&c)
            cells.append(c)
        }
        cell(.countdown, w: 2, h: 1)
        cell(.clock, w: 1, h: 1, style: .analog)
        cell(.progress, w: 1, h: 1)
        cell(.ai, w: 1, h: 1) { $0.agent = "claude" }
        cell(.ai, w: 1, h: 1) { $0.agent = "codex" }
        cell(.code, w: 2, h: 2)
        cell(.bt, w: 2, h: 1, style: .bar) { $0.device = "demo-mac"; $0.btId = "bt:demo01" }
        cell(.battery, w: 2, h: 1, style: .bar) { $0.device = "demo-pc" }
        b.cells = cells
        doc.items.append(b)
        return ToolEntry(date: Date(), doc: doc, itemId: b.id, feed: WidgetLoader.sample, sample: true)
    }
}

struct BoardWidgetView: View {
    var entry: ToolEntry
    @Environment(\.widgetFamily) private var family

    /// The chosen board, else the first, else one made from what the account has.
    static func board(_ doc: ToolsDoc, _ id: String?, state: CloudState?) -> ToolItem {
        if let id, let b = doc.item(id), b.kind == .board { return b }
        if let b = doc.items(of: .board).first { return b }
        var b = ToolItem(kind: .board)
        b.cells = BoardResolver.defaultCells(doc: doc, state: state)
        return b
    }

    var body: some View {
        let state = entry.feed?.state
        let board = Self.board(entry.doc, entry.itemId, state: state)
        let maxRows = BoardLayout.maxRows(medium: family == .systemMedium)
        let ctx = BoardContext(doc: entry.doc, state: state, thisDevice: entry.sample ? "demo-iphone" : CloudStore.shared.deviceId,
                               thisName: String(localized: "這支 iPhone"), now: entry.date)
        Group {
            if board.cells.isEmpty {
                ToolEmptyView(kind: .board)
            } else {
                BoardGridView(board: board, context: ctx, maxRows: maxRows, spacing: family == .systemExtraLarge ? 8 : 6)
            }
        }
        .containerBackground(for: .widget) { WidgetBackground() }
    }
}

struct DWBarBoardWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "DWBarBoard", intent: BoardConfigIntent.self, provider: BoardProvider()) { entry in
            BoardWidgetView(entry: entry)
        }
        .configurationDisplayName("組合看板")
        .description("倒數、AI 用量、藍牙裝置、條碼、時鐘和年度進度放在同一個大 widget，在 App 裡自由排列。")
        .supportedFamilies([.systemMedium, .systemLarge, .systemExtraLarge])
    }
}
