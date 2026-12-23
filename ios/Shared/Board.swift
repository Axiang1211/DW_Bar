import Foundation
import SwiftUI

// 組合看板 (DW Bar 2.0.6): one large widget with countdowns, AI usage, Bluetooth devices,
// batteries, codes, clocks and progress on a grid. Each cell picks what it shows, its style
// (ring, bar, big number, one line, dots; clocks: digital, analog, every zone; codes: the code
// or its name), its size, colour and title. Contract: docs/widgets-2.0.3.md ("board").

// MARK: - Cell

struct BoardCell: Codable, Equatable, Identifiable, Sendable, RawFields {
    var raw: [String: JSONValue]

    init(raw: [String: JSONValue]) { self.raw = raw }
    init(from decoder: Decoder) throws { raw = try decoder.singleValueContainer().decode([String: JSONValue].self) }
    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(raw)
    }

    /// A new cell of `type` with the contract's defaults.
    init(type: BoardCellType) {
        let big = type == .code
        let wide = type == .countdown || type == .clock || type == .progress
        raw = ["key": .string(ToolIds.make("c_")), "type": .string(type.rawValue), "ref": .string(""),
               "x": .int(-1), "y": .int(-1), "w": .int(wide || big ? 2 : 1), "h": .int(big ? 2 : 1),
               "style": .string(type.styles[0].rawValue), "color": .string("auto"), "label": .string(""),
               "show_label": .bool(true), "show_value": .bool(true), "show_icon": .bool(true)]
        if type == .battery { put("device", "this") }
    }

    var key: String { str("key") }
    var id: String { key }
    var typeRaw: String { str("type") }
    var type: BoardCellType? { BoardCellType(rawValue: typeRaw) }

    /// countdown / code / clock / progress: a saved 小工具 ("" = the first one; progress "" = 今年).
    var ref: String {
        get { str("ref") }
        set { put("ref", newValue) }
    }
    var agent: String {
        get { str("agent") }
        set { put("agent", newValue) }
    }
    var device: String {
        get { str("device") }
        set { put("device", newValue) }
    }
    /// bt: the Bluetooth device id.
    var btId: String {
        get { str("id") }
        set { put("id", newValue) }
    }
    var zone: Int {
        get { min(3, max(0, int("zone", 0))) }
        set { put("zone", min(3, max(0, newValue))) }
    }
    var x: Int {
        get { int("x", -1) }
        set { put("x", max(-1, min(63, newValue))) }
    }
    var y: Int {
        get { int("y", -1) }
        set { put("y", max(-1, min(63, newValue))) }
    }
    var w: Int {
        get { min(6, max(1, int("w", 1))) }
        set { put("w", min(6, max(1, newValue))) }
    }
    var h: Int {
        get { min(4, max(1, int("h", 1))) }
        set { put("h", min(4, max(1, newValue))) }
    }
    /// The style, or the type's first one when it isn't one of the type's.
    var style: BoardStyle {
        get {
            let all = type?.styles ?? [.ring]
            return BoardStyle(rawValue: str("style")).flatMap { all.contains($0) ? $0 : nil } ?? all[0]
        }
        set { put("style", newValue.rawValue) }
    }
    /// auto | amber | purple | green | red | blue
    var color: String {
        get { str("color", "auto") }
        set { put("color", newValue) }
    }
    var label: String {
        get { str("label") }
        set { put("label", String(newValue.prefix(30))) }
    }
    var showLabel: Bool {
        get { flag("show_label", true) }
        set { put("show_label", newValue) }
    }
    var showValue: Bool {
        get { flag("show_value", true) }
        set { put("show_value", newValue) }
    }
    var showIcon: Bool {
        get { flag("show_icon", true) }
        set { put("show_icon", newValue) }
    }
    var isPlaced: Bool { x >= 0 && y >= 0 }

    mutating func autoPlace() {
        x = -1
        y = -1
    }
}

enum BoardCellType: String, CaseIterable, Identifiable, Sendable {
    case countdown, ai, bt, battery, code, clock, progress

    var id: String { rawValue }

    var title: String {
        switch self {
        case .countdown: return String(localized: "倒數日")
        case .ai: return String(localized: "AI 用量")
        case .bt: return String(localized: "藍牙裝置")
        case .battery: return String(localized: "裝置電量")
        case .code: return String(localized: "QR／條碼")
        case .clock: return String(localized: "時鐘")
        case .progress: return String(localized: "年度進度")
        }
    }

