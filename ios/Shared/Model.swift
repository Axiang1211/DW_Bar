import Foundation

/// Fixed settings shared by the app and the widget.
enum AppConfig {
    static let appGroup = "group.app.dwbar"
    static let base = URL(string: "https://dwbar.app.dreamsworld.top")!
    static let privacyURL = URL(string: "https://dwbar.app.dreamsworld.top/privacy.html")!
    /// Where Google sign-in returns to (registered as the app's URL scheme).
    static let callbackScheme = "dwbar"
    static let callbackURL = "dwbar://auth"

    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "2.0.1"
    }

    static var build: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
    }
}

// MARK: - What the server sends (api.md)

struct Battery: Codable, Equatable, Sendable {
    var percent: Int
    var charging: Bool
    /// Low Power Mode, or Windows' energy saver (2.0.8). Older versions don't send it: nil.
    var low_power: Bool? = nil

    var isSaving: Bool { low_power == true }
    var level: Level { Level(battery: Double(percent), saving: isSaving) }
}

/// A Bluetooth device connected to a computer, or (2.0.7) to an iPhone or iPad. `percent` is nil
/// when it is connected but its battery can't be read.
struct BluetoothDevice: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var name: String
    /// headphones | mouse | keyboard | trackpad | gamepad | phone | other
    var kind: String?
    var percent: Int?
    var charging: Bool?
}

struct UsageWindow: Codable, Equatable, Sendable {
    var period: String
    var label: String
    /// Model group (Antigravity counts some models separately), e.g. "Claude and GPT models".
    var group: String?
    var used: Double
    var resets_at: Int?

    enum CodingKeys: String, CodingKey { case period, label, group, used, resets_at }

    /// Remaining percent as the computer last read it.
    var left: Double { max(0, min(100, 100 - used)) }
    var resetDate: Date? { resets_at.map { Date(timeIntervalSince1970: TimeInterval($0)) } }
    var isLong: Bool { period == "week" || period == "month" }

    /// True once the reset time has passed. The computer may be off, so nobody has read the
    /// new numbers yet, but the window is full again.
    func hasReset(at now: Date) -> Bool {
        guard let r = resetDate else { return false }
        return r <= now
    }

    /// Remaining percent at `now`: 100 after the reset time has passed.
    func left(at now: Date) -> Double { hasReset(at: now) ? 100 : left }

    /// The reset still ahead of `now` (nil once it has passed: the next one is unknown).
    func upcomingReset(at now: Date) -> Date? { hasReset(at: now) ? nil : resetDate }
}

extension UsageWindow {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        period = (try? c.decodeIfPresent(String.self, forKey: .period)) ?? "other"
        label = (try? c.decodeIfPresent(String.self, forKey: .label)) ?? ""
        group = try? c.decodeIfPresent(String.self, forKey: .group)
        used = (try? c.decodeIfPresent(Double.self, forKey: .used)) ?? 0
        resets_at = try? c.decodeIfPresent(Int.self, forKey: .resets_at)
    }
}

struct Agent: Codable, Equatable, Identifiable, Sendable {
    var agent: String
    var name: String
    var ok: Bool
    var plan: String?
    var notice: String?
    var updated: Int?
    /// Salted hash of the AI account's email (api.md); nil when the computer doesn't know it.
    var account: String?
    var windows: [UsageWindow]
    /// Paid credit left ("¥110.00"), for an AI without limits that this device reads itself
    /// (`PhoneAI`). It never goes to the server: computers don't send it, and it isn't uploaded.
    var balance: String? = nil

    enum CodingKeys: String, CodingKey { case agent, name, ok, plan, notice, updated, account, windows, balance }

    var id: String { agent }

    /// The short window (5 h, else day) and the long one (week, else month): the two that
    /// the ring draws. Everything that shows windows picks them the same way.
    var shortWindow: UsageWindow? { windows.first { $0.period == "five_hour" } ?? windows.first { $0.period == "day" } }
    var longWindow: UsageWindow? { windows.first { $0.period == "week" } ?? windows.first { $0.period == "month" } }
}

