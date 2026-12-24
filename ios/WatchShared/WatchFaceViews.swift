import SwiftUI
import WidgetKit

// The complications' and Smart Stack widgets' contents. Plain views, so the app's debug gallery
// can draw them too. Sizes were chosen for 46 mm; everything scales down for the smaller watches.

/// A round spot: one battery or one AI as a ring, its symbol above the number.
struct FaceCircle<Icon: View>: View {
    var percent: Double?
    var color: Color
    var charging = false
    @ViewBuilder var icon: () -> Icon

    var body: some View {
        PercentRing(value: percent, color: color, thickness: 0.11) {
            GeometryReader { geo in
                let s = min(geo.size.width, geo.size.height)
                VStack(spacing: s * 0.01) {
                    HStack(spacing: 1) {
                        icon().frame(width: s * 0.27, height: s * 0.27)
                        if charging { ChargingBolt(size: s * 0.15) }
                    }
                    Text(verbatim: percent.map { "\(Int($0.rounded()))" } ?? "–")
                        .font(.system(size: s * 0.32, weight: .heavy, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(Palette.text)
                        .minimumScaleFactor(0.7)
                        .lineLimit(1)
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
        }
    }
}

struct DeviceSymbol: View {
    var name: String

    var body: some View {
        Image(systemName: name)
            .resizable()
            .scaledToFit()
            .fontWeight(.semibold)
            .foregroundStyle(Palette.secondaryText)
            .accessibilityHidden(true)
    }
}

struct BatteryCircleFace: View {
    var battery: WatchBattery

    var body: some View {
        FaceCircle(percent: battery.percent.map(Double.init), color: battery.color, charging: battery.charging) {
            DeviceSymbol(name: battery.symbol)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(battery.name) \(battery.percent.map { "\($0)%" } ?? String(localized: "斷線"))"))
    }
}

struct AICircleFace: View {
    var slice: AISlice
    var now: Date

    var body: some View {
        let g = Gauge(slice.agent, now: now)
        FaceCircle(percent: g.effective, color: Palette.color(g.level)) {
            AgentLogo(agent: slice.agent.agent)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(slice.fullName) \(g.effective.map { "\(Int($0.rounded()))%" } ?? "–")"))
    }
}

/// Up to four batteries side by side: ring with the symbol, the number under it.
struct BatteryRowFace: View {
    var batteries: [WatchBattery]

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            ForEach(batteries.prefix(4)) { b in
                VStack(spacing: 2) {
                    PercentRing(value: b.percent.map(Double.init), color: b.color, thickness: 0.12) {
                        GeometryReader { geo in
                            DeviceSymbol(name: b.symbol)
                                .frame(width: geo.size.width * 0.42, height: geo.size.height * 0.42)
                                .position(x: geo.size.width / 2, y: geo.size.height / 2)
                        }
                    }
                    HStack(spacing: 1) {
                        if b.charging { ChargingBolt(size: 9) }
                        Text(verbatim: b.percent.map { "\($0)%" } ?? "–")
                            .font(.system(size: 13, weight: .heavy, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(Palette.text)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                    }
                }
                .frame(maxWidth: 46)
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: "\(b.name) \(b.percent.map { "\($0)%" } ?? "–")"))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// One battery on the wide widget: name, big number, thick bar.
struct BatteryWideFace: View {
    var battery: WatchBattery

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                DeviceSymbol(name: battery.symbol).frame(width: 18, height: 18)
                Text(verbatim: battery.name)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Palette.text)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if battery.charging { ChargingBolt(size: 12) }
                BigPercent(value: battery.percent.map(Double.init), size: 24, color: battery.color)
            }
            QuotaBar(value: battery.percent.map(Double.init), color: battery.color, height: 10)
            Group {
                if battery.percent == nil {
                    Text("斷線")
                } else if battery.saving {
                    Text("省電模式")
                }
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Palette.muted)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// One AI on the wide widget: name and number, the 5-hour bar, the weekly bar, when it resets.
struct AIWideFace: View {
    var slice: AISlice
    var now: Date

    var body: some View {
        let g = Gauge(slice.agent, now: now)
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                AgentLogo(agent: slice.agent.agent).frame(width: 20, height: 20)
                Text(verbatim: slice.groupShort ?? slice.name)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Palette.text)
                    .lineLimit(1)
                Spacer(minLength: 4)
                BigPercent(value: g.effective, size: 24, color: Palette.color(g.level))
            }
            QuotaBar(value: g.mode == .laps ? g.long : g.short, color: Palette.color(g.level), height: 9)
            if g.mode == .split { WeeklyBar(value: g.long, height: 4) }
            HStack(spacing: 4) {
                if g.mode == .split, let week = g.long {
                    Text(verbatim: "\(String(localized: "每週")) \(Int(week.rounded()))%")
                }
                Spacer(minLength: 2)
                if let r = resetLine(g) { r.monospacedDigit().multilineTextAlignment(.trailing) }
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Palette.muted)
            .lineLimit(1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }
}

extension AIWideFace {
    /// "↻ 3:23:53" (a live timer under a day), "↻ 6天18時" or "已重置".
    private func resetLine(_ g: Gauge) -> Text? {
        if g.didReset { return Text("已重置") }
        guard let r = g.reset, r > now else { return nil }
        let mark = Text(Image(systemName: "arrow.clockwise")) + Text(verbatim: " ")
        if r.timeIntervalSince(now) < 24 * 3600 { return mark + Text(timerInterval: now...r, countsDown: true, showsHours: true) }
        return Countdown.text(until: r, now: now).map { mark + Text(verbatim: $0) }
    }
}

/// 電量＋AI: three batteries on top, the two AIs that run out first below.
struct BothFace: View {
    var batteries: [WatchBattery]
    var ais: [AISlice]
    var now: Date

    var body: some View {
        VStack(spacing: 5) {
            HStack(spacing: 4) {
                ForEach(batteries.prefix(3)) { b in
                    HStack(spacing: 2) {
                        Image(systemName: b.symbol)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Palette.secondaryText)
                        Text(verbatim: b.percent.map { "\($0)%" } ?? "–")
                            .font(.system(size: 14, weight: .heavy, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(b.color)
                        if b.charging { ChargingBolt(size: 9) }
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(verbatim: "\(b.name) \(b.percent.map { "\($0)%" } ?? "–")"))
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            ForEach(ais.prefix(2)) { s in
                let g = Gauge(s.agent, now: now)
                HStack(spacing: 6) {
                    AgentLogo(agent: s.agent.agent).frame(width: 18, height: 18)
                    VStack(spacing: 2) {
                        QuotaBar(value: g.mode == .laps ? g.long : g.short, color: Palette.color(g.level), height: 8)
                        if g.mode == .split { WeeklyBar(value: g.long, height: 3) }
                    }
                    BigPercent(value: g.effective, size: 14)
                        .frame(width: 36, alignment: .trailing)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: "\(s.fullName) \(g.effective.map { "\(Int($0.rounded()))%" } ?? "–")"))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// No account on the watch yet, or nothing read.
struct FaceMessage: View {
    var wide: Bool
    var text: LocalizedStringKey

    var body: some View {
        if wide {
            HStack(spacing: 8) {
                LogoPlate(size: 34)
                Text(text)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Palette.text)
                    .lineLimit(3)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            }
        } else {
            VStack(spacing: 1) {
                LogoPlate(size: 24)
                Text(text)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Palette.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
    }
}
