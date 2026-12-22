import Foundation

// 小工具 (DW Bar 2.0.3; 組合看板 2.0.6): one list per account, shared by Windows, Mac and iPhone.
// The contract is docs/widgets-2.0.3.md. Every item keeps the JSON it was read from, so fields
// and kinds this version doesn't know are written back untouched.

// MARK: - Any JSON value

enum JSONValue: Codable, Equatable, Sendable {
    case null
    case bool(Bool)
    case int(Int64)
    case double(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null; return }
        if let b = try? c.decode(Bool.self) { self = .bool(b); return }
        if let i = try? c.decode(Int64.self) { self = .int(i); return }
        if let d = try? c.decode(Double.self) { self = .double(d); return }
        if let s = try? c.decode(String.self) { self = .string(s); return }
        if let a = try? c.decode([JSONValue].self) { self = .array(a); return }
        if let o = try? c.decode([String: JSONValue].self) { self = .object(o); return }
        throw DecodingError.dataCorruptedError(in: c, debugDescription: "Unsupported JSON value")
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let b): try c.encode(b)
        case .int(let i): try c.encode(i)
        case .double(let d): try c.encode(d.isFinite ? d : 0)
        case .string(let s): try c.encode(s)
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        }
    }

    var stringValue: String? {
        if case .string(let s) = self { return s }
        return nil
    }

    var doubleValue: Double? {
        switch self {
        case .int(let i): return Double(i)
        case .double(let d): return d.isFinite ? d : nil
        default: return nil
        }
    }

    var int64Value: Int64? {
        switch self {
        case .int(let i): return i
        case .double(let d):
            guard d.isFinite, abs(d) < 9.0e18 else { return nil }
            return Int64(d)
        default: return nil
        }
    }

    var boolValue: Bool? {
        if case .bool(let b) = self { return b }
        return nil
    }

    var arrayValue: [JSONValue]? {
        if case .array(let a) = self { return a }
        return nil
    }

    var objectValue: [String: JSONValue]? {
        if case .object(let o) = self { return o }
        return nil
    }
}

/// A JSON object read and written field by field; fields nobody touches stay as they were.
protocol RawFields {
    var raw: [String: JSONValue] { get set }
}

extension RawFields {
    func str(_ key: String, _ fallback: String = "") -> String { raw[key]?.stringValue ?? fallback }
    func num(_ key: String) -> Double? { raw[key]?.doubleValue }
    func int(_ key: String, _ fallback: Int) -> Int {
        guard let v = raw[key]?.int64Value, v > Int64(Int32.min), v < Int64(Int32.max) else { return fallback }
        return Int(v)
    }
    func flag(_ key: String, _ fallback: Bool = false) -> Bool { raw[key]?.boolValue ?? fallback }

    mutating func put(_ key: String, _ value: String) { raw[key] = .string(value) }
    mutating func put(_ key: String, _ value: Bool) { raw[key] = .bool(value) }
    mutating func put(_ key: String, _ value: Int) { raw[key] = .int(Int64(value)) }
}

private func decodeObject(_ decoder: Decoder) throws -> [String: JSONValue] {
    try decoder.singleValueContainer().decode([String: JSONValue].self)
}

private func encodeObject(_ raw: [String: JSONValue], _ encoder: Encoder) throws {
    var c = encoder.singleValueContainer()
    try c.encode(raw)
}

// MARK: - Kinds

enum ToolKind: String, CaseIterable, Identifiable, Sendable {
    case countdown, mix, code, clock, pomodoro, progress, board

    var id: String { rawValue }

    /// The name shown in the app (and the default name of an item with none).
    var title: String {
        switch self {
        case .countdown: return String(localized: "倒數日")
        case .mix: return String(localized: "電量｜AI")
        case .code: return String(localized: "QR／條碼方案")
        case .clock: return String(localized: "世界時鐘")
        case .pomodoro: return String(localized: "番茄鐘")
        case .progress: return String(localized: "年度進度")
        case .board: return String(localized: "組合看板")
        }
    }

    var subtitle: String {
        switch self {
        case .countdown: return String(localized: "到某一天還有幾天，或已經過了幾天")
        case .mix: return String(localized: "電量和 AI 用量放在一起")
        case .code: return String(localized: "Wi-Fi、會員卡、網址，結帳時直接給人掃")
        case .clock: return String(localized: "最多 4 個時區")
        case .pomodoro: return String(localized: "專注和休息的計時器")
        case .progress: return String(localized: "今年、本月、本週或今天過了多少")
        case .board: return String(localized: "倒數、AI、藍牙、條碼、時鐘和年度進度放在同一個大 widget")
        }
    }

    var symbol: String {
        switch self {
        case .countdown: return "calendar"
        case .mix: return "display"
        case .code: return "qrcode"
        case .clock: return "globe.asia.australia"
        case .pomodoro: return "timer"
        case .progress: return "chart.bar.fill"
        case .board: return "square.grid.2x2.fill"
        }
    }
}

// MARK: - Items

/// One entry of a 電量｜AI item: a battery, a Bluetooth device, an AI or a divider.
struct MixEntry: Codable, Equatable, Identifiable, Sendable, RawFields {
    var raw: [String: JSONValue]
    /// Only for lists in the editor; never written.
    var uid = UUID()

    init(raw: [String: JSONValue]) { self.raw = raw }
    init(from decoder: Decoder) throws { raw = try decodeObject(decoder) }
    func encode(to encoder: Encoder) throws { try encodeObject(raw, encoder) }
    static func == (a: MixEntry, b: MixEntry) -> Bool { a.raw == b.raw }