extension Agent {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        agent = try c.decode(String.self, forKey: .agent)
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? agent
        ok = (try? c.decodeIfPresent(Bool.self, forKey: .ok)) ?? false
        plan = try? c.decodeIfPresent(String.self, forKey: .plan)
        notice = try? c.decodeIfPresent(String.self, forKey: .notice)
        updated = try? c.decodeIfPresent(Int.self, forKey: .updated)
        account = try? c.decodeIfPresent(String.self, forKey: .account)
        windows = (try? c.decodeIfPresent(Lossy<UsageWindow>.self, forKey: .windows))?.items ?? []
        balance = try? c.decodeIfPresent(String.self, forKey: .balance)
    }
}

/// What one device last uploaded.
struct DeviceSnapshot: Codable, Equatable, Sendable {
    var v: Int
    var at: Int
    var battery: Battery?
    var agents: [Agent]
    var bluetooth: [BluetoothDevice]

    enum CodingKeys: String, CodingKey { case v, at, battery, agents, bluetooth }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(v, forKey: .v)
        try c.encode(at, forKey: .at)
        try c.encode(battery, forKey: .battery) // null when there is none
        try c.encode(agents, forKey: .agents)
        try c.encode(bluetooth, forKey: .bluetooth)
    }
}

extension DeviceSnapshot {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        v = (try? c.decodeIfPresent(Int.self, forKey: .v)) ?? 2
        at = (try? c.decodeIfPresent(Int.self, forKey: .at)) ?? 0
        battery = try? c.decodeIfPresent(Battery.self, forKey: .battery)
        agents = (try? c.decodeIfPresent(Lossy<Agent>.self, forKey: .agents))?.items ?? []
        bluetooth = (try? c.decodeIfPresent(Lossy<BluetoothDevice>.self, forKey: .bluetooth))?.items ?? []
    }
}

/// A device signed in to the account (a computer, or a phone like this one).
struct DeviceInfo: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var name: String
    /// windows | macos | ios | watchos
    var os: String
    /// computer | phone
    var kind: String
    var app_version: String?
    var updated: Int?
    var online: Bool?
    var snapshot: DeviceSnapshot?

    enum CodingKeys: String, CodingKey { case id, name, os, kind, app_version, updated, online, snapshot }

    var updatedDate: Date? { updated.map { Date(timeIntervalSince1970: TimeInterval($0)) } }
    var isComputer: Bool { kind != "phone" }

    /// Online = uploaded within 50 minutes (computers send a heartbeat every 30).
    func isOnline(at now: Date = .now) -> Bool {
        if let d = updatedDate { return now.timeIntervalSince(d) <= 50 * 60 }
        return online ?? false
    }

    /// An iPad (the server only knows "phone"; the name iOS gives says which).
    var isPad: Bool { os == "ios" && name.localizedCaseInsensitiveContains("ipad") }
    var isWatch: Bool { os == "watchos" }

    /// How long an iPhone's or iPad's own battery stays worth showing, with its age. iOS decides
    /// when an app may upload in the background, often hours apart, so a phone has no steady
    /// heartbeat like a computer. (Same as PHONE_BATTERY_SECS on the desktop.)
    static let phoneBatteryAge: TimeInterval = 6 * 3600

    /// The battery is recent enough to show. Its Bluetooth devices still need `isOnline`.
    func hasFreshBattery(at now: Date = .now) -> Bool {
        if isOnline(at: now) { return true }
        guard !isComputer, let d = updatedDate else { return false }
        return now.timeIntervalSince(d) <= Self.phoneBatteryAge
    }
}

extension DeviceInfo {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        os = (try? c.decodeIfPresent(String.self, forKey: .os)) ?? ""
        kind = (try? c.decodeIfPresent(String.self, forKey: .kind)) ?? "computer"
        app_version = try? c.decodeIfPresent(String.self, forKey: .app_version)
        updated = try? c.decodeIfPresent(Int.self, forKey: .updated)
        online = try? c.decodeIfPresent(Bool.self, forKey: .online)
        snapshot = try? c.decodeIfPresent(DeviceSnapshot.self, forKey: .snapshot)
    }
}

/// `GET /api/state`
struct CloudState: Codable, Equatable, Sendable {
    var now: Int
    var devices: [DeviceInfo]

    enum CodingKeys: String, CodingKey { case now, devices }
}

