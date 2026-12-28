import Foundation
#if os(watchOS)
import WatchKit
#else
import UIKit
#endif

// Uploading this iPhone or iPad (2.0.7): its own battery and the Bluetooth devices the app read.
// The app does it while it is open and in its background refresh, the widget each time iOS
// reloads it, and the 同步電量 shortcut when the user's automation runs. They share the App
// Group, so one PUT never wipes what another process read.

/// The Bluetooth devices the app last read on this device.
struct PhoneBluetoothList: Codable, Equatable, Sendable {
    var at: Int
    var devices: [BluetoothDevice]
}

enum DeviceUploader {
    /// The server takes one upload per device every 20 seconds.
    static let serverGap: TimeInterval = 25
    /// Older than this, a Bluetooth reading is not sent any more: the device may be gone.
    static let bluetoothFresh: TimeInterval = 50 * 60

    private static let uploadKey = "deviceUploaded"
    private static let bluetoothKey = "phoneBluetooth"
    private static let savingKey = "deviceUploadedSaving"

    // MARK: This device's battery

    @MainActor
    static func battery() -> Battery? {
        if UserDefaults.standard.bool(forKey: "dwstore") { return Battery(percent: 82, charging: false) }
        #if os(watchOS)
        let d = WKInterfaceDevice.current()
        #else
        let d = UIDevice.current
        #endif
        if !d.isBatteryMonitoringEnabled { d.isBatteryMonitoringEnabled = true }
        let level = d.batteryLevel
        guard level >= 0 else { return nil }
        return Battery(percent: Int((level * 100).rounded()), charging: d.batteryState == .charging || d.batteryState == .full,
                       low_power: ProcessInfo.processInfo.isLowPowerModeEnabled)
    }

    /// In a process that just started (the widget, a background refresh) iOS may not have the
    /// level yet right after monitoring is turned on.
    static func settledBattery() async -> Battery? {
        if let b = await battery() { return b }
        try? await Task.sleep(nanoseconds: 300_000_000)
        return await battery()
    }

    @MainActor
    static func name() -> String {
        #if os(watchOS)
        return WKInterfaceDevice.current().name
        #else
        return UIDevice.current.name
        #endif
    }

    // MARK: Bluetooth devices, as the app last read them

    static func saveBluetooth(_ devices: [BluetoothDevice]) {
        let list = PhoneBluetoothList(at: Int(Date().timeIntervalSince1970), devices: devices)
        if let data = try? JSONEncoder().encode(list) { CloudStore.shared.defaults.set(data, forKey: bluetoothKey) }
    }

    static func savedBluetooth(at now: Date = .now) -> [BluetoothDevice] {
        guard let data = CloudStore.shared.defaults.data(forKey: bluetoothKey),
              let list = try? JSONDecoder().decode(PhoneBluetoothList.self, from: data),
              now.timeIntervalSince1970 - Double(list.at) <= bluetoothFresh else { return [] }
        return list.devices
    }

    // MARK: Upload

    /// Seconds until the next upload may go out (0 = now).
    static func wait(gap: TimeInterval = serverGap, now: Date = .now) -> TimeInterval {
        guard let last = CloudStore.shared.defaults.object(forKey: uploadKey) as? Date else { return 0 }
        let since = now.timeIntervalSince(last)
        return since < 0 ? 0 : max(0, gap - since)
    }

    /// Low Power Mode was turned on or off since the last upload: worth sending before the usual gap.
    static var savingChanged: Bool {
        CloudStore.shared.defaults.bool(forKey: savingKey) != ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    /// Signed in again: nothing was uploaded for this account yet.
    static func reset() {
        CloudStore.shared.defaults.removeObject(forKey: uploadKey)
        CloudStore.shared.defaults.removeObject(forKey: bluetoothKey)
    }

    /// `PUT /api/devices/<id>` with the battery and the saved Bluetooth list. Returns false
    /// when it is too soon after the last one (from the app or the widget).
    @discardableResult
    static func upload(gap: TimeInterval = serverGap, timeout: TimeInterval = 20) async throws -> Bool {
        guard Auth.shared.hasSession, wait(gap: gap) <= 0 else { return false }
        let store = CloudStore.shared
        let level = await settledBattery()
        #if os(watchOS)
        // The battery is all a watch has to say: without it, keep the last reading.
        guard level != nil else { return false }
        #endif
        let before = store.defaults.object(forKey: uploadKey)
        store.defaults.set(Date(), forKey: uploadKey)
        Auth.shared.syncDeviceId()
        let snap = DeviceSnapshot(v: 2, at: Int(Date().timeIntervalSince1970), battery: level,
                                  agents: [], bluetooth: savedBluetooth())
        let body = DeviceUpload(name: await name(), app_version: AppConfig.version, snapshot: snap)
        do {
            try await API.upload(device: store.deviceId, body, timeout: timeout)
            store.defaults.set(snap.battery?.isSaving ?? false, forKey: savingKey)
            return true
        } catch APIError.rateLimited {
            return false // another process was just ahead
        } catch {
            // It didn't arrive: the next chance may try again right away.
            store.defaults.set(before, forKey: uploadKey)
            throw error
        }
    }
}