    var symbol: String {
        switch self {
        case .countdown: return "calendar"
        case .ai: return "sparkles"
        case .bt: return "headphones"
        case .battery: return "battery.75percent"
        case .code: return "qrcode"
        case .clock: return "clock"
        case .progress: return "chart.bar.fill"
        }
    }

    /// The styles this type can use; the first is the default.
    var styles: [BoardStyle] {
        switch self {
        case .countdown: return [.number, .ring, .bar, .text, .dots]
        case .ai, .bt, .battery, .progress: return [.ring, .bar, .number, .text, .dots]
        case .clock: return [.digital, .analog, .list]
        case .code: return [.code, .label]
        }
    }

    /// The kind of 小工具 a cell of this type points to.
    var toolKind: ToolKind? {
        switch self {
        case .countdown: return .countdown
        case .code: return .code
        case .clock: return .clock
        case .progress: return .progress
        default: return nil
        }
    }
}

enum BoardStyle: String, CaseIterable, Identifiable, Sendable {
    case ring, bar, number, text, dots, digital, analog, list, code, label

    var id: String { rawValue }

    var title: String {
        switch self {
        case .ring: return String(localized: "圓環")
        case .bar: return String(localized: "進度條")
        case .number: return String(localized: "大數字")
        case .text: return String(localized: "一行文字")
        case .dots: return String(localized: "點點")
        case .digital: return String(localized: "數字時鐘")
        case .analog: return String(localized: "指針時鐘")
        case .list: return String(localized: "所有時區")
        case .code: return String(localized: "條碼／QR")
        case .label: return String(localized: "名稱")
        }
    }
}

// MARK: - The board's fields on its item

extension ToolItem {
    /// Grid columns, 2…6.
    var cols: Int {
        get { min(6, max(2, int("cols", 4))) }
        set { put("cols", min(6, max(2, newValue))) }
    }

    var cells: [BoardCell] {
        get { (raw["cells"]?.arrayValue ?? []).compactMap { $0.objectValue.map(BoardCell.init(raw:)) } }
        set { raw["cells"] = .array(newValue.prefix(BoardLayout.maxCells).map { .object($0.raw) }) }
    }
}

// MARK: - Layout (docs/widgets-2.0.3.md, "組合看板 layout"; same as src/widgets.js and dwbar-core)

struct CellPlace: Equatable, Sendable {
    var x: Int
    var y: Int
    var w: Int
    var h: Int
}

enum BoardLayout {
    static let maxCells = 16

    /// Rows a widget shows: when the board has more, rows get shorter instead of cells
    /// disappearing, up to this many; cells below are left out.
    static func maxRows(medium: Bool) -> Int { medium ? 3 : 6 }

    /// Keys of the cells a widget of this size leaves out.
    static func hiddenKeys(_ cells: [BoardCell], cols: Int, medium: Bool) -> Set<String> {
        let layout = place(cells, cols: cols)
        let cap = maxRows(medium: medium)
        var out = Set<String>()
        for (n, cell) in cells.prefix(maxCells).enumerated() {
            let p = n < layout.places.count ? layout.places[n] : nil
            if p.map({ $0.y + $0.h > cap }) ?? true { out.insert(cell.key) }
        }
        return out
    }