    var id: UUID { uid }
    /// battery | bt | ai | divider
    var type: String { str("type") }
    var device: String { str("device") }
    var btId: String { str("id") }
    var agent: String { str("agent") }

    static func battery(device: String) -> MixEntry { MixEntry(raw: ["type": .string("battery"), "device": .string(device)]) }
    static func bluetooth(device: String, id: String) -> MixEntry {
        MixEntry(raw: ["type": .string("bt"), "device": .string(device), "id": .string(id)])
    }
    static func ai(_ agent: String, device: String = "") -> MixEntry {
        MixEntry(raw: ["type": .string("ai"), "agent": .string(agent), "device": .string(device)])
    }
    static var divider: MixEntry { MixEntry(raw: ["type": .string("divider")]) }
}

/// One time zone of a 世界時鐘 item.
struct ClockZone: Codable, Equatable, Identifiable, Sendable, RawFields {
    var raw: [String: JSONValue]
    var uid = UUID()

    init(raw: [String: JSONValue]) { self.raw = raw }
    init(tz: String, label: String) { raw = ["tz": .string(tz), "label": .string(label)] }
    init(from decoder: Decoder) throws { raw = try decodeObject(decoder) }
    func encode(to encoder: Encoder) throws { try encodeObject(raw, encoder) }
    static func == (a: ClockZone, b: ClockZone) -> Bool { a.raw == b.raw }

    var id: UUID { uid }
    var tz: String {
        get { str("tz") }
        set { put("tz", newValue) }
    }
    var label: String {
        get { str("label") }
        set { put("label", String(newValue.prefix(30))) }
    }
    var timeZone: TimeZone { TimeZone(identifier: tz) ?? .current }

    /// The label, else the city from the IANA id ("Asia/Kuala_Lumpur" → "Kuala Lumpur").
    var displayName: String {
        let l = label.trimmingCharacters(in: .whitespaces)
        if !l.isEmpty { return l }
        return Self.city(tz)
    }

    static func city(_ tz: String) -> String {
        let last = tz.split(separator: "/").last.map(String.init) ?? tz
        return last.replacingOccurrences(of: "_", with: " ")
    }
}

/// One 小工具. Typed accessors over the raw JSON object.
struct ToolItem: Codable, Equatable, Identifiable, Sendable, RawFields {
    var raw: [String: JSONValue]

    init(raw: [String: JSONValue]) { self.raw = raw }
    init(from decoder: Decoder) throws { raw = try decodeObject(decoder) }
    func encode(to encoder: Encoder) throws { try encodeObject(raw, encoder) }

    /// A new item of `kind` with the contract's defaults.
    init(kind: ToolKind, group: String = "") {
        raw = ["id": .string(ToolIds.make("w_")), "kind": .string(kind.rawValue), "name": .string(""),
               "group": .string(group), "order": .double(0), "updated": .int(ToolIds.nowMs()), "local": .bool(false)]
        switch kind {
        case .countdown:
            put("date", DayString.string(from: Date()))
            put("time", ""); put("repeat", "none"); put("mode", "auto"); put("start", ""); put("color", "amber")
        case .mix:
            raw["entries"] = .array([MixEntry.battery(device: "this").raw, MixEntry.divider.raw].map { .object($0) })
        case .code:
            put("format", "qr"); put("content", ""); put("qr_type", "url")
            raw["fields"] = .object([:])
        case .clock:
            raw["zones"] = .array([.object(ClockZone(tz: TimeZone.current.identifier, label: "").raw)])
            put("h24", true)
        case .pomodoro:
            put("work", 25); put("short", 5); put("long", 15); put("rounds", 4)
        case .progress:
            put("period", "year"); put("start", ""); put("end", "")
        case .board:
            put("cols", 4)
            raw["cells"] = .array([])
        }
    }

    // Common fields

    var id: String {
        get { str("id") }
        set { put("id", newValue) }
    }
    var kindRaw: String { str("kind") }
    var kind: ToolKind? { ToolKind(rawValue: kindRaw) }
    var name: String {
        get { str("name") }
        set { put("name", String(newValue.prefix(60))) }
    }
    var group: String {
        get { str("group") }
        set { put("group", newValue) }
    }
    var order: Double {
        get { num("order") ?? 0 }
        set { raw["order"] = .double(newValue) }
    }
    var updated: Int64 {
        get { raw["updated"]?.int64Value ?? 0 }
        set { raw["updated"] = .int(newValue) }
    }
    var local: Bool {
        get { flag("local") }
        set { put("local", newValue) }
    }

    /// The name, or the kind's default name.
    var displayName: String {
        let n = name.trimmingCharacters(in: .whitespaces)
        if !n.isEmpty { return n }
        if kind == .progress { return ProgressMath.periodTitle(period) }
        return kind?.title ?? kindRaw
    }

    // countdown

    var date: String {
        get { str("date") }
        set { put("date", newValue) }
    }
    /// "" = whole day; "HH:MM" = exact time.
    var time: String {
        get { str("time") }
        set { put("time", newValue) }
    }
    /// none | weekly | monthly | yearly
    var repeatRule: String {
        get { str("repeat", "none") }
        set { put("repeat", newValue) }
    }
    /// auto | down | up
    var mode: String {
        get { str("mode", "auto") }
        set { put("mode", newValue) }
    }
    /// countdown: progress bar start; progress (custom): first day.
    var start: String {
        get { str("start") }
        set { put("start", newValue) }
    }
    /// amber | purple | green | red | blue
    var color: String {
        get { str("color", "amber") }
        set { put("color", newValue) }
    }

    // mix

    var entries: [MixEntry] {
        get { (raw["entries"]?.arrayValue ?? []).compactMap { $0.objectValue.map(MixEntry.init(raw:)) } }
        set { raw["entries"] = .array(newValue.prefix(8).map { .object($0.raw) }) }
    }

