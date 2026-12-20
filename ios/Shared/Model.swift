import Foundation

/// What DW Bar on the computer uploads (decrypted). Mirrors `dwbar_core::phone::snapshot`.
struct SyncSnapshot: Codable, Equatable {
    /// The newest snapshot format this app understands.
    static let supportedVersion = 1

    var v: Int
    var at: Int
    var device: Device
    var battery: Battery?
    var agents: [Agent]

    struct Device: Codable, Equatable {
        var name: String
        var os: String
    }

    struct Battery: Codable, Equatable {
        var percent: Int
        var charging: Bool
    }

    var updated: Date { Date(timeIntervalSince1970: TimeInterval(at)) }

    /// The computer uploads at least every 30 minutes while it is on.
    func isStale(now: Date = .now) -> Bool { now.timeIntervalSince(updated) > 50 * 60 }
}

struct Agent: Codable, Equatable, Identifiable {
    var agent: String
    var name: String
    var ok: Bool
    var plan: String?
    var notice: String?
    var updated: Int?
    var windows: [UsageWindow]

    var id: String { agent }

    /// The short window (5 h, else day) and the long one (week, else month): the two that
    /// the ring draws. Everything that shows windows picks them the same way.
    var shortWindow: UsageWindow? { windows.first { $0.period == "five_hour" } ?? windows.first { $0.period == "day" } }
    var longWindow: UsageWindow? { windows.first { $0.period == "week" } ?? windows.first { $0.period == "month" } }
}

struct UsageWindow: Codable, Equatable {
    var period: String
    var label: String
    var used: Double
    var resets_at: Int?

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
    /// The window's name as the app shows it ("5 小時", "每週").
    var displayName: String {
        switch period {
        case "five_hour": return String(localized: "5 小時")
        case "day": return String(localized: "每日")
        case "week": return String(localized: "每週")
        case "month": return String(localized: "本期")
        default: return label
        }
    }

    /// "2時05分後重置", "已重置", or nil when the reset time is unknown.
    func resetText(at now: Date) -> String? {
        if hasReset(at: now) { return String(localized: "已重置") }
        guard let c = Countdown.text(until: resetDate, now: now) else { return nil }
        return String(format: String(localized: "%@後重置"), c)
    }
}

extension Agent {
    /// The window behind the big number and the thick bar: the short window (5 h / day), or
    /// the long one for weekly-only AIs. Matches what `Gauge` shows.
    var primaryWindow: UsageWindow? { shortWindow ?? longWindow }

    /// The window drawn as the thin purple bar: the long one, when there is also a short one.
    var weeklyWindow: UsageWindow? { shortWindow != nil ? longWindow : nil }

    /// Any other windows the computer sent (shown as extra thin bars, so nothing is hidden).
    var otherWindows: [UsageWindow] {
        let p = primaryWindow, w = weeklyWindow
        return windows.filter { $0 != p && $0 != w }
    }
}

enum Level: String {
    case ok, warn, crit, off, none

    init(remaining: Double?) {
        guard let r = remaining else { self = .none; return }
        self = r >= 50 ? .ok : r >= 20 ? .warn : .crit
    }
}

/// How one AI is drawn — the same rules as the desktop capsule (`gauge()` in common.js).
/// * split: the short window (5 h / day) as the upper half arc, the long one (week / month)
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
}

extension SyncSnapshot {
    /// Sample data for the widget gallery and the app's demo mode.
    static let demo: SyncSnapshot = {
        let now = Int(Date().timeIntervalSince1970)
        func w(_ p: String, _ used: Double, _ hours: Double) -> UsageWindow {
            UsageWindow(period: p, label: p == "five_hour" ? "5 小時" : "每週", used: used, resets_at: now + Int(hours * 3600))
        }
        return SyncSnapshot(
            v: 1, at: now,
            device: .init(name: "MacBook", os: "macos"),
            battery: .init(percent: 60, charging: true),
            agents: [
                Agent(agent: "claude", name: "Claude", ok: true, plan: "Pro", notice: nil, updated: now, windows: [w("five_hour", 7, 4.4), w("week", 64, 99)]),
                Agent(agent: "codex", name: "Codex", ok: true, plan: "Plus", notice: nil, updated: now, windows: [w("five_hour", 58, 1.2), w("week", 35, 70)]),
                Agent(agent: "gemini", name: "Gemini", ok: true, plan: "Pro", notice: nil, updated: now, windows: [w("five_hour", 0, 4.9), w("week", 42, 69)]),
                Agent(agent: "antigravity", name: "Antigravity", ok: true, plan: nil, notice: nil, updated: now, windows: [w("week", 18, 40)]),
            ])
    }()
}
