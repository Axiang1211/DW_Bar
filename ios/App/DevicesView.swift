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
                    Text("藍牙裝置由各台電腦讀取，iPhone 只能顯示自己的電量。")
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
        .refreshable { await Task { await model.refresh() }.value }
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
                        Text(verbatim: status(online: online))
                            .font(.subheadline)
                            .foregroundStyle(Palette.secondaryText)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                if online {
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

    private func status(online: Bool) -> String {
        let os = Names.os(device.os)
        if online { return "\(os) · \(String(localized: "在線上"))" }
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
                    .foregroundStyle(b.percent < 20 ? Palette.crit : Palette.text)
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

    var body: some View {
        let level = Level(remaining: device.percent.map(Double.init))
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: device.name)
                    .font(.body)
                    .foregroundStyle(Palette.text)
                    .lineLimit(1)
                Text(verbatim: Names.bluetoothKind(device.kind))
                    .font(.caption)
                    .foregroundStyle(Palette.muted)
            }
            Spacer(minLength: 8)
            if device.charging == true {
                Image(systemName: "bolt.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Palette.ok)
                    .accessibilityLabel(Text("充電中"))
            }
            QuotaBar(value: device.percent.map(Double.init), color: Palette.color(level), height: 8)
                .frame(width: 64)
            Text(verbatim: device.percent.map { "\($0)%" } ?? "–")
                .font(.subheadline.weight(.heavy))
                .monospacedDigit()
                .foregroundStyle(Palette.color(level))
                .frame(minWidth: 44, alignment: .trailing)
        }
        .padding(.leading, 6)
        .accessibilityElement(children: .combine)
    }
}

/// This iPhone (or iPad): its own battery, read locally.
struct ThisDeviceCard: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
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
                        .foregroundStyle(Palette.text)
                }
            }
        }
        .card(padding: 18)
        .accessibilityElement(children: .combine)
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