    // code

    /// qr | code128 | ean13
    var format: String {
        get { str("format", "qr") }
        set { put("format", newValue) }
    }
    var content: String {
        get { str("content") }
        set { put("content", String(newValue.prefix(1000))) }
    }
    /// url | text | wifi | contact | ""
    var qrType: String {
        get { str("qr_type") }
        set { put("qr_type", newValue) }
    }
    var fields: [String: JSONValue] {
        get { raw["fields"]?.objectValue ?? [:] }
        set { raw["fields"] = .object(newValue) }
    }
    func field(_ key: String) -> String { fields[key]?.stringValue ?? "" }
    func fieldFlag(_ key: String) -> Bool { fields[key]?.boolValue ?? false }

    // clock

    var zones: [ClockZone] {
        get { (raw["zones"]?.arrayValue ?? []).compactMap { $0.objectValue.map(ClockZone.init(raw:)) } }
        set { raw["zones"] = .array(newValue.prefix(4).map { .object($0.raw) }) }
    }
    var h24: Bool {
        get { flag("h24", true) }
        set { put("h24", newValue) }
    }

    // pomodoro (minutes)

    var workMinutes: Int {
        get { min(180, max(1, int("work", 25))) }
        set { put("work", min(180, max(1, newValue))) }
    }
    var shortMinutes: Int {
        get { min(180, max(1, int("short", 5))) }
        set { put("short", min(180, max(1, newValue))) }
    }
    var longMinutes: Int {
        get { min(180, max(1, int("long", 15))) }
        set { put("long", min(180, max(1, newValue))) }
    }
    var rounds: Int {
        get { min(12, max(1, int("rounds", 4))) }
        set { put("rounds", min(12, max(1, newValue))) }
    }

    // progress

    /// year | month | week | day | custom
    var period: String {
        get { str("period", "year") }
        set { put("period", newValue) }
    }
    var end: String {
        get { str("end") }
        set { put("end", newValue) }
    }
}

struct ToolGroup: Codable, Equatable, Identifiable, Sendable, RawFields {
    var raw: [String: JSONValue]

    init(raw: [String: JSONValue]) { self.raw = raw }
    init(name: String) {
        raw = ["id": .string(ToolIds.make("g_")), "name": .string(String(name.prefix(30))), "updated": .int(ToolIds.nowMs())]
    }
    init(from decoder: Decoder) throws { raw = try decodeObject(decoder) }
    func encode(to encoder: Encoder) throws { try encodeObject(raw, encoder) }

    var id: String { str("id") }
    var name: String {
        get { str("name") }
        set { put("name", String(newValue.prefix(30))) }
    }
    var updated: Int64 {
        get { raw["updated"]?.int64Value ?? 0 }
        set { raw["updated"] = .int(newValue) }
    }
    /// Optional sort key (groups are shown by `order`, then id).
    var order: Double {
        get { num("order") ?? 0 }
        set { raw["order"] = .double(newValue) }
    }
}

struct Tombstone: Codable, Equatable, Sendable, RawFields {
    var raw: [String: JSONValue]

    init(raw: [String: JSONValue]) { self.raw = raw }
    init(id: String, at: Int64) { raw = ["id": .string(id), "at": .int(at)] }
    init(from decoder: Decoder) throws { raw = try decodeObject(decoder) }
    func encode(to encoder: Encoder) throws { try encodeObject(raw, encoder) }

    var id: String { str("id") }
    var at: Int64 { raw["at"]?.int64Value ?? 0 }
}

/// The whole document: groups, items and tombstones (plus any top-level fields kept as-is).
struct ToolsDoc: Codable, Equatable, Sendable {
    var v: Int = 1
    var groups: [ToolGroup] = []
    var items: [ToolItem] = []
    var deleted: [Tombstone] = []
    var extra: [String: JSONValue] = [:]

    init() {}

    init(from decoder: Decoder) throws {
        var obj = try decodeObject(decoder)
        v = Int(obj["v"]?.int64Value ?? 1)
        func objects(_ key: String) -> [[String: JSONValue]] {
            (obj[key]?.arrayValue ?? []).compactMap { $0.objectValue }.filter {
                guard let id = $0["id"]?.stringValue else { return false }
                return !id.isEmpty
            }
        }
        groups = objects("groups").map(ToolGroup.init(raw:))
        items = objects("items").map(ToolItem.init(raw:))
        deleted = objects("deleted").map(Tombstone.init(raw:))
        for key in ["v", "groups", "items", "deleted"] { obj[key] = nil }
        extra = obj
    }

    func encode(to encoder: Encoder) throws {
        var obj = extra
        obj["v"] = .int(Int64(v))
        obj["groups"] = .array(groups.map { .object($0.raw) })
        obj["items"] = .array(items.map { .object($0.raw) })
        obj["deleted"] = .array(deleted.map { .object($0.raw) })
        try encodeObject(obj, encoder)
    }

    /// Items in the order every client shows them: by `order`, then by id.
    static func before(_ a: ToolItem, _ b: ToolItem) -> Bool {
        if a.order != b.order { return a.order < b.order }
        return a.id < b.id
    }

    var sortedItems: [ToolItem] { items.sorted(by: Self.before) }

    func items(of kind: ToolKind) -> [ToolItem] { sortedItems.filter { $0.kind == kind } }

    func item(_ id: String) -> ToolItem? { items.first { $0.id == id } }

    func group(_ id: String) -> ToolGroup? { groups.first { $0.id == id } }

    /// What goes to the server: everything but the items kept only on this device.
    var forUpload: ToolsDoc {
        var d = self
        d.items = items.filter { !$0.local }
        return d
    }
}