extension CloudState {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        now = (try? c.decodeIfPresent(Int.self, forKey: .now)) ?? Int(Date().timeIntervalSince1970)
        devices = (try? c.decodeIfPresent(Lossy<DeviceInfo>.self, forKey: .devices))?.items ?? []
    }
}

/// `GET /api/account`
struct AccountInfo: Codable, Equatable, Sendable {
    var id: String
    var email: String
    var providers: [String]
    var created: Int?
    var devices: [DeviceInfo]?
}

/// Decodes an array and skips the elements this version can't read, so one odd entry
/// never hides everything else.
struct Lossy<T: Decodable>: Decodable {
    var items: [T]

    private struct Skip: Decodable {
        init(from decoder: Decoder) throws {}
    }

    init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        var out: [T] = []
        while !c.isAtEnd {
            if let v = try? c.decode(T.self) {
                out.append(v)
            } else if (try? c.decode(Skip.self)) == nil {
                break
            }
        }
        items = out
    }
}

// MARK: - Display helpers

extension UsageWindow {
    /// The window's name as the app shows it ("5 小時", "每週").
    var displayName: String {
        switch period {
        case "five_hour": return String(localized: "5 小時")
        case "day": return String(localized: "每日")
        case "week": return String(localized: "每週")
        case "month": return String(localized: "本期")
        default: return plainLabel
        }
    }

    /// "5 小時額度", "每週額度" (the detail sheet's row titles).
    var quotaName: String {
        switch period {
        case "five_hour": return String(localized: "5 小時額度")
        case "day": return String(localized: "每日額度")
        case "week": return String(localized: "每週額度")
        case "month": return String(localized: "本期額度")
        default: return plainLabel
        }
    }

    /// The computer's label without the group prefix ("Gemini models · 額度" → "額度").
    var plainLabel: String {
        if let group, label.hasPrefix(group + " · ") {
            return String(label.dropFirst(group.count + 3))
        }
        return label.isEmpty ? String(localized: "額度") : label
    }

    /// "2時05分後恢復", "已重置", or nil when the reset time is unknown.
    func resetText(at now: Date) -> String? {
        if hasReset(at: now) { return String(localized: "已重置") }
        guard let c = Countdown.text(until: resetDate, now: now) else { return nil }
        return String(format: String(localized: "%@後恢復"), c)
    }

    /// A model group's name in the app's language.
    static func groupDisplayName(_ group: String) -> String {
        switch group.lowercased() {
        case "claude and gpt models": return String(localized: "Claude / GPT 模型")
        case "gemini models": return String(localized: "Gemini 模型")
        default: return group
        }
    }

    /// A short form for widgets ("Claude/GPT", "Gemini").
    static func groupShortName(_ group: String) -> String {
        switch group.lowercased() {
        case "claude and gpt models": return "Claude/GPT"
        case "gemini models": return "Gemini"
        default: return group
        }
    }
}

extension Agent {
    /// The window behind the big number and the thick bar: the short window (5 h / day), or
    /// the long one for weekly-only AIs. Matches what `Gauge` shows.
    var primaryWindow: UsageWindow? { shortWindow ?? longWindow }

    /// The window drawn as the thin purple bar: the long one, when there is also a short one.
    var weeklyWindow: UsageWindow? { shortWindow != nil ? longWindow : nil }

    /// What to show instead of a percentage: the credit left, for an AI that has no limits.
    var balanceText: String? { ok && windows.isEmpty ? balance : nil }

    /// Any other windows the computer sent (shown as extra thin bars, so nothing is hidden).
    var otherWindows: [UsageWindow] {
        let p = primaryWindow, w = weeklyWindow
        return windows.filter { $0 != p && $0 != w }
    }

    /// The colour level of the thick bar: grey while a spent long window blocks the short one.
    func barLevel(at now: Date) -> Level {
        let g = Gauge(self, now: now)
        return g.blocked ? .off : g.level
    }
}

enum Level: String, Sendable {
    case ok, warn, crit, off, none

    init(remaining: Double?) {
        guard let r = remaining else { self = .none; return }
        self = r >= 50 ? .ok : r >= 20 ? .warn : .crit
    }

