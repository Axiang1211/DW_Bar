import SwiftUI

/// One battery as the watch shows it: a device signed in to the account, or a Bluetooth device
/// that one of them reads.
struct WatchBattery: Identifiable, Equatable, Sendable {
    /// "dev:<device id>" or "bt:…" (the server's Bluetooth ids already start that way).
    var id: String
    var name: String
    /// What kind of device it is, for the corners of the face: 滑鼠, 筆電, iPhone.
    var short: String
    var symbol: String
    /// nil = 斷線: the last reading is too old to show.
    var percent: Int?
    var charging = false
    var saving = false
    var updated: Date?

    var level: Level { percent == nil ? .off : Level(battery: percent.map(Double.init), saving: saving) }
    var color: Color { Palette.color(level) }
}

extension CloudState {
    /// Every battery worth showing: this watch, iPhone and iPad, computers, then Bluetooth
    /// devices. The same rules as the iPhone app: a computer counts for 50 minutes after its last
    /// upload, a phone or watch for 6 hours, a Bluetooth device while the one reading it is online.
    /// `mine` is this watch's own battery, read just now.
    func watchBatteries(thisId: String, mine: Battery? = nil, now: Date) -> [WatchBattery] {
        func rank(_ d: DeviceInfo) -> Int { d.id == thisId ? 0 : d.isWatch ? 1 : !d.isComputer ? 2 : 3 }
        var out: [WatchBattery] = []
        let sorted = devices.sorted {
            rank($0) != rank($1) ? rank($0) < rank($1) : $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        for d in sorted {
            let here = d.id == thisId
            guard let b = (here ? mine : nil) ?? d.snapshot?.battery else { continue }
            let fresh = (here && mine != nil) || d.hasFreshBattery(at: now)
            out.append(WatchBattery(id: "dev:\(d.id)", name: d.name, short: Names.deviceKind(d), symbol: Names.deviceSymbol(d),
                                    percent: fresh ? b.percent : nil, charging: fresh && b.charging,
                                    saving: b.isSaving, updated: d.updatedDate))
        }
        let online = Set(devices.filter { $0.isOnline(at: now) }.map(\.id))
        for item in bluetooth(now: now) where online.contains(item.sourceId) {
            guard let p = item.device.percent else { continue }
            out.append(WatchBattery(id: item.id, name: item.device.name, short: Names.bluetoothShort(item.device), symbol: Names.bluetoothSymbol(item.device.kind),
                                    percent: p, charging: item.device.charging == true,
                                    updated: devices.first { $0.id == item.sourceId }?.updatedDate))
        }
        return out
    }

    /// A pinned one: also while it can't be read (斷線), with its own name and symbol.
    func watchBattery(id: String, in all: [WatchBattery]) -> WatchBattery {
        if let b = all.first(where: { $0.id == id }) { return b }
        if let d = devices.first(where: { "dev:\($0.id)" == id }) {
            return WatchBattery(id: id, name: d.name, short: Names.deviceKind(d), symbol: Names.deviceSymbol(d))
        }
        if let b = devices.lazy.flatMap({ $0.snapshot?.bluetooth ?? [] }).first(where: { $0.id == id }) {
            return WatchBattery(id: id, name: b.name, short: Names.bluetoothShort(b), symbol: Names.bluetoothSymbol(b.kind))
        }
        return WatchBattery(id: id, name: String(localized: "已移除的裝置"), short: "–", symbol: "questionmark")
    }

    /// AIs with a number, the one that runs out first at the front.
    func watchAIs(now: Date) -> [AISlice] {
        slices().filter { $0.remaining(at: now) != nil }
            .sorted { ($0.remaining(at: now) ?? 101) < ($1.remaining(at: now) ?? 101) }
    }

    /// One line per AI (its model group that runs out first), for the small spaces.
    func watchTopAIs(now: Date) -> [AISlice] {
        var seen = Set<String>()
        return watchAIs(now: now).filter { seen.insert($0.entry.id).inserted }
    }

    /// The iPhone app's sample data, with a watch and an iPhone.
    static func watchDemo(now: Date = .now) -> CloudState {
        var s = demo(now: now)
        let t = Int(now.timeIntervalSince1970)
        func device(_ id: String, _ name: String, _ os: String, _ battery: Battery) -> DeviceInfo {
            DeviceInfo(id: id, name: name, os: os, kind: "phone", app_version: "2.0.9", updated: t - 60, online: true,
                       snapshot: DeviceSnapshot(v: 2, at: t - 60, battery: battery, agents: [], bluetooth: []))
        }
        s.devices.append(device("demo-watch", "Apple Watch", "watchos", Battery(percent: 91, charging: false)))
        s.devices.append(device("demo-iphone", "iPhone", "ios", Battery(percent: 58, charging: false, low_power: true)))
        return s
    }
}

extension Array where Element == WatchBattery {
    /// The ones that matter first for a small space: lowest battery first, without the offline ones.
    var lowestFirst: [WatchBattery] {
        filter { $0.percent != nil }.sorted { ($0.percent ?? 101) < ($1.percent ?? 101) }
    }
}

extension Names {
    /// One short word for a device (a computer that reports a battery is a laptop).
    static func deviceKind(_ d: DeviceInfo) -> String {
        if d.isWatch { return String(localized: "手錶") }
        if !d.isComputer { return d.isPad ? "iPad" : "iPhone" }
        return d.os == "macos" ? "Mac" : String(localized: "筆電")
    }

    /// One short word for a Bluetooth device; its own name when the kind isn't known.
    static func bluetoothShort(_ b: BluetoothDevice) -> String {
        bluetoothSymbol(b.kind) == bluetoothSymbol(nil) ? b.name : bluetoothKind(b.kind)
    }
}

extension AISlice {
    /// For the corners of the face: "Claude", and for Antigravity's two groups "AG Claude", "AG Gemini".
    var short: String {
        guard let groupShort else { return entry.agent.name }
        let mark = entry.agent.agent == "antigravity" ? "AG" : entry.agent.name
        return "\(mark) \(groupShort.split(separator: "/").first.map(String.init) ?? groupShort)"
    }
}

/// Where a tap on a complication or widget leads.
enum WatchPage: String, Hashable, Sendable {
    case overview, battery, ai

    var url: URL { URL(string: "dwbar://\(rawValue)")! }

    init?(url: URL) {
        guard url.scheme == "dwbar", let host = url.host() else { return nil }
        self.init(rawValue: host)
    }
}