enum ToolIds {
    private static let chars = Array("0123456789abcdefghijklmnopqrstuvwxyz")

    /// `w_` / `g_` + 10 random base36 characters.
    static func make(_ prefix: String) -> String {
        var g = SystemRandomNumberGenerator()
        return prefix + String((0..<10).map { _ in chars[Int(g.next(upperBound: UInt64(chars.count)))] })
    }

    static func nowMs(_ date: Date = Date()) -> Int64 { Int64((date.timeIntervalSince1970 * 1000).rounded()) }
}

// MARK: - Merge (docs/widgets-2.0.3.md)

enum ToolsMerge {
    static let tombstoneLifetimeMs: Int64 = 30 * 24 * 3600 * 1000

    /// Folds `remote` (the server's copy) into `local` (this device's). Items kept only on this
    /// device (`local: true`) stay; a tombstone that shadows the server's older copy of such an
    /// item is kept so the next upload removes that copy from the account.
    static func merge(local: ToolsDoc, remote: ToolsDoc, now: Date = Date()) -> ToolsDoc {
        let nowMs = ToolIds.nowMs(now)

        // 2. Tombstones: union, larger `at` wins.
        var stones: [String: Tombstone] = [:]
        var stoneOrder: [String] = []
        for t in local.deleted + remote.deleted {
            if let e = stones[t.id] {
                if t.at > e.at { stones[t.id] = t }
            } else {
                stones[t.id] = t
                stoneOrder.append(t.id)
            }
        }

        // 1. Items: union by id, larger `updated` wins; a tie keeps the remote copy.
        var picked: [String: ToolItem] = [:]
        for it in local.items { picked[it.id] = it }
        for r in remote.items {
            if let l = picked[r.id], l.updated > r.updated { continue }
            picked[r.id] = r
        }
        var items: [ToolItem] = []
        for it in picked.values {
            if let t = stones[it.id] {
                if t.at >= it.updated { continue }
                // Edited after its tombstone: the item survives and the tombstone goes.
                if !it.local { stones[it.id] = nil }
            }
            items.append(it)
        }

        // 3. Groups: same rule, sorted like the server does (by `order`, then id).
        var groupOrder: [String] = []
        for g in remote.groups + local.groups where !groupOrder.contains(g.id) { groupOrder.append(g.id) }
        var gPicked: [String: ToolGroup] = [:]
        for g in local.groups { gPicked[g.id] = g }
        for r in remote.groups {
            if let l = gPicked[r.id], l.updated > r.updated { continue }
            gPicked[r.id] = r
        }
        var groups: [ToolGroup] = []
        for id in groupOrder {
            guard let g = gPicked[id] else { continue }
            if let t = stones[id] {
                if t.at >= g.updated { continue }
                stones[id] = nil
            }
            groups.append(g)
        }
        groups.sort { a, b in a.order != b.order ? a.order < b.order : a.id < b.id }

        // 4. Old tombstones go.
        var deleted: [Tombstone] = []
        for id in stoneOrder {
            guard let t = stones[id], nowMs - t.at <= tombstoneLifetimeMs else { continue }
            deleted.append(t)
        }

        var out = ToolsDoc()
        out.v = max(local.v, remote.v)
        out.extra = local.extra.merging(remote.extra) { _, r in r }
        out.groups = groups
        // 5. Sorted by order, then id.
        out.items = items.sorted(by: ToolsDoc.before)
        out.deleted = deleted
        return out
    }
}

// MARK: - Days ("YYYY-MM-DD") in the current time zone

enum DayString {
    /// Gregorian, in the device's current time zone: whole days are counted on this calendar.
    static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .current
        c.locale = Locale(identifier: "en_US_POSIX")
        return c
    }

    static func parts(_ s: String) -> (y: Int, m: Int, d: Int)? {
        let p = s.trimmingCharacters(in: .whitespaces).split(separator: "-")
        guard p.count == 3, let y = Int(p[0]), let m = Int(p[1]), let d = Int(p[2]),
              (1...9999).contains(y), (1...12).contains(m), (1...31).contains(d) else { return nil }
        return (y, m, d)
    }

    /// The start of that day (nil when it isn't a real date).
    static func date(_ s: String, calendar cal: Calendar = calendar) -> Date? {
        guard let p = parts(s) else { return nil }
        guard let d = cal.date(from: DateComponents(year: p.y, month: p.m, day: p.d)),
              cal.component(.day, from: d) == p.d else { return nil }
        return d
    }

    static func string(from date: Date, calendar cal: Calendar = calendar) -> String {
        let c = cal.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 2000, c.month ?? 1, c.day ?? 1)
    }

    /// "HH:MM" → (hour, minute).
    static func time(_ s: String) -> (h: Int, m: Int)? {
        let p = s.split(separator: ":")
        guard p.count == 2, let h = Int(p[0]), let m = Int(p[1]), (0...23).contains(h), (0...59).contains(m) else { return nil }
        return (h, m)
    }

    static func timeString(from date: Date, calendar cal: Calendar = calendar) -> String {
        let c = cal.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }

    static func daysInMonth(year: Int, month: Int, calendar cal: Calendar) -> Int {
        guard let first = cal.date(from: DateComponents(year: year, month: month, day: 1)),
              let r = cal.range(of: .day, in: .month, for: first) else { return 28 }
        return r.count
    }

    /// Whole calendar days from `a` to `b` (both taken as their days).
    static func days(from a: Date, to b: Date, calendar cal: Calendar) -> Int {
        cal.dateComponents([.day], from: cal.startOfDay(for: a), to: cal.startOfDay(for: b)).day ?? 0
    }

    /// "2027/1/13"
    static func short(_ s: String) -> String {
        guard let p = parts(s) else { return s }
        return "\(p.y)/\(p.m)/\(p.d)"
    }
}