    /// A device's battery, the same everywhere: 50 % and up green, 20 to 49 % orange, 19 % and
    /// below red. In Low Power Mode there is no green: 20 % and up is orange.
    init(battery percent: Double?, saving: Bool) {
        let level = Level(remaining: percent)
        self = saving && level == .ok ? .warn : level
    }
}

/// How one AI is drawn — the same rules as the desktop capsule (`gauge()` in common.js).
/// * split: the short window (5 h / day) as the outer ring, the long one (week / month)
///   as the inner circle. A spent long window blocks the short one (drawn grey).
/// * laps: only a long window, drawn as two full circles in the level colour.
struct Gauge {
    enum Mode { case split, laps }
    var mode: Mode
    /// Remaining percent to show.
    var main: Double?
    var short: Double?
    var long: Double?
    var blocked: Bool
    var level: Level
    /// When the shown number comes back.
    var reset: Date?
    /// The shown window's reset time has passed since the computer last uploaded.
    var didReset: Bool

    init(_ a: Agent, now: Date = .now) {
        let s = a.shortWindow
        let l = a.longWindow
        short = s?.left(at: now)
        long = l?.left(at: now)
        let shown: UsageWindow?
        if s == nil, let l {
            mode = .laps
            main = l.left(at: now)
            blocked = false
            level = Level(remaining: main)
            shown = l
        } else {
            mode = .split
            blocked = (s != nil && (long ?? 100) < 0.5)
            main = short ?? long
            level = blocked ? .off : Level(remaining: short)
            if blocked {
                shown = l
            } else if let s, s.resets_at != nil {
                shown = s
            } else {
                shown = l ?? s
            }
        }
        reset = shown?.upcomingReset(at: now)
        didReset = shown?.hasReset(at: now) ?? false
        if !a.ok { level = .none; main = nil; didReset = false }
    }

    /// What's really usable: 0 while the weekly window blocks the short one.
    var effective: Double? { blocked ? 0 : main }
}

// MARK: - Merging devices (api.md: same agent + same account hash → newest wins)

/// A device that reported an AI, and when.
struct AISource: Codable, Equatable, Identifiable, Sendable {
    var deviceId: String
    var deviceName: String
    var os: String
    var updated: Int
    var online: Bool

    var id: String { deviceId }
    var updatedDate: Date { Date(timeIntervalSince1970: TimeInterval(updated)) }
}

/// One AI account, merged across every computer that reports it.
struct AIEntry: Equatable, Identifiable, Sendable {
    var agent: Agent
    /// Newest first.
    var sources: [AISource]
    /// The AI's name, with the computer added when the same AI shows up with two accounts.
    var displayName: String

    var id: String { "\(agent.agent)|\(agent.account ?? "")" }

    /// The AI split by model group (Antigravity), or one slice with every window.
    var slices: [AISlice] {
        var groups: [String?] = []
        for w in agent.windows where !groups.contains(w.group) {
            groups.append(w.group)
        }
        if groups.count <= 1 {
            let only: String? = groups.first ?? nil
            return [AISlice(entry: self, group: only, agent: agent)]
        }
        return groups.map { g in
            var a = agent
            a.windows = agent.windows.filter { $0.group == g }
            return AISlice(entry: self, group: g, agent: a)
        }
    }

    /// Several model groups, each with its own quota.
    var isGrouped: Bool { slices.count > 1 }

    /// The slice that runs out first (what a single row shows).
    func tightestSlice(at now: Date) -> AISlice {
        let all = slices
        return all.min { ($0.remaining(at: now) ?? 101) < ($1.remaining(at: now) ?? 101) } ?? all[0]
    }
}

/// One AI, or one model group of an AI: the unit that rows, widgets and the AI picker use.
struct AISlice: Equatable, Identifiable, Sendable {
    var entry: AIEntry
    var group: String?
    /// The AI with only this group's windows.
    var agent: Agent

    var id: String { "\(entry.id)|\(group ?? "")" }
    var name: String { entry.displayName }
    var groupName: String? { group.map(UsageWindow.groupDisplayName) }
    var groupShort: String? { group.map(UsageWindow.groupShortName) }
    /// "Antigravity · Claude / GPT 模型"
    var fullName: String { groupName.map { "\(name) · \($0)" } ?? name }

