import SwiftUI
import UIKit

/// 裝置: every computer and phone on the account, each with its Bluetooth devices, then
/// this iPhone.
struct DevicesView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        TimelineView(.everyMinute) { ctx in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("登入同一個帳號的電腦和手機")
                        .font(.subheadline)
                        .foregroundStyle(Palette.secondaryText)
                    let others = (model.state?.sortedDevices ?? []).filter { $0.id != model.deviceId }
                    if others.isEmpty {
                        EmptyUsageCard()
                    }
                    ForEach(others) { d in
                        DeviceCardView(device: d, now: ctx.date)
                    }
                    ThisDeviceCard()
                    VStack(spacing: 4) {
                        Text("耳機的電量 iOS 通常不提供給 App，所以只顯示名稱。")
                        Text("沒打開 App 時，背景大約每半小時更新一次電量，實際時間由 iOS 決定。")
                    }
                        .font(.footnote)
                        .foregroundStyle(Palette.muted)
                        .frame(maxWidth: .infinity)
                        .multilineTextAlignment(.center)
                        .padding(.top, 4)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
                .readableColumn()
            }
        }
        .background(Palette.page.ignoresSafeArea())
        .navigationTitle(Text("裝置"))
        .navigationBarTitleDisplayMode(.large)
        .refreshable {
            await Task {
                async let bluetooth: Void = model.readBluetooth()
                await model.refresh()
                await bluetooth
            }.value
        }
    }
}

/// A computer (or another phone) and the Bluetooth devices it reads.
struct DeviceCardView: View {
    var device: DeviceInfo
    var now: Date

    var body: some View {
        let online = device.isOnline(at: now)
        // Offline: the battery and Bluetooth numbers are old, so they are not shown.
        let bluetooth = online ? (device.snapshot?.bluetooth ?? []) : []
        // An iPhone or iPad between two background uploads: its last battery, with its age.
        let fresh = device.hasFreshBattery(at: now) && (online || device.snapshot?.battery != nil)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                DeviceIcon(symbol: Names.deviceSymbol(device))
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: device.name)
                        .font(.headline)
                        .foregroundStyle(Palette.text)
                        .lineLimit(2)
                    HStack(spacing: 6) {
                        StatusDot(online: online, size: 8)
                        Text(verbatim: status(online: online, fresh: fresh))
                            .font(.subheadline)
                            .foregroundStyle(Palette.secondaryText)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                if fresh {
                    batteryLabel
                } else {
                    OfflineBadge()
                }
            }
            .padding(.bottom, bluetooth.isEmpty ? 0 : 12)
            .accessibilityElement(children: .combine)
            ForEach(bluetooth) { b in
                Divider().overlay(Palette.border)
                BluetoothRow(device: b)
                    .padding(.vertical, 12)
            }
        }
        .card(padding: 18)
    }

    private func status(online: Bool, fresh: Bool) -> String {
        let os = Names.os(of: device)
        if online { return "\(os) · \(String(localized: "在線上"))" }
        if fresh, let d = device.updatedDate {
            return "\(os) · " + String(format: String(localized: "%@更新"), Names.ago(d, now: now))
        }
        if let d = device.updatedDate {
            return "\(os) · " + String(format: String(localized: "最後連線 %@"), Names.ago(d, now: now))
        }
        return "\(os) · \(String(localized: "斷線"))"
    }

    @ViewBuilder
    private var batteryLabel: some View {
        if let b = device.snapshot?.battery {
            HStack(spacing: 4) {
                if b.charging {
                    Image(systemName: "bolt.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Palette.ok)
                        .accessibilityLabel(Text("充電中"))
                }
                Text(verbatim: "\(b.percent)%")
                    .font(.system(.title3, design: .rounded).weight(.heavy))
                    .monospacedDigit()
                    .foregroundStyle(b.isSaving ? Palette.saverText : b.percent < 20 ? Palette.crit : Palette.text)
                    .lowPowerLabel(b.isSaving, "\(b.percent)%")
            }
        } else if device.isComputer, device.snapshot != nil {
            Text("接電源")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Palette.ok)
        }
    }
}

/// 斷線: shown in place of the battery when a device has stopped uploading.
struct OfflineBadge: View {
    var body: some View {
        Text("斷線")
            .font(.subheadline.weight(.bold))
            .foregroundStyle(Palette.secondaryText)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Capsule().fill(Palette.page))
            .overlay(Capsule().stroke(Palette.border, lineWidth: 1))
    }
}

/// One Bluetooth device: name, kind, a small bar and the percent.
struct BluetoothRow: View {
    var device: BluetoothDevice
    /// The other device whose reading this is, when this phone can't read it itself.
    var readBy: String? = nil