// MARK: - Countdown

struct CountdownReading: Equatable, Sendable {
    /// Counting up (days since the date) rather than down.
    var up: Bool
    /// Whole calendar days to the target (down) or since the date (up), never negative.
    var days: Int
    /// The occurrence counted to: the start of its day, or its exact time.
    var target: Date
    /// With an exact time: what's left as days / hours / minutes (down only).
    var exact: (d: Int, h: Int, m: Int)?
    /// The day (or the exact time) has come: "今天" / "已到".
    var arrived: Bool
    /// 0...1 from the start (or the previous occurrence) to the target; nil when there is none.
    var progress: Double?

    static func == (a: CountdownReading, b: CountdownReading) -> Bool {
        a.up == b.up && a.days == b.days && a.target == b.target && a.arrived == b.arrived && a.progress == b.progress
            && a.exact?.d == b.exact?.d && a.exact?.h == b.exact?.h && a.exact?.m == b.exact?.m
    }

    /// "23 天" / "今天" / "已 412 天" / "6 小時".
    var valueText: String {
        if up { return String(format: String(localized: "已 %lld 天"), days) }
        if let e = exact {
            if arrived { return String(localized: "已到") }
            if e.d > 0 { return String(format: String(localized: "%lld 天"), e.d) }
            if e.h > 0 { return String(format: String(localized: "%lld 小時"), e.h) }
            return String(format: String(localized: "%lld 分鐘"), e.m)
        }
        if days == 0 { return String(localized: "今天") }
        return String(format: String(localized: "%lld 天"), days)
    }

    /// The big number in widgets ("23"), with `unitText` beside it.
    var number: String {
        if let e = exact, !up {
            if arrived { return "0" }
            if e.d > 0 { return "\(e.d)" }
            if e.h > 0 { return "\(e.h)" }
            return "\(e.m)"
        }
        return "\(days)"
    }

    var unitText: String {
        if let e = exact, !up, !arrived {
            if e.d > 0 { return String(localized: "天") }
            if e.h > 0 { return String(localized: "小時") }
            return String(localized: "分鐘")
        }
        return String(localized: "天")
    }

    /// The line under the big number in the large widget: "天 6 小時" (exact time only).
    var detailText: String? {
        guard let e = exact, !up, !arrived, e.d > 0 else { return nil }
        return String(format: String(localized: "天 %lld 小時"), e.h)
    }
}

enum CountdownMath {
    /// The `n`-th occurrence of the date (n = 0 is the date itself), as a day.
    static func occurrence(_ base: (y: Int, m: Int, d: Int), rule: String, n: Int, calendar cal: Calendar) -> Date? {
        switch rule {
        case "weekly":
            guard let b = cal.date(from: DateComponents(year: base.y, month: base.m, day: base.d)) else { return nil }
            return cal.date(byAdding: .day, value: 7 * n, to: b)
        case "monthly":
            let total = base.m - 1 + n
            let y = base.y + total / 12, m = total % 12 + 1
            let d = min(base.d, DayString.daysInMonth(year: y, month: m, calendar: cal))
            return cal.date(from: DateComponents(year: y, month: m, day: d))
        case "yearly":
            let y = base.y + n
            let d = min(base.d, DayString.daysInMonth(year: y, month: base.m, calendar: cal))
            return cal.date(from: DateComponents(year: y, month: base.m, day: d))
        default:
            let d = min(base.d, DayString.daysInMonth(year: base.y, month: base.m, calendar: cal))
            return cal.date(from: DateComponents(year: base.y, month: base.m, day: d))
        }
    }

    /// The occurrence's moment: the start of its day, or the exact time on it.
    static func moment(_ day: Date, time: (h: Int, m: Int)?, calendar cal: Calendar) -> Date {
        guard let t = time else { return cal.startOfDay(for: day) }
        return cal.date(bySettingHour: t.h, minute: t.m, second: 0, of: day) ?? day
    }

    static func read(_ item: ToolItem, now: Date = Date()) -> CountdownReading {
        let cal = DayString.calendar
        let today = cal.startOfDay(for: now)
        let base: (y: Int, m: Int, d: Int)
        if let p = DayString.parts(item.date) {
            base = p
        } else {
            let c = cal.dateComponents([.year, .month, .day], from: now)
            base = (y: c.year ?? 2026, m: c.month ?? 1, d: c.day ?? 1)
        }
        let time = DayString.time(item.time)
        let rule = ["weekly", "monthly", "yearly"].contains(item.repeatRule) ? item.repeatRule : "none"

        // Not passed yet: the day is today or later (whole day), or the moment is still ahead.
        func ahead(_ day: Date) -> Bool {
            if time != nil { return moment(day, time: time, calendar: cal) > now }
            return cal.startOfDay(for: day) >= today
        }

        let first = occurrence(base, rule: "none", n: 0, calendar: cal) ?? today
        var next = first
        var previous: Date? = nil
        if rule != "none" && !ahead(first) {
            // Jump close, then step to the first occurrence still ahead.
            var n = 0
            let behind = max(0, DayString.days(from: first, to: today, calendar: cal))
            switch rule {
            case "weekly": n = max(0, behind / 7 - 1)
            case "monthly": n = max(0, behind / 31 - 1)
            default: n = max(0, behind / 366 - 1)
            }
            var found = first
            for _ in 0..<1000 {
                guard let o = occurrence(base, rule: rule, n: n, calendar: cal) else { break }
                if ahead(o) {
                    found = o
                    if n > 0 { previous = occurrence(base, rule: rule, n: n - 1, calendar: cal) }
                    break
                }
                n += 1
            }
            next = found
        }

        let mode = ["down", "up"].contains(item.mode) ? item.mode : "auto"
        let up = mode == "up" || (mode == "auto" && rule == "none" && !ahead(first))

        if up {
            let days = max(0, DayString.days(from: first, to: today, calendar: cal))
            return CountdownReading(up: true, days: days, target: moment(first, time: time, calendar: cal),
                                    exact: nil, arrived: false, progress: nil)
        }

        let target = moment(next, time: time, calendar: cal)
        let days = max(0, DayString.days(from: today, to: next, calendar: cal))
        var exact: (d: Int, h: Int, m: Int)? = nil
        var arrived = false
        if time != nil {
            let left = max(0, Int(target.timeIntervalSince(now)))
            exact = (d: left / 86400, h: (left % 86400) / 3600, m: (left % 3600) / 60)
            arrived = left == 0
        } else {
            arrived = days == 0
        }

        var progress: Double? = nil
        let startDay = DayString.date(item.start, calendar: cal) ?? previous.map { moment($0, time: time, calendar: cal) }
        if let s = startDay, target > s {
            progress = max(0, min(1, now.timeIntervalSince(s) / target.timeIntervalSince(s)))
        }
        return CountdownReading(up: false, days: days, target: target, exact: exact, arrived: arrived, progress: progress)
    }