    /// The number the app leads with: what's left of the 5-hour window (weekly for
    /// weekly-only AIs), 0 while a spent weekly window blocks it.
    func remaining(at now: Date) -> Double? {
        guard agent.ok else { return nil }
        return Gauge(agent, now: now).effective
    }
}

extension CloudState {
    /// Every AI account across the devices (or one device), merged per api.md.
    func entries(onlyDevice: String? = nil) -> [AIEntry] {
        struct Group {
            var agentId: String
            var account: String?
            var best: Agent
            var bestUpdated: Int
            var sources: [AISource]
            var key: String { "\(agentId)|\(account ?? "")" }
        }
        let devs = devices
            .filter { onlyDevice == nil || $0.id == onlyDevice }
            .sorted { ($0.updated ?? 0) > ($1.updated ?? 0) }
        let nowDate = Date()
        var groups: [Group] = []
        for d in devs {
            guard let snap = d.snapshot else { continue }
            for a in snap.agents {
                let when = a.updated ?? snap.at
                let src = AISource(deviceId: d.id, deviceName: d.name, os: d.os, updated: when, online: d.isOnline(at: nowDate))
                if let i = groups.firstIndex(where: { $0.agentId == a.agent && $0.account == a.account }) {
                    if !groups[i].sources.contains(where: { $0.deviceId == d.id }) {
                        groups[i].sources.append(src)
                    }
                    if when > groups[i].bestUpdated {
                        groups[i].best = a
                        groups[i].bestUpdated = when
                    }
                } else {
                    groups.append(Group(agentId: a.agent, account: a.account, best: a, bestUpdated: when, sources: [src]))
                }
            }
        }
        let order = groups.map(\.key)
        // No account hash: merge by agent only, into that AI's newest account.
        var folded: [Group] = groups.filter { $0.account != nil }
        for u in groups where u.account == nil {
            let targets = folded.indices.filter { folded[$0].agentId == u.agentId }
            if let t = targets.max(by: { folded[$0].bestUpdated < folded[$1].bestUpdated }) {
                for s in u.sources where !folded[t].sources.contains(where: { $0.deviceId == s.deviceId }) {
                    folded[t].sources.append(s)
                }
                if u.bestUpdated > folded[t].bestUpdated {
                    folded[t].best = u.best
                    folded[t].bestUpdated = u.bestUpdated
                }
            } else {
                folded.append(u)
            }
        }
        // Keep the order the AIs first appeared in (newest device first).
        folded.sort { (order.firstIndex(of: $0.key) ?? 0) < (order.firstIndex(of: $1.key) ?? 0) }
        var counts: [String: Int] = [:]
        for g in folded { counts[g.agentId, default: 0] += 1 }
        return folded.map { g in
            var best = g.best
            best.account = g.account
            let srcs = g.sources.sorted { $0.updated > $1.updated }
            var name = best.name
            if (counts[g.agentId] ?? 0) > 1, let first = srcs.first {
                name = "\(best.name) · \(first.deviceName)"
            }
            return AIEntry(agent: best, sources: srcs, displayName: name)
        }
    }

    /// Every slice (AI or model group) across the devices.
    func slices(onlyDevice: String? = nil) -> [AISlice] {
        entries(onlyDevice: onlyDevice).flatMap(\.slices)
    }

    /// The window with the least left across every AI: the overview's "最快用完".
    func lowestWindow(at now: Date) -> (slice: AISlice, window: UsageWindow)? {
        var best: (slice: AISlice, window: UsageWindow, left: Double)?
        for s in slices() where s.agent.ok {
            for w in s.agent.windows {
                let left = w.left(at: now)
                if let b = best, b.left <= left { continue }
                best = (s, w, left)
            }
        }
        guard let b = best else { return nil }
        return (b.slice, b.window)
    }