    /// Each cell's place (same order as `cells`; nil = could not be placed) and the number of rows.
    static func place(_ cells: [BoardCell], cols c0: Int) -> (places: [CellPlace?], rows: Int) {
        let cols = min(6, max(2, c0))
        let list = Array(cells.prefix(maxCells))
        var taken: [[Bool]] = []
        func free(_ x: Int, _ y: Int, _ w: Int, _ h: Int) -> Bool {
            for r in y..<(y + h) where r < taken.count {
                for c in x..<(x + w) where taken[r][c] { return false }
            }
            return true
        }
        func mark(_ p: CellPlace) {
            while taken.count < p.y + p.h { taken.append(Array(repeating: false, count: cols)) }
            for r in p.y..<(p.y + p.h) {
                for c in p.x..<(p.x + p.w) { taken[r][c] = true }
            }
        }
        func size(_ cell: BoardCell) -> (Int, Int) { (min(cols, max(1, cell.int("w", 1))), min(4, max(1, cell.int("h", 1)))) }
        var out: [CellPlace?] = Array(repeating: nil, count: list.count)
        for (i, cell) in list.enumerated() {
            let x = cell.int("x", -1), y = cell.int("y", -1)
            guard x >= 0, y >= 0 else { continue }
            let (w, h) = size(cell)
            let p = CellPlace(x: min(x, cols - w), y: min(y, 63), w: w, h: h)
            if free(p.x, p.y, w, h) {
                mark(p)
                out[i] = p
            }
        }
        for (i, cell) in list.enumerated() where out[i] == nil {
            let (w, h) = size(cell)
            search: for y in 0..<200 {
                for x in 0...(cols - w) where free(x, y, w, h) {
                    let p = CellPlace(x: x, y: y, w: w, h: h)
                    mark(p)
                    out[i] = p
                    break search
                }
            }
        }
        let rows = out.compactMap { place in place.map { p in p.y + p.h } }.max() ?? 0
        return (out, rows)
    }
}

// MARK: - What a cell shows

struct BoardCellData {
    var name: String
    /// 0...1 for rings, bars and dots.
    var fraction: Double?
    var value: String = "–"
    var unit: String = ""
    var color: Color = Palette.amber
    var symbol: String = "calendar"
    /// AI cells: the AI, for its logo.
    var agent: String?
    var charging = false
    var offline = false
    /// A device in Low Power Mode: `color` is the yellow, `textColor` its readable text shade.
    var saver = false
    var textColor: Color { saver ? Palette.saverText : color }
    /// What it points to isn't there (deleted, no data yet).
    var missing = false
    /// The saved 小工具 it reads (countdown, code, clock, progress).
    var item: ToolItem?
    /// clock: the zone shown, and every zone of the clock.
    var zone: ClockZone?
    var zones: [ClockZone] = []
    var h24 = true
}

enum BoardResolver {
    /// The saved 小工具 a cell points to: by id, else (no id) the first of its kind.
    static func item(_ cell: BoardCell, kind: ToolKind, doc: ToolsDoc) -> ToolItem? {
        let all = doc.items(of: kind)
        if !cell.ref.isEmpty { return all.first { $0.id == cell.ref } }
        return all.first
    }