    /// When a countdown widget has to redraw: each local midnight for a week, and around the
    /// exact time when there is one (hourly in its last day).
    static func refreshDates(for items: [ToolItem], from now: Date) -> [Date] {
        let cal = DayString.calendar
        var dates: [Date] = [now]
        var day = cal.startOfDay(for: now)
        for _ in 0..<8 {
            guard let next = cal.date(byAdding: .day, value: 1, to: day) else { break }
            dates.append(next)
            day = next
        }
        for item in items where DayString.time(item.time) != nil {
            let r = read(item, now: now)
            if !r.up {
                dates.append(r.target)
                // The hours and minutes under a day.
                for h in 1...24 { dates.append(now.addingTimeInterval(Double(h) * 3600)) }
                if r.target.timeIntervalSince(now) < 3600 {
                    for m in 1...60 { dates.append(now.addingTimeInterval(Double(m) * 60)) }
                }
            }
        }
        let horizon = now.addingTimeInterval(8 * 86400)
        var out: [Date] = []
        for d in dates.filter({ $0 >= now && $0 <= horizon }).sorted() {
            if let last = out.last, d.timeIntervalSince(last) < 30 { continue }
            out.append(d)
        }
        return out
    }
}

// MARK: - Progress (年度進度)

enum ProgressMath {
    static func interval(_ item: ToolItem, now: Date = Date()) -> DateInterval? {
        let cal = DayString.calendar
        switch item.period {
        case "month": return cal.dateInterval(of: .month, for: now)
        case "week":
            var c = cal
            c.firstWeekday = 2 // Monday
            c.minimumDaysInFirstWeek = 4
            return c.dateInterval(of: .weekOfYear, for: now)
        case "day": return cal.dateInterval(of: .day, for: now)
        case "custom":
            guard let s = DayString.date(item.start, calendar: cal), let e0 = DayString.date(item.end, calendar: cal),
                  let e = cal.date(byAdding: .day, value: 1, to: e0), e > s else { return nil }
            return DateInterval(start: s, end: e)
        default: return cal.dateInterval(of: .year, for: now)
        }
    }

    /// 0...1 of the period that has passed.
    static func fraction(_ item: ToolItem, now: Date = Date()) -> Double? {
        guard let i = interval(item, now: now), i.duration > 0 else { return nil }
        return max(0, min(1, now.timeIntervalSince(i.start) / i.duration))
    }

    /// "2026 年" / "12 月" / "本週" / "今天" / the item's name.
    static func label(_ item: ToolItem, now: Date = Date()) -> String {
        let cal = DayString.calendar
        switch item.period {
        case "month": return String(format: String(localized: "%lld 月"), cal.component(.month, from: now))
        case "week": return String(localized: "本週")
        case "day": return String(localized: "今天")
        case "custom": return item.displayName
        default: return String(format: String(localized: "%lld 年"), cal.component(.year, from: now))
        }
    }

    static func periodTitle(_ period: String) -> String {
        switch period {
        case "month": return String(localized: "本月進度")
        case "week": return String(localized: "本週進度")
        case "day": return String(localized: "今日進度")
        case "custom": return String(localized: "自訂進度")
        default: return String(localized: "年度進度")
        }
    }

    /// "97%"
    static func percentText(_ f: Double?) -> String {
        guard let f else { return "–" }
        return "\(Int((f * 100).rounded(.down)))%"
    }

    static func refreshDates(_ item: ToolItem, from now: Date) -> [Date] {
        let cal = DayString.calendar
        var out: [Date] = [now]
        switch item.period {
        case "day":
            for i in 1...96 { out.append(now.addingTimeInterval(Double(i) * 900)) }
        case "week":
            for i in 1...24 { out.append(now.addingTimeInterval(Double(i) * 3600)) }
        default:
            var day = cal.startOfDay(for: now)
            for _ in 0..<7 {
                guard let next = cal.date(byAdding: .day, value: 1, to: day) else { break }
                out.append(next)
                day = next
            }
        }
        return out
    }
}

// MARK: - Code content (EAN-13, Code 128, Wi-Fi, vCard)

enum CodeContent {
    /// The EAN-13 check digit of 12 digits.
    static func ean13CheckDigit(_ twelve: [Int]) -> Int {
        var sum = 0
        for (i, d) in twelve.prefix(12).enumerated() { sum += d * (i % 2 == 0 ? 1 : 3) }
        return (10 - sum % 10) % 10
    }