    /// Bluetooth devices from every computer and phone (or one), one entry per device (newest
    /// wins), with the device that read it. Lowest battery first, unknown ones last.
    func bluetooth(onlyDevice: String? = nil, now: Date = .now) -> [BluetoothItem] {
        var out: [BluetoothItem] = []
        let devs = devices
            .filter { onlyDevice == nil || $0.id == onlyDevice }
            .sorted { ($0.updated ?? 0) > ($1.updated ?? 0) }
        for d in devs {
            for b in d.snapshot?.bluetooth ?? [] {
                // iPhones know most devices by a number of their own, so with a phone the name decides.
                let twin = out.firstIndex { o in
                    o.device.id == b.id || ((o.fromPhone || !d.isComputer) && o.sourceId != d.id && o.device.sameName(as: b))
                }
                let item = BluetoothItem(device: b, sourceId: d.id, sourceName: d.name, fromPhone: !d.isComputer)
                if let twin {
                    // A phone only knows the headphones' name; a computer that reads them now knows more.
                    if out[twin].device.percent == nil, b.percent != nil, d.isOnline(at: now) { out[twin] = item }
                } else {
                    out.append(item)
                }
            }
        }
        return out.sorted { ($0.device.percent ?? 101) < ($1.device.percent ?? 101) }
    }

    /// The same Bluetooth device's battery as another device that is online reads it (this phone
    /// shows a pair of headphones whose battery iOS doesn't tell, but the Mac does).
    func otherReading(of b: BluetoothDevice, except deviceId: String, now: Date = .now) -> BluetoothItem? {
        for d in devices where d.id != deviceId && d.isOnline(at: now) {
            if let hit = d.snapshot?.bluetooth.first(where: { $0.percent != nil && ($0.id == b.id || $0.sameName(as: b)) }) {
                return BluetoothItem(device: hit, sourceId: d.id, sourceName: d.name, fromPhone: !d.isComputer)
            }
        }
        return nil
    }

    /// Computers first, then phones; each by name.
    var sortedDevices: [DeviceInfo] {
        devices.sorted {
            if $0.isComputer != $1.isComputer { return $0.isComputer }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }
}

extension BluetoothDevice {
    func sameName(as other: BluetoothDevice) -> Bool {
        func plain(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        return plain(name) == plain(other.name)
    }
}

/// A Bluetooth device and the computer or phone that read it.
struct BluetoothItem: Identifiable, Equatable, Sendable {
    var device: BluetoothDevice
    var sourceId: String
    var sourceName: String
    var fromPhone = false
    var id: String { device.id }
}

// MARK: - Names

enum Names {
    static func os(_ os: String) -> String {
        switch os {
        case "macos": return "macOS"
        case "windows": return "Windows"
        case "ios": return "iOS"
        case "watchos": return "watchOS"
        default: return os
        }
    }

    static func os(of d: DeviceInfo) -> String { d.isPad ? "iPadOS" : os(d.os) }

    static func bluetoothKind(_ kind: String?) -> String {
        switch kind {
        case "headphones": return String(localized: "耳機")
        case "mouse": return String(localized: "滑鼠")
        case "keyboard": return String(localized: "鍵盤")
        case "trackpad": return String(localized: "觸控板")
        case "gamepad": return String(localized: "遊戲手把")
        case "phone": return String(localized: "手機")
        default: return String(localized: "其他")
        }
    }

    static func bluetoothSymbol(_ kind: String?) -> String {
        switch kind {
        case "headphones": return "headphones"
        case "mouse": return "computermouse"
        case "keyboard": return "keyboard"
        case "trackpad": return "rectangle.and.hand.point.up.left"
        case "gamepad": return "gamecontroller"
        case "phone": return "iphone"
        default: return "dot.radiowaves.left.and.right"
        }
    }

    static func deviceSymbol(_ d: DeviceInfo) -> String {
        if d.isWatch { return "applewatch" }
        if !d.isComputer { return d.isPad ? "ipad" : "iphone" }
        return d.os == "macos" ? "laptopcomputer" : "pc"
    }

    /// "剛剛", "2 分鐘前".
    static func ago(_ date: Date, now: Date = .now) -> String {
        if now.timeIntervalSince(date) < 60 { return String(localized: "剛剛") }
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .full
        return f.localizedString(for: date, relativeTo: now)
    }

