import AVFAudio
import CoreBluetooth
import CryptoKit
import Foundation
import GameController

// The Bluetooth devices connected to this iPhone or iPad (2.0.7).
//
// iOS has no public list of every connected device, so this puts together what it does tell:
// * Core Bluetooth: connected Bluetooth LE devices with the standard Battery Service (180F):
//   many mice, keyboards, trackpads, styluses, bands and sensors. Needs the Bluetooth permission.
// * Game Controller: connected controllers and their battery. No permission.
// * The audio route: the name of the Bluetooth headphones or speaker in use. iOS gives no
//   battery for it, so the percent stays empty ("讀不到電量"), never a guess.
// * AirPods broadcast their level in the open (what the Windows app reads for its pop-up).
//   When this device is playing through AirPods and hears exactly one pair right next to it,
//   that level is used. iOS may not pass these messages to apps; then nothing is heard and
//   the AirPods stay at "讀不到電量".

enum PhoneBluetooth {
    static let batteryService = CBUUID(string: "180F")
    static let batteryLevel = CBUUID(string: "2A19")

    /// "MX Master 3S " and "mx master 3s" are the same device.
    static func normal(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// The same words as the desktop app (devices.rs `kind_from_words`).
    static func kind(for name: String, fallback: String = "other") -> String {
        let s = name.lowercased()
        func any(_ words: [String]) -> Bool { words.contains { s.contains($0) } }
        if any(["trackpad", "touchpad"]) { return "trackpad" }
        if any(["controller", "gamepad", "joystick", "joy-con", "joycon", "dualsense", "dualshock", "xbox"]) { return "gamepad" }
        if any(["keyboard", "mx keys", "keychron"]) { return "keyboard" }
        if any(["mouse", "mx master", "mx anywhere", "mx ergo"]) { return "mouse" }
        if any(["airpods", "headphone", "headset", "earphone", "earbud", "buds", "beats", "wh-1000", "wf-1000", "bose", "jabra", "sennheiser"]) {
            return "headphones"
        }
        if any(["iphone", "smartphone"]) { return "phone" }
        return fallback
    }

    static func hash(_ s: String) -> String {
        SHA256.hash(data: Data(s.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Headphones in use

    /// Bluetooth outputs of the current audio route. Reading the route doesn't start or
    /// change any audio.
    static func headphones() -> [BluetoothDevice] {
        let ports: Set<AVAudioSession.Port> = [.bluetoothA2DP, .bluetoothHFP, .bluetoothLE]
        var out: [BluetoothDevice] = []
        for p in AVAudioSession.sharedInstance().currentRoute.outputs where ports.contains(p.portType) {
            let name = p.portName.isEmpty ? String(localized: "藍牙耳機") : p.portName
            guard !out.contains(where: { normal($0.name) == normal(name) }) else { continue }
            // When the port's id starts with the Bluetooth address, use the same id as the
            // computers do, so the same headphones on two devices count as one.
            let id = address(in: p.uid) ?? "audio-\(hash(normal(name)))"
            out.append(BluetoothDevice(id: "bt:\(id)", name: name, kind: kind(for: name, fallback: "headphones"), percent: nil, charging: false))
        }
        return out
    }

    /// "AC:80:0A:01:02:03-tacl" → "ac800a010203".
    static func address(in uid: String) -> String? {
        let head = uid.prefix(17)
        guard head.count == 17 else { return nil }
        let parts = head.split(whereSeparator: { $0 == ":" || $0 == "-" })
        guard parts.count == 6, parts.allSatisfy({ $0.count == 2 && $0.allSatisfy(\.isHexDigit) }) else { return nil }
        let hex = parts.joined().lowercased()
        return hex.contains(where: { $0 != "0" }) ? hex : nil
    }

    // MARK: Game controllers

    static func controllers() -> [BluetoothDevice] {
        var out: [BluetoothDevice] = []
        for c in GCController.controllers() where !c.isAttachedToDevice {
            guard let b = c.battery else { continue }
            let name = c.vendorName ?? c.productCategory
            let known = b.batteryState != .unknown || b.batteryLevel > 0
            // Two of the same model: number them, so both show.
            let n = out.filter { $0.name.hasPrefix(name) }.count
            let shown = n == 0 ? name : "\(name) \(n + 1)"
            out.append(BluetoothDevice(id: "bt:pad-\(hash(normal(shown)))", name: shown, kind: "gamepad",
                                       percent: known ? max(0, min(100, Int((b.batteryLevel * 100).rounded()))) : nil,
                                       charging: b.batteryState == .charging || b.batteryState == .full))
        }
        return out
    }

    // MARK: Together

    /// One list, a device named once. A source that knows the battery wins over one that doesn't.
    static func merge(_ lists: [[BluetoothDevice]]) -> [BluetoothDevice] {
        var out: [BluetoothDevice] = []
        for d in lists.joined() {
            if let i = out.firstIndex(where: { $0.id == d.id || normal($0.name) == normal(d.name) }) {
                if out[i].percent == nil, d.percent != nil { out[i] = d }
            } else {
                out.append(d)
            }
        }
        return Array(out.prefix(32))
    }
}

// MARK: - AirPods' broadcast

/// Apple's "proximity pairing" message, as crates/dwbar-core/src/pods.rs decodes it.
struct PodsMessage: Equatable {
    var product: UInt16
    var left: Int?
    var right: Int?
    var leftCharging: Bool
    var rightCharging: Bool
    var rssi: Int

    /// AirPods 1-5, Pro 1-3 and Max.
    private static let pro: Set<UInt16> = [0x200E, 0x2014, 0x2024, 0x2027]
    private static let max: Set<UInt16> = [0x200A, 0x201F, 0x202D]
    private static let plain: Set<UInt16> = [0x2002, 0x200F, 0x2013, 0x2019, 0x201B, 0x2030, 0x2036]

    /// `data`: the manufacturer data with Apple's company id (4C 00) in front.
    init?(_ data: Data, rssi: Int) {
        let b = [UInt8](data)
        guard b.count >= 10, b[0] == 0x4C, b[1] == 0x00, b[2] == 0x07, Int(b[3]) + 2 >= 8 else { return nil }
        let p = UInt16(b[5]) | UInt16(b[6]) << 8
        guard Self.pro.contains(p) || Self.max.contains(p) || Self.plain.contains(p) else { return nil }
        // Which earbud is sending: the halves swap sides with it.
        let flipped = b[7] & 0x20 == 0
        let hi = b[8] >> 4, lo = b[8] & 0x0F
        let charge = b[9] >> 4
        func level(_ n: UInt8) -> Int? { n <= 10 ? Int(n) * 10 : nil }
        product = p
        left = level(flipped ? hi : lo)
        right = level(flipped ? lo : hi)
        leftCharging = charge & (flipped ? 0b10 : 0b01) != 0
        rightCharging = charge & (flipped ? 0b01 : 0b10) != 0
        self.rssi = rssi
        guard left != nil || right != nil else { return nil }
    }

    /// The lower earbud, as the Mac app shows it.
    var percent: Int? { [left, right].compactMap { $0 }.min() }

    private var family: Int { Self.pro.contains(product) ? 1 : Self.max.contains(product) ? 2 : 0 }

    private static func family(_ name: String) -> Int? {
        let n = name.lowercased()
        guard n.contains("airpods") else { return nil }
        return n.contains("max") ? 2 : n.contains("pro") ? 1 : 0
    }

    /// The level of the AirPods called `name`, from everything heard. Anyone's AirPods nearby
    /// can be heard, so the answer is nil unless one pair of that kind, and only one, is
    /// right here (a strong signal).
    static func reading(for name: String, heard: [PodsMessage]) -> PodsMessage? {
        guard let want = family(name) else { return nil }
        let near = heard.filter { $0.rssi >= -60 && $0.rssi < 0 && $0.family == want }
        guard let best = near.max(by: { $0.rssi < $1.rssi }) else { return nil }
        let samePair = near.allSatisfy { m in
            guard m.product == best.product, let a = m.percent, let b = best.percent else { return false }
            return abs(a - b) <= 10
        }
        return samePair ? best : nil
    }
}

// MARK: - Core Bluetooth

/// Reads the battery of the connected Bluetooth LE devices once and lets go of them again
/// (iOS keeps its own connection). Everything runs on the main queue.
final class BluetoothBatteryReader: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate, @unchecked Sendable {
    static let shared = BluetoothBatteryReader()

    struct Result: Sendable {
        /// nil: Bluetooth is off or not allowed, so nothing is known.
        var devices: [BluetoothDevice]?
        var pods: [PodsMessage] = []

        static let unavailable = Result(devices: nil)
    }

    private struct Entry {
        var peripheral: CBPeripheral
        var levels: [Int] = []
        /// Reads still to come; nil until its services are known.
        var pending: Int?
        var done = false
    }

    private var central: CBCentralManager?
    private var entries: [UUID: Entry] = [:]
    private var order: [UUID] = []
    private var heard: [PodsMessage] = []
    private var waiting: [CheckedContinuation<Result, Never>] = []
    private var running = false
    private var begun = false
    private var listening = false
    private var wantsPods = false
    private var round = 0

    static var allowed: Bool { CBCentralManager.authorization == .allowedAlways }
    static var undecided: Bool { CBCentralManager.authorization == .notDetermined }

    /// Asks for the Bluetooth permission the first time (the system's own question).
    /// `pods`: also listen a few seconds for AirPods (foreground only).
    func read(pods: Bool) async -> Result {
        await withCheckedContinuation { c in
            DispatchQueue.main.async {
                self.waiting.append(c)
                self.wantsPods = self.wantsPods || pods
                if !self.running { self.start() }
            }
        }
    }

    private func start() {
        running = true
        begun = false
        round += 1
        entries = [:]
        order = []
        heard = []
        if central == nil {
            central = CBCentralManager(delegate: self, queue: .main, options: [CBCentralManagerOptionShowPowerAlertKey: false])
        }
        if let central, central.state != .unknown, central.state != .resetting { stateKnown(central) }
        // The permission question may stay open for a while; a normal read takes a second or two.
        limit(Self.undecided ? 60 : 8)
    }

    private func limit(_ seconds: Double) {
        let now = round
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
            if self.running, self.round == now { self.finish() }
        }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard running, central.state != .unknown, central.state != .resetting else { return }
        stateKnown(central)
    }

    private func stateKnown(_ central: CBCentralManager) {
        guard central.state == .poweredOn else { return finish() }
        guard !begun else { return }
        begun = true
        for p in central.retrieveConnectedPeripherals(withServices: [PhoneBluetooth.batteryService]) {
            entries[p.identifier] = Entry(peripheral: p)
            order.append(p.identifier)
            p.delegate = self
            central.connect(p)
        }
        if wantsPods {
            listening = true
            central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
            let now = round
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                guard self.round == now, self.listening else { return }
                self.listening = false
                central.stopScan()
                self.finishIfDone()
            }
        }
        limit(8)
        finishIfDone()
    }

    private func finishIfDone() {
        if running, begun, !listening, entries.values.allSatisfy(\.done) { finish() }
    }

    private func finish() {
        guard running else { return }
        running = false
        var result = Result.unavailable
        if let central, central.state == .poweredOn {
            if listening { central.stopScan() }
            result.pods = heard
            result.devices = order.compactMap { entries[$0] }.map { e in
                let name = e.peripheral.name ?? String(localized: "藍牙裝置")
                // Some devices answer 0 without knowing: a connected one isn't empty.
                let percent = e.levels.filter { (1...100).contains($0) }.min()
                return BluetoothDevice(id: "bt:\(e.peripheral.identifier.uuidString.lowercased())", name: name,
                                       kind: PhoneBluetooth.kind(for: name), percent: percent, charging: false)
            }
            // Let go: iOS keeps the device connected for itself, and nothing here holds a
            // device that wants to move to another computer.
            for e in entries.values { central.cancelPeripheralConnection(e.peripheral) }
        }
        listening = false
        wantsPods = false
        entries = [:]
        let all = waiting
        waiting = []
        for c in all { c.resume(returning: result) }
    }

    private func settle(_ p: CBPeripheral) {
        entries[p.identifier]?.done = true
        finishIfDone()
    }

    // MARK: Delegate

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi: NSNumber) {
        guard listening, heard.count < 500,
              let data = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data,
              let m = PodsMessage(data, rssi: rssi.intValue) else { return }
        heard.append(m)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard running, entries[peripheral.identifier] != nil else { return }
        peripheral.discoverServices([PhoneBluetooth.batteryService])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        settle(peripheral)
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard running, entries[peripheral.identifier] != nil else { return }
        // It left while being read: it isn't connected any more.
        entries[peripheral.identifier] = nil
        order.removeAll { $0 == peripheral.identifier }
        finishIfDone()
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard running, entries[peripheral.identifier] != nil else { return }
        let services = (peripheral.services ?? []).filter { $0.uuid == PhoneBluetooth.batteryService }
        guard error == nil, !services.isEmpty else { return settle(peripheral) }
        // Each service answers once with its characteristics.
        entries[peripheral.identifier]?.pending = services.count
        for s in services { peripheral.discoverCharacteristics([PhoneBluetooth.batteryLevel], for: s) }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard running, entries[peripheral.identifier] != nil else { return }
        let levels = (service.characteristics ?? []).filter { $0.uuid == PhoneBluetooth.batteryLevel }
        entries[peripheral.identifier]?.pending? += levels.count
        for c in levels { peripheral.readValue(for: c) }
        answered(peripheral)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard running, characteristic.uuid == PhoneBluetooth.batteryLevel, entries[peripheral.identifier] != nil else { return }
        if error == nil, let v = characteristic.value?.first { entries[peripheral.identifier]?.levels.append(Int(v)) }
        answered(peripheral)
    }

    private func answered(_ p: CBPeripheral) {
        entries[p.identifier]?.pending? -= 1
        if (entries[p.identifier]?.pending ?? 0) <= 0 { settle(p) }
    }
}