    /// 13 digits ready to draw: 12 digits get their check digit; 13 must have a correct one.
    static func ean13(_ s: String) -> [Int]? {
        let t = s.trimmingCharacters(in: .whitespaces)
        guard t.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        let digits = t.compactMap { $0.wholeNumberValue }
        if digits.count == 12 { return digits + [ean13CheckDigit(digits)] }
        if digits.count == 13, ean13CheckDigit(Array(digits.prefix(12))) == digits[12] { return digits }
        return nil
    }

    /// Why the barcode can't be made (nil = fine).
    static func problem(format: String, content: String) -> String? {
        switch format {
        case "ean13":
            let t = content.trimmingCharacters(in: .whitespaces)
            if t.isEmpty { return String(localized: "輸入 12 或 13 位數字") }
            if !t.allSatisfy({ $0.isASCII && $0.isNumber }) { return String(localized: "EAN-13 只能是數字") }
            if t.count != 12 && t.count != 13 { return String(localized: "EAN-13 要 12 或 13 位數字") }
            if ean13(t) == nil { return String(localized: "最後一位檢查碼不對") }
            return nil
        case "code128":
            if content.isEmpty { return String(localized: "輸入要編碼的內容") }
            if content.count > 80 { return String(localized: "Code 128 最多 80 個字") }
            if !content.unicodeScalars.allSatisfy({ (32...126).contains($0.value) }) {
                return String(localized: "Code 128 只能用英文、數字和一般符號")
            }
            return nil
        default:
            if content.isEmpty { return String(localized: "輸入要編碼的內容") }
            if content.count > 1000 { return String(localized: "內容太長了（最多 1000 字）") }
            return nil
        }
    }

    /// `\ ; , : "` escaped with a backslash.
    static func wifiEscape(_ s: String) -> String {
        var out = ""
        for ch in s {
            if "\\;,:\"".contains(ch) { out.append("\\") }
            out.append(ch)
        }
        return out
    }

    /// `WIFI:T:<WPA|WEP|nopass>;S:<ssid>;P:<password>;H:<true|false>;;`
    static func wifi(ssid: String, password: String, security: String, hidden: Bool) -> String {
        let t = ["WPA", "WEP", "nopass"].contains(security) ? security : "WPA"
        let p = t == "nopass" ? "" : password
        return "WIFI:T:\(t);S:\(wifiEscape(ssid));P:\(wifiEscape(p));H:\(hidden ? "true" : "false");;"
    }

    /// vCard text value escaping: `\` `,` `;` and new lines.
    static func vcardEscape(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: ",", with: "\\,")
            .replacingOccurrences(of: ";", with: "\\;")
            .replacingOccurrences(of: "\r\n", with: "\\n")
            .replacingOccurrences(of: "\n", with: "\\n")
    }

    /// vCard 3.0 with a name, a phone number and an email.
    static func vcard(name: String, phone: String, email: String) -> String {
        let n = vcardEscape(name.trimmingCharacters(in: .whitespaces))
        var lines = ["BEGIN:VCARD", "VERSION:3.0", "N:\(n);;;;", "FN:\(n)"]
        let tel = phone.trimmingCharacters(in: .whitespaces)
        if !tel.isEmpty { lines.append("TEL:\(vcardEscape(tel))") }
        let mail = email.trimmingCharacters(in: .whitespaces)
        if !mail.isEmpty { lines.append("EMAIL:\(vcardEscape(mail))") }
        lines.append("END:VCARD")
        return lines.joined(separator: "\r\n")
    }

    /// "https://" in front of a bare address ("dreamsworld.top").
    static func url(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty || t.contains("://") || t.lowercased().hasPrefix("mailto:") || t.lowercased().hasPrefix("tel:") { return t }
        return "https://" + t
    }

    /// "QR · Wi-Fi", "條碼 Code 128".
    static func formatLabel(_ item: ToolItem) -> String {
        switch item.format {
        case "code128": return String(localized: "條碼 Code 128")
        case "ean13": return String(localized: "條碼 EAN-13")
        default:
            switch item.qrType {
            case "wifi": return String(localized: "QR · Wi-Fi")
            case "contact": return String(localized: "QR · 聯絡人")
            case "text": return String(localized: "QR · 文字")
            case "url": return String(localized: "QR · 網址")
            default: return "QR"
            }
        }
    }
}

// MARK: - Storage (App Group widgets.json, shared with the widget)

enum ToolsFile {
    static var url: URL? {
        if let c = CloudStore.container { return c.appendingPathComponent("widgets.json") }
        // No App Group: keep working in the app's own folder (the widget can't see it).
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        if let dir { try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
        return dir?.appendingPathComponent("widgets.json")
    }

    static func load() -> ToolsDoc {
        guard let url, let data = try? Data(contentsOf: url) else { return ToolsDoc() }
        do {
            return try JSONDecoder().decode(ToolsDoc.self, from: data)
        } catch {
            AppLog.write("[widgets] widgets.json unreadable")
            return ToolsDoc()
        }
    }

    static func save(_ doc: ToolsDoc) {
        guard let url, let data = try? JSONEncoder().encode(doc) else { return }
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}

// MARK: - Sync API (`/api/widgets`)

struct ToolsResponse: Decodable, Sendable {
    var doc: ToolsDoc
    var updated: Int64

    enum CodingKeys: String, CodingKey { case doc, updated }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        doc = (try? c.decodeIfPresent(ToolsDoc.self, forKey: .doc)) ?? ToolsDoc()
        updated = (try? c.decodeIfPresent(Int64.self, forKey: .updated)) ?? 0
    }
}

extension API {
    static func widgets(timeout: TimeInterval = 20) async throws -> ToolsResponse {
        try decode(ToolsResponse.self, try await authed("GET", "api/widgets", timeout: timeout))
    }