    /// The reset as a clock time: "15:40", or "週二 15:40" when it is more than 20 hours away.
    static func clock(_ date: Date, now: Date = .now) -> String {
        if date.timeIntervalSince(now) > 20 * 3600 {
            return date.formatted(.dateTime.weekday(.abbreviated).hour().minute())
        }
        return date.formatted(date: .omitted, time: .shortened)
    }
}

// MARK: - Demo

extension CloudState {
    /// Sample data for the demo, the widget gallery and placeholders: two computers with
    /// Bluetooth devices, several AIs, and Antigravity's two model groups.
    static func demo(now: Date = .now) -> CloudState {
        let t = Int(now.timeIntervalSince1970)
        func w(_ p: String, _ used: Double, _ hours: Double?, group: String? = nil) -> UsageWindow {
            let name = p == "five_hour" ? "5 小時" : "每週"
            return UsageWindow(period: p, label: group.map { "\($0) · \(name)" } ?? name, group: group, used: used,
                               resets_at: hours.map { t + Int($0 * 3600) })
        }
        let cg = "Claude and GPT models", gm = "Gemini models"
        let lang = Locale.preferredLanguages.first ?? "zh-Hant"
        func say(_ hant: String, _ hans: String, _ en: String) -> String { lang.hasPrefix("en") ? en : lang.hasPrefix("zh-Hans") ? hans : hant }
        let mac = DeviceInfo(
            id: "demo-mac", name: "MacBook Pro", os: "macos", kind: "computer", app_version: "2.1.0",
            updated: t - 40, online: true,
            snapshot: DeviceSnapshot(
                v: 2, at: t - 40, battery: Battery(percent: 88, charging: true),
                agents: [
                    Agent(agent: "claude", name: "Claude", ok: true, plan: "Max", notice: nil, updated: t - 40,
                          account: "c3d4e5f60718293a", windows: [w("five_hour", 28, 2.24), w("week", 42, 90)]),
                    Agent(agent: "codex", name: "Codex", ok: true, plan: "Plus", notice: nil, updated: t - 40,
                          account: "b2c3d4e5f6071829", windows: [w("five_hour", 62, 1.4), w("week", 36, 70)]),
                    Agent(agent: "gemini", name: "Gemini", ok: true, plan: "Pro", notice: nil, updated: t - 40,
                          account: "d4e5f60718293a4b", windows: [w("five_hour", 86, 0.8), w("week", 53, 69)]),
                    Agent(agent: "antigravity", name: "Antigravity", ok: true, plan: "Pro", notice: nil, updated: t - 40,
                          account: "a1b2c3d4e5f60718",
                          windows: [w("five_hour", 12, 3.4, group: cg), w("week", 20, 120, group: cg),
                                    w("five_hour", 9, 3.4, group: gm), w("week", 31, 120, group: gm)]),
                ],
                bluetooth: [
                    BluetoothDevice(id: "bt:demo01", name: "AirPods Pro", kind: "headphones", percent: 80, charging: false),
                    BluetoothDevice(id: "bt:demo02", name: "Magic Mouse", kind: "mouse", percent: 45, charging: false),
                ]))
        let pc = DeviceInfo(
            id: "demo-pc", name: say("Windows 筆電", "Windows 笔记本", "Windows laptop"), os: "windows", kind: "computer", app_version: "2.1.0",
            updated: t - 55, online: true,
            snapshot: DeviceSnapshot(
                v: 2, at: t - 55, battery: Battery(percent: 76, charging: false),
                agents: [
                    Agent(agent: "claude", name: "Claude", ok: true, plan: "Max", notice: nil, updated: t - 55,
                          account: "c3d4e5f60718293a", windows: [w("five_hour", 28, 2.24), w("week", 42, 90)]),
                ],
                bluetooth: [
                    BluetoothDevice(id: "bt:demo03", name: say("藍牙耳機", "蓝牙耳机", "Headphones"), kind: "headphones", percent: 60, charging: false),
                    BluetoothDevice(id: "bt:demo04", name: say("藍牙鍵盤", "蓝牙键盘", "Keyboard"), kind: "keyboard", percent: 12, charging: false),
                ]))
        let pad = DeviceInfo(
            id: "demo-ipad", name: UserDefaults.standard.bool(forKey: "dwpad") ? "iPhone" : "iPad", os: "ios", kind: "phone", app_version: "2.1.0",
            updated: t - 90, online: true,
            snapshot: DeviceSnapshot(
                v: 2, at: t - 90, battery: Battery(percent: 64, charging: true), agents: [],
                bluetooth: []))
        return CloudState(now: t, devices: [mac, pc, pad])
    }
}
