import AppIntents
import BackgroundTasks
import Foundation

// Keeping this device's battery current on the other devices while the app is closed (2.0.7).
// The aim is about every 30 minutes. iOS decides when: a background refresh when it sees fit,
// the widget's reloads (about every 15 to 60 minutes while one is on the screen), and the
// user's own Shortcuts automation.

enum BackgroundSync {
    /// Also in project.yml (BGTaskSchedulerPermittedIdentifiers).
    static let refreshId = "app.dwbar.ios.refresh"

    /// Ask iOS for the next background refresh. It is always later than asked, never earlier,
    /// so ask for 15 minutes to come close to 30.
    static func schedule() {
        guard Auth.shared.hasSession else {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: refreshId)
            return
        }
        let r = BGAppRefreshTaskRequest(identifier: refreshId)
        r.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        do {
            try BGTaskScheduler.shared.submit(r)
        } catch {
            AppLog.write("[bg] schedule failed: \((error as NSError).code)")
        }
    }

    /// Read what can be read in the background and upload it.
    static func run(_ reason: String) async {
        guard Auth.shared.hasSession else { return }
        await PhoneReading.refresh(foreground: false)
        if await PhoneAI.refresh(gap: 14 * 60, timeout: 8) { CloudStore.reloadWidgets() }
        do {
            let sent = try await DeviceUploader.upload(timeout: 12)
            AppLog.write("[bg] \(reason): \(sent ? "uploaded" : "too soon")")
        } catch {
            AppLog.write("[bg] \(reason) failed: \(error)")
        }
        await PhoneLink.shared.refreshInBackground()
    }
}

/// The Bluetooth devices of this iPhone or iPad, read from every source and saved for the
/// uploads (the app's and the widget's).
enum PhoneReading {
    @MainActor
    @discardableResult
    static func refresh(foreground: Bool) async -> [BluetoothDevice] {
        var headphones = PhoneBluetooth.headphones()
        let controllers = PhoneBluetooth.controllers()
        var low: [BluetoothDevice] = []
        // Never brings up the permission question by itself: the button in 裝置 does.
        if BluetoothBatteryReader.allowed {
            let airpods = foreground && headphones.contains { $0.name.lowercased().contains("airpods") }
            let r = await BluetoothBatteryReader.shared.read(pods: airpods)
            if let found = r.devices {
                low = found
                for i in headphones.indices {
                    guard let m = PodsMessage.reading(for: headphones[i].name, heard: r.pods) else { continue }
                    headphones[i].percent = m.percent
                    headphones[i].charging = m.leftCharging || m.rightCharging
                }
            } else if !foreground {
                // Bluetooth didn't answer in the background: keep the last reading while it is fresh.
                return DeviceUploader.savedBluetooth()
            }
        }
        let all = PhoneBluetooth.merge([low, controllers, headphones])
        DeviceUploader.saveBluetooth(all)
        return all
    }
}

/// 同步電量: for the Shortcuts app, so an automation (charger connected, battery at 50 %, every
/// hour…) uploads this device's battery without opening the app.
struct SyncBatteryIntent: AppIntent {
    static let title: LocalizedStringResource = "同步電量"
    static let description = IntentDescription("把這台裝置的電量上傳到你的 DW Bar 帳號，不用打開 App。")
    static let openAppWhenRun = false

    func perform() async throws -> some IntentResult {
        await BackgroundSync.run("shortcut")
        return .result()
    }
}