    /// The server merges and answers with the merged document. Send `doc.forUpload`.
    static func putWidgets(_ doc: ToolsDoc) async throws -> ToolsResponse {
        struct Body: Encodable { var doc: ToolsDoc }
        return try decode(ToolsResponse.self, try await authed("PUT", "api/widgets", body: try json(Body(doc: doc))))
    }
}

enum ToolsSync {
    /// The widget's own read of the account's list (never an upload): at most every 15 minutes,
    /// so lists edited on a computer show up without opening the app.
    static func pullForWidget() async {
        guard Auth.shared.hasSession else { return }
        let defaults = CloudStore.shared.defaults
        if let last = defaults.object(forKey: "widgetsWidgetPull") as? Date, Date().timeIntervalSince(last) < 15 * 60 { return }
        defaults.set(Date(), forKey: "widgetsWidgetPull")
        do {
            let r = try await API.widgets(timeout: 10)
            let local = ToolsFile.load()
            let merged = ToolsMerge.merge(local: local, remote: r.doc)
            if merged != local { ToolsFile.save(merged) }
        } catch {
            AppLog.write("[widget] widgets pull failed: \(error)")
        }
    }
}

// MARK: - Pomodoro (the running timer is per device: App Group pomodoro.json, never synced)

struct PomodoroRun: Codable, Equatable, Sendable {
    /// work | short | long
    var phase = "work"
    /// Work sessions finished in this cycle.
    var done = 0
    /// Running: when the phase ends.
    var endsAt: Date?
    /// Paused: seconds left.
    var remaining: Double?

    func isRunning(at now: Date) -> Bool { (endsAt ?? .distantPast) > now }
    func isFinished(at now: Date) -> Bool { endsAt.map { $0 <= now } ?? false }
    var isPaused: Bool { remaining != nil }

    func duration(_ item: ToolItem) -> Double {
        switch phase {
        case "short": return Double(item.shortMinutes * 60)
        case "long": return Double(item.longMinutes * 60)
        default: return Double(item.workMinutes * 60)
        }
    }

    func secondsLeft(_ item: ToolItem, now: Date) -> Double {
        if let e = endsAt { return max(0, e.timeIntervalSince(now)) }
        if let r = remaining { return r }
        return duration(item)
    }

    var phaseTitle: String {
        switch phase {
        case "short": return String(localized: "短休息")
        case "long": return String(localized: "長休息")
        default: return String(localized: "專注")
        }
    }

    /// The next phase after this one ends.
    mutating func advance(_ item: ToolItem) {
        if phase == "work" {
            done += 1
            if done >= item.rounds {
                phase = "long"
                done = 0
            } else {
                phase = "short"
            }
        } else {
            phase = "work"
        }
        endsAt = nil
        remaining = nil
    }

    /// Start, pause or resume (a finished phase moves on to the next and starts it).
    mutating func toggle(_ item: ToolItem, now: Date) {
        if let e = endsAt {
            if e > now {
                remaining = e.timeIntervalSince(now)
                endsAt = nil
            } else {
                advance(item)
                endsAt = now.addingTimeInterval(duration(item))
            }
        } else if let r = remaining {
            endsAt = now.addingTimeInterval(r)
            remaining = nil
        } else {
            endsAt = now.addingTimeInterval(duration(item))
        }
    }

    /// "mm:ss" for a timer that isn't running.
    static func clock(_ seconds: Double) -> String {
        let s = max(0, Int(seconds.rounded(.up)))
        return String(format: "%02d:%02d", s / 60, s % 60)
    }
}

enum PomodoroStore {
    /// The widget's stand-in when no 番茄鐘 was added in the app.
    static let defaultId = "pomodoro_default"

    static var defaultItem: ToolItem {
        var i = ToolItem(kind: .pomodoro)
        i.id = defaultId
        return i
    }

    private static var url: URL? { CloudStore.container?.appendingPathComponent("pomodoro.json") }

    static func all() -> [String: PomodoroRun] {
        guard let url, let data = try? Data(contentsOf: url),
              let runs = try? JSONDecoder().decode([String: PomodoroRun].self, from: data) else { return [:] }
        return runs
    }

    static func run(_ id: String) -> PomodoroRun { all()[id] ?? PomodoroRun() }

    static func save(_ run: PomodoroRun, for id: String) {
        var runs = all()
        runs[id] = run
        guard let url, let data = try? JSONEncoder().encode(runs) else { return }
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    static func remove(_ id: String) {
        var runs = all()
        guard runs[id] != nil else { return }
        runs[id] = nil
        guard let url, let data = try? JSONEncoder().encode(runs) else { return }
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    @discardableResult
    static func toggle(_ item: ToolItem, now: Date = Date()) -> PomodoroRun {
        var r = run(item.id)
        r.toggle(item, now: now)
        save(r, for: item.id)
        return r
    }

    static func reset(_ id: String) { save(PomodoroRun(), for: id) }

    static func skip(_ item: ToolItem) {
        var r = run(item.id)
        r.advance(item)
        save(r, for: item.id)
    }

    /// The 番茄鐘 item (or the widget's default one).
    static func item(_ id: String?, in doc: ToolsDoc) -> ToolItem? {
        if let id, let i = doc.item(id), i.kind == .pomodoro { return i }
        if id == defaultId { return defaultItem }
        return nil
    }
}

// MARK: - Colours of a countdown

enum ToolColor {
    static let all = ["amber", "purple", "green", "red", "blue"]
}