    var body: some View {
        let level = Level(remaining: device.percent.map(Double.init))
        HStack(spacing: 12) {
            Image(systemName: MixResolver.bluetoothSymbol(device.kind))
                .font(.body.weight(.semibold))
                .foregroundStyle(Palette.heading)
                .frame(width: 26)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: device.name)
                    .font(.body)
                    .foregroundStyle(Palette.text)
                    .lineLimit(1)
                Text(verbatim: caption)
                    .font(.caption)
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if let percent = device.percent {
                if device.charging == true {
                    Image(systemName: "bolt.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Palette.ok)
                        .accessibilityLabel(Text("充電中"))
                }
                QuotaBar(value: Double(percent), color: Palette.color(level), height: 8)
                    .frame(width: 64)
                Text(verbatim: "\(percent)%")
                    .font(.subheadline.weight(.heavy))
                    .monospacedDigit()
                    .foregroundStyle(Palette.color(level))
                    .frame(minWidth: 44, alignment: .trailing)
            } else {
                Text("讀不到電量")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Palette.muted)
                    .fixedSize()
            }
        }
        .padding(.leading, 6)
        .accessibilityElement(children: .combine)
    }

    private var caption: String {
        let kind = Names.bluetoothKind(device.kind)
        guard let readBy else { return kind }
        return "\(kind) · " + String(format: String(localized: "%@ 讀到的電量"), readBy)
    }
}

/// This iPhone (or iPad): its own battery and the Bluetooth devices connected to it.
struct ThisDeviceCard: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                DeviceIcon(symbol: UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone")
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: model.thisDeviceName)
                        .font(.headline)
                        .foregroundStyle(Palette.text)
                    HStack(spacing: 6) {
                        StatusDot(online: true, size: 8)
                        Text(verbatim: "\(UIDevice.current.systemName) · \(String(localized: "本機"))")
                            .font(.subheadline)
                            .foregroundStyle(Palette.secondaryText)
                    }
                }
                Spacer(minLength: 8)
                if let b = model.localBattery {
                    HStack(spacing: 4) {
                        if b.charging {
                            Image(systemName: "bolt.fill")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(Palette.ok)
                        }
                        Text(verbatim: "\(b.percent)%")
                            .font(.system(.title3, design: .rounded).weight(.heavy))
                            .monospacedDigit()
                            .foregroundStyle(b.isSaving ? Palette.saverText : Palette.text)
                            .lowPowerLabel(b.isSaving, "\(b.percent)%")
                    }
                }
            }
            .accessibilityElement(children: .combine)
            if model.phase == .signedIn {
                bluetooth
                    .padding(.top, 12)
            }
        }
        .card(padding: 18)
    }

    @ViewBuilder
    private var bluetooth: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(model.localBluetooth) { b in
                Divider().overlay(Palette.border)
                row(b)
                    .padding(.vertical, 12)
            }
            Divider().overlay(Palette.border)
            Group {
                switch model.bluetoothAccess {
                case .undecided:
                    hint("允許藍牙後，會顯示這台裝置連接的滑鼠、鍵盤、手環等的電量。", button: "允許藍牙") {
                        Task { await model.askForBluetooth() }
                    }
                case .denied:
                    hint("藍牙權限已關閉，所以看不到滑鼠、鍵盤、手環等的電量。", button: "打開設定") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                case .allowed:
                    if model.readingBluetooth, model.localBluetooth.isEmpty {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("正在讀取藍牙裝置…")
                                .font(.subheadline)
                                .foregroundStyle(Palette.muted)
                        }
                    } else if model.localBluetooth.isEmpty {
                        Text("沒有讀得到的藍牙裝置")
                            .font(.subheadline)
                            .foregroundStyle(Palette.muted)
                    }
                }
            }
            .padding(.top, showsNote ? 12 : 0)
        }
    }

    private var showsNote: Bool { model.bluetoothAccess != .allowed || model.localBluetooth.isEmpty }

    /// iOS doesn't tell the battery, but a computer on the account reads the same device now.
    private func row(_ b: BluetoothDevice) -> some View {
        if b.percent == nil, let other = model.state?.otherReading(of: b, except: model.deviceId) {
            var shown = other.device
            shown.name = b.name
            return BluetoothRow(device: shown, readBy: other.sourceName)
        }
        return BluetoothRow(device: b)
    }

    private func hint(_ text: LocalizedStringKey, button: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Text(text)
                .font(.footnote)
                .foregroundStyle(Palette.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button(action: action) {
                Text(button)
                    .font(.subheadline.weight(.bold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(Palette.amber))
                    .foregroundStyle(Palette.onAmber)
            }
            .buttonStyle(.plain)
        }
    }
}

struct DeviceIcon: View {
    var symbol: String

    var body: some View {
        Image(systemName: symbol)
            .font(.title2.weight(.semibold))
            .foregroundStyle(Palette.heading)
            .frame(width: 52, height: 52)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.page))
            .accessibilityHidden(true)
    }
}