    static func data(_ cell: BoardCell, doc: ToolsDoc, state: CloudState?, thisDevice: String, thisName: String,
                     localBattery: Battery? = nil, now: Date) -> BoardCellData {
        let own: Color? = ToolColor.all.contains(cell.color) ? Palette.tool(cell.color) : nil
        guard let type = cell.type else {
            return BoardCellData(name: String(localized: "這個格子需要較新版本的 DW Bar"), fraction: nil, missing: true)
        }
        switch type {
        case .countdown:
            guard let it = item(cell, kind: .countdown, doc: doc) else {
                return BoardCellData(name: type.title, fraction: nil, symbol: type.symbol, missing: true)
            }
            let r = CountdownMath.read(it, now: now)
            let fraction = r.progress ?? (r.up ? 1 : 1 - Double(min(r.days, 100)) / 100)
            let value = r.up ? String(format: String(localized: "已 %@"), r.number) : (r.arrived || (r.exact == nil && r.days == 0) ? String(localized: "今天") : r.number)
            let unit = r.arrived || (r.exact == nil && r.days == 0 && !r.up) ? "" : r.unitText
            return BoardCellData(name: it.displayName, fraction: fraction, value: value, unit: unit,
                                 color: own ?? Palette.tool(it.color), symbol: type.symbol, item: it)
        case .progress:
            let it = item(cell, kind: .progress, doc: doc) ?? (cell.ref.isEmpty ? ToolItem(kind: .progress) : nil)
            guard let it else { return BoardCellData(name: type.title, fraction: nil, symbol: type.symbol, missing: true) }
            let f = ProgressMath.fraction(it, now: now)
            let name = it.name.isEmpty ? ProgressMath.label(it, now: now) : it.displayName
            return BoardCellData(name: name, fraction: f, value: f.map { "\(Int(($0 * 100).rounded(.down)))" } ?? "–",
                                 unit: f == nil ? "" : "%", color: own ?? Palette.amber, symbol: type.symbol, item: it)
        case .ai, .bt, .battery:
            let entry: MixEntry
            switch type {
            case .ai: entry = .ai(cell.agent, device: cell.device)
            case .bt: entry = .bluetooth(device: cell.device, id: cell.btId)
            default: entry = .battery(device: cell.device.isEmpty ? "this" : cell.device)
            }
            let c = MixResolver.cells([entry], state: state, thisDevice: thisDevice, thisName: thisName,
                                      localBattery: localBattery, now: now).first
            let pct = c?.percent
            // Low Power Mode is yellow even in a cell with its own colour, which comes back afterwards.
            let saver = c?.saver ?? false
            let full = (c?.charging ?? false) && (pct ?? 0) >= 100
            var value = "–"
            if c?.offline == true { value = String(localized: "斷線") }
            else if full { value = String(localized: "插電") }
            else if let pct { value = "\(Int(pct.rounded()))" }
            return BoardCellData(name: c?.name ?? type.title, fraction: pct.map { $0 / 100 }, value: value,
                                 unit: pct == nil || full || c?.offline == true ? "" : "%", color: saver ? Palette.saver : own ?? (c?.color ?? Palette.off),
                                 symbol: type == .ai ? "sparkles" : (c?.symbol ?? type.symbol),
                                 agent: type == .ai ? cell.agent : nil, charging: c?.charging ?? false,
                                 offline: c?.offline ?? false, saver: saver, missing: pct == nil && c?.offline != true)
        case .clock:
            let it = item(cell, kind: .clock, doc: doc)
            let zones = (it?.zones.isEmpty == false ? it?.zones : nil) ?? [ClockZone(tz: TimeZone.current.identifier, label: "")]
            let z = zones[min(cell.zone, zones.count - 1)]
            let h24 = it?.h24 ?? true
            return BoardCellData(name: z.displayName, fraction: nil, value: ClockText.time(now, zone: z.timeZone, h24: h24),
                                 color: own ?? Palette.text, symbol: type.symbol, item: it, zone: z, zones: zones, h24: h24)
        case .code:
            guard let it = item(cell, kind: .code, doc: doc) else {
                return BoardCellData(name: type.title, fraction: nil, symbol: type.symbol, missing: true)
            }
            let bar = it.format == "code128" || it.format == "ean13"
            return BoardCellData(name: it.displayName, fraction: nil, value: "", color: own ?? Palette.amber,
                                 symbol: bar ? "barcode" : "qrcode", item: it)
        }
    }

    /// A new board's cells: what the account and this iPhone already have.
    static func defaultCells(doc: ToolsDoc, state: CloudState?) -> [BoardCell] {
        var cells = [BoardCell(type: .countdown), BoardCell(type: .clock)]
        var seen = Set<String>()
        for e in state?.entries() ?? [] where !seen.contains(e.agent.agent) && seen.count < 2 {
            seen.insert(e.agent.agent)
            var c = BoardCell(type: .ai)
            c.agent = e.agent.agent
            cells.append(c)
        }
        if let bt = state?.bluetooth().first {
            var c = BoardCell(type: .bt)
            c.device = bt.sourceId
            c.btId = bt.device.id
            cells.append(c)
        }
        cells.append(BoardCell(type: .battery))
        cells.append(BoardCell(type: .progress))
        if !doc.items(of: .code).isEmpty { cells.append(BoardCell(type: .code)) }
        return cells
    }

    /// Times at which a board must be drawn again: every minute when it shows a clock, else
    /// when a countdown or progress turns over (and every 15 minutes for the AIs).
    static func refreshDates(_ board: ToolItem, doc: ToolsDoc, from now: Date) -> [Date] {
        let cells = board.cells
        if cells.contains(where: { $0.type == .clock }) {
            let minute = (now.timeIntervalSince1970 / 60).rounded(.down) * 60
            return [now] + (1..<60).map { Date(timeIntervalSince1970: minute + Double($0) * 60) }
        }
        var dates = (0..<4).map { now.addingTimeInterval(Double($0) * 900) }
        let countdowns = cells.compactMap { $0.type == .countdown ? item($0, kind: .countdown, doc: doc) : nil }
        dates += CountdownMath.refreshDates(for: countdowns, from: now).filter { $0 < now.addingTimeInterval(3600) }
        var seen = Set<Int>()
        return dates.sorted().filter { seen.insert(Int($0.timeIntervalSince1970 / 30)).inserted }
    }
}
