import SwiftUI

// Pieces of the 小工具 that the app and the widgets both draw.

extension Palette {
    /// A countdown's colour (amber | purple | green | red | blue).
    static func tool(_ name: String) -> Color {
        switch name {
        case "purple": return weekly
        case "green": return ok
        case "red": return crit
        case "blue": return fixed(0x4C9BF0)
        default: return amber
        }
    }

    /// The same colour as text on the page (amber is darker on white).
    static func toolText(_ name: String) -> Color {
        name == "amber" || !ToolColor.all.contains(name) ? accentText : tool(name)
    }
}

// MARK: - 電量｜AI entries, read from the account's state

struct MixCell: Identifiable {
    enum Kind { case battery, ai, divider }

    var id: Int
    var kind: Kind
    var name: String = ""
    /// Battery percent, or the AI's remaining percent.
    var percent: Double?
    var charging = false
    var symbol = "battery.100"
    /// AI only.
    var agent: Agent?
    var level: Level = .none
    /// The device (or the computer that reads this Bluetooth device) is offline: no number.
    var offline = false
    /// A device in Low Power Mode: yellow at any percent.
    var saver = false

    var color: Color {
        switch kind {
        case .ai: return Palette.color(level)
        default: return saver ? Palette.saver : Palette.color(Level(remaining: percent))
        }
    }

    /// The percent as text beside the ring or bar.
    var textColor: Color { saver ? Palette.saverText : Palette.text }

    var percentText: String {
        if offline { return String(localized: "斷線") }
        return percent.map { "\(Int($0.rounded()))%" } ?? "–"
    }
}

enum MixResolver {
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

    /// What each entry shows now. `thisDevice` is this iPhone's id on the account; its battery
    /// comes from `localBattery` when given (the app), else from what it last uploaded.
    static func cells(_ entries: [MixEntry], state: CloudState?, thisDevice: String, thisName: String,
                      localBattery: Battery? = nil, now: Date) -> [MixCell] {
        var out: [MixCell] = []
        for (n, e) in entries.enumerated() {
            switch e.type {
            case "divider":
                out.append(MixCell(id: n, kind: .divider))
            case "battery":
                if e.device == "this" || e.device == thisDevice || e.device.isEmpty {
                    let b = localBattery ?? state?.devices.first(where: { $0.id == thisDevice })?.snapshot?.battery
                    out.append(MixCell(id: n, kind: .battery, name: thisName, percent: b.map { Double($0.percent) },
                                       charging: b?.charging ?? false, symbol: DeviceFacts.model.hasPrefix("iPad") ? "ipad" : "iphone",
                                       saver: b?.isSaving ?? false))
                } else {
                    let d = state?.devices.first(where: { $0.id == e.device })
                    // Offline: its battery is old, so the cell says 斷線 instead of a number.
                    // (An iPhone or iPad keeps its last battery for a few hours: iOS uploads it rarely.)
                    let offline = d.map { !$0.hasFreshBattery(at: now) } ?? false
                    let b = offline ? nil : d?.snapshot?.battery
                    out.append(MixCell(id: n, kind: .battery, name: d?.name ?? String(localized: "已移除的裝置"),
                                       percent: b.map { Double($0.percent) }, charging: b?.charging ?? false,
                                       symbol: d.map(Names.deviceSymbol) ?? "laptopcomputer", offline: offline,
                                       saver: b?.isSaving ?? false))
                }
            case "bt":
                let source = state?.devices.first(where: { $0.id == e.device })
                let fromDevice = source?.snapshot?.bluetooth.first(where: { $0.id == e.btId })
                let fallback = state?.bluetooth().first(where: { $0.device.id == e.btId })
                var any = fromDevice ?? fallback?.device
                // The computer that reads it is offline: the number is old, so the cell says 斷線.
                let reader = fromDevice != nil ? source : state?.devices.first(where: { $0.id == fallback?.sourceId })
                var offline = reader.map { !$0.isOnline(at: now) } ?? false
                // Another device that is online reads it too: show that instead of nothing.
                if let b = any, offline || b.percent == nil,
                   let other = state?.otherReading(of: b, except: reader?.id ?? "", now: now) {
                    any = other.device
                    offline = false
                }
                out.append(MixCell(id: n, kind: .battery, name: any?.name ?? String(localized: "藍牙裝置"),
                                   percent: offline ? nil : any?.percent.map(Double.init),
                                   charging: offline ? false : (any?.charging ?? false),
                                   symbol: bluetoothSymbol(any?.kind), offline: offline))
            case "ai":
                let accountAIs = state?.entries(onlyDevice: e.device.isEmpty ? nil : e.device) ?? []
                if let entry = accountAIs.first(where: { $0.agent.agent == e.agent }) {
                    let slice = entry.tightestSlice(at: now)
                    let g = Gauge(slice.agent, now: now)
                    out.append(MixCell(id: n, kind: .ai, name: entry.agent.name, percent: slice.remaining(at: now),
                                       symbol: "sparkles", agent: slice.agent, level: g.blocked ? .off : g.level))
                } else {
                    out.append(MixCell(id: n, kind: .ai, name: aiName(e.agent), symbol: "sparkles"))
                }
            default:
                continue
            }
        }
        return out
    }

    /// "claude" → "Claude" (for an AI that isn't in the state).
    static func aiName(_ agent: String) -> String {
        agent.prefix(1).uppercased() + agent.dropFirst()
    }

    /// The widget's stand-in when no 電量｜AI item was added: this iPhone, then the AIs.
    static func defaultEntries(_ state: CloudState?) -> [MixEntry] {
        var e: [MixEntry] = [.battery(device: "this")]
        if let bt = state?.bluetooth().first { e.append(.bluetooth(device: bt.sourceId, id: bt.device.id)) }
        e.append(.divider)
        for a in (state?.entries() ?? []).prefix(2) { e.append(.ai(a.agent.agent)) }
        return e
    }
}

// MARK: - World clock

enum ClockText {
    /// "14:05" / "2:05 PM" in `zone`.
    static func time(_ date: Date, zone: TimeZone, h24: Bool) -> String {
        let f = DateFormatter()
        f.locale = Locale.current
        f.timeZone = zone
        if h24 {
            f.dateFormat = "HH:mm"
        } else {
            f.setLocalizedDateFormatFromTemplate("hmma")
        }
        return f.string(from: date)
    }

    /// "今天" / "明天" / "昨天" in `zone`, seen from here.
    static func day(_ date: Date, zone: TimeZone) -> String {
        var here = Calendar(identifier: .gregorian)
        here.timeZone = .current
        var there = here
        there.timeZone = zone
        let a = here.dateComponents([.year, .month, .day], from: date)
        let b = there.dateComponents([.year, .month, .day], from: date)
        guard let da = here.date(from: a), let db = here.date(from: b) else { return String(localized: "今天") }
        let diff = here.dateComponents([.day], from: da, to: db).day ?? 0
        if diff > 0 { return String(localized: "明天") }
        if diff < 0 { return String(localized: "昨天") }
        return String(localized: "今天")
    }

    /// "+8 小時" / "−2.5 小時" / "" (same as here).
    static func offset(_ date: Date, zone: TimeZone) -> String {
        let diff = zone.secondsFromGMT(for: date) - TimeZone.current.secondsFromGMT(for: date)
        if diff == 0 { return "" }
        let hours = Double(diff) / 3600
        let n = hours == hours.rounded() ? String(Int(hours)) : String(format: "%.1f", hours)
        let signed = diff > 0 ? "+" + n : n.replacingOccurrences(of: "-", with: "−")
        return String(format: String(localized: "%@ 小時"), signed)
    }
}
