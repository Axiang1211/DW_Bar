import SwiftUI
import UIKit
import WidgetKit

/// DW Bar's colours: 「夜紫琥珀」 (night purple and amber, from the logo), dark / light.
/// Every screen and widget takes its colours from here.
enum Palette {
    static func dynamic(_ dark: UInt32, _ light: UInt32) -> Color {
        Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light) })
    }
    static func fixed(_ hex: UInt32) -> Color { Color(UIColor(hex: hex)) }

    // Brand
    /// The logo's purple.
    static let purple = fixed(0x32226B)
    /// The accent: primary buttons, step numbers, selection.
    static let amber = fixed(0xF8A628)
    /// Text and symbols on amber.
    static let onAmber = fixed(0x32226B)
    /// The logo plate.
    static let lavender = fixed(0xE7E2FF)
    static let accent = amber

    // Surfaces
    static let page = dynamic(0x120D26, 0xF5F3FD)
    static let sidebar = dynamic(0x1A1435, 0xF5F3FD)
    static let card = dynamic(0x1F1840, 0xFFFFFF)
    static let raised = dynamic(0x241D47, 0xFFFFFF)
    static let border = dynamic(0x2F2758, 0xE4E0F5)
    static let outline = dynamic(0x4A3F86, 0xCFC8EE)
    /// Widgets: solid night in dark, white in light.
    static let widgetBg = dynamic(0x120D26, 0xFFFFFF)

    // Text
    static let text = dynamic(0xF3F1FF, 0x241A52)
    static let heading = dynamic(0xF3F1FF, 0x32226B)
    static let secondaryText = dynamic(0xCFC9EC, 0x4D4675)
    static let muted = dynamic(0xA9A2CF, 0x6A6390)

    // Chips (the AI's plan)
    static let chipBg = dynamic(0x2F2758, 0xE7E2FF)
    static let chipText = dynamic(0xCFC9EC, 0x32226B)

    // Bars and rings
    static let track = dynamic(0x3A3070, 0xE7E2FF)
    static let ringTrack = dynamic(0x3A3070, 0xB8AFE3)
    static let ringCenter = dynamic(0x18122F, 0xE7E2FF)

    // Status (same in both themes)
    static let ok = fixed(0x2FB86E)
    static let warn = fixed(0xF8A628)
    static let crit = fixed(0xEE5A47)
    static let weekly = fixed(0x8C7CF0)
    static let off = dynamic(0x6B6496, 0xB8AFE3)
    static let logoBg = ringCenter

    static func color(_ level: Level) -> Color {
        switch level {
        case .ok: return ok
        case .warn: return warn
        case .crit: return crit
        case .off, .none: return off
        }
    }
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

/// Short monograms used when an icon isn't downloaded yet (as on the desktop).
enum Monogram {
    static func of(_ agent: String) -> String {
        switch agent {
        case "claude": return "C"
        case "codex": return "X"
        case "gemini": return "G"
        case "cursor": return "Cu"
        case "windsurf": return "W"
        case "deepseek": return "D"
        case "antigravity": return "A"
        default: return String(agent.prefix(1)).uppercased()
        }
    }
}

/// The AI's icon on a round disc.
struct AgentLogo: View {
    var agent: String

    var body: some View {
        GeometryReader { geo in
            let d = min(geo.size.width, geo.size.height)
            ZStack {
                Circle().fill(Palette.logoBg)
                if let img = LogoStore.image(agent) {
                    Image(uiImage: img)
                        .resizable()
                        .interpolation(.high)
                        .fullColorInWidgets()
                        .scaledToFill()
                        .clipShape(Circle())
                } else {
                    let mono = Monogram.of(agent)
                    Text(mono)
                        .font(.system(size: d * (mono.count > 1 ? 0.38 : 0.48), weight: .bold, design: .rounded))
                        .foregroundStyle(Palette.heading)
                }
            }
            .frame(width: d, height: d)
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
    }
}

/// DW Bar's ring (Lock Screen and small spots): the 5-hour window as the outer full circle
/// (colour = level), the weekly window as the inner purple circle, the AI's icon in the middle.
/// Weekly-only AIs get two full laps in the level colour.
/// On the Lock Screen (vibrant) it is drawn in white so the system can tint it, and the fills
/// are accentable for tinted home screens.
struct DWRing: View {
    var agent: Agent
    var now: Date = .now
    var showLogo = true
    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        let g = Gauge(agent, now: now)
        let vibrant = renderingMode == .vibrant
        let track = vibrant ? Color.white.opacity(0.28) : Palette.ringTrack
        let outerFill = vibrant ? Color.white : Palette.color(g.level)
        let weeklyFill = vibrant ? Color.white.opacity(0.75) : Palette.weekly
        GeometryReader { geo in
            let s = min(geo.size.width, geo.size.height)
            ZStack {
                switch g.mode {
                case .split:
                    // Outer: the 5-hour window, a full circle from 12 o'clock.
                    Circle()
                        .stroke(track, lineWidth: s * 0.09)
                        .frame(width: s * 0.87, height: s * 0.87)
                    Circle().trim(from: 0, to: frac(g.short))
                        .rotation(.degrees(-90))
                        .stroke(outerFill, style: StrokeStyle(lineWidth: s * 0.09, lineCap: .round))
                        .frame(width: s * 0.87, height: s * 0.87)
                        .widgetAccentable()
                    // Inner: the weekly window from 12 o'clock.
                    Circle()
                        .stroke(track, lineWidth: s * 0.07)
                        .frame(width: s * 0.66, height: s * 0.66)
                    Circle().trim(from: 0, to: frac(g.long))
                        .rotation(.degrees(-90))
                        .stroke(weeklyFill, style: StrokeStyle(lineWidth: s * 0.07, lineCap: .round))
                        .frame(width: s * 0.66, height: s * 0.66)
                        .widgetAccentable()
                case .laps:
                    let main = g.main ?? 0
                    Circle()
                        .stroke(track, lineWidth: s * 0.09)
                        .frame(width: s * 0.87, height: s * 0.87)
                    Circle().trim(from: 0, to: frac(max(0, min(100, (main - 50) * 2))))
                        .rotation(.degrees(-90))
                        .stroke(outerFill, style: StrokeStyle(lineWidth: s * 0.09, lineCap: .round))
                        .frame(width: s * 0.87, height: s * 0.87)
                        .widgetAccentable()
                    Circle()
                        .stroke(track, lineWidth: s * 0.07)
                        .frame(width: s * 0.66, height: s * 0.66)
                    Circle().trim(from: 0, to: frac(max(0, min(100, main * 2))))
                        .rotation(.degrees(-90))
                        .stroke(outerFill, style: StrokeStyle(lineWidth: s * 0.07, lineCap: .round))
                        .frame(width: s * 0.66, height: s * 0.66)
                        .widgetAccentable()
                }
                if showLogo {
                    AgentLogo(agent: agent.agent)
                        .frame(width: s * 0.5, height: s * 0.5)
                }
            }
            .frame(width: s, height: s)
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
        .aspectRatio(1, contentMode: .fit)
    }

    private func frac(_ v: Double?) -> CGFloat {
        CGFloat(max(0, min(100, v ?? 0)) / 100)
    }
}

/// The quota bar from the logo: a thick rounded track with a status-coloured fill showing the
/// remaining percent. On the Lock Screen (vibrant) it is white on a faint track; the fill is
/// accentable for tinted home screens.
struct QuotaBar: View {
    /// Remaining percent, 0...100 (nil = empty).
    var value: Double?
    var color: Color
    var height: CGFloat = 12
    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        let f = CGFloat(max(0, min(100, value ?? 0)) / 100)
        let vibrant = renderingMode == .vibrant
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(vibrant ? Color.white.opacity(0.28) : Palette.track)
                if f > 0 {
                    Capsule(style: .continuous)
                        .fill(vibrant ? Color.white : color)
                        .frame(width: min(geo.size.width, max(height, geo.size.width * f)))
                        .widgetAccentable()
                }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// The thin weekly bar under the quota bar, in the weekly purple.
struct WeeklyBar: View {
    var value: Double?
    var height: CGFloat = 5

    var body: some View {
        QuotaBar(value: value, color: Palette.weekly, height: height)
    }
}

/// One big rounded number with a small "%" ("82%"), or "–" when there is none.
struct BigPercent: View {
    var value: Double?
    var size: CGFloat
    var dim = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 1) {
            Text(verbatim: value.map { String(Int($0.rounded())) } ?? "–")
                .font(.system(size: size, weight: .heavy, design: .rounded))
            if value != nil {
                Text(verbatim: "%")
                    .font(.system(size: size * 0.5, weight: .bold, design: .rounded))
            }
        }
        .monospacedDigit()
        .foregroundStyle(dim ? Palette.muted : Palette.text)
        .lineLimit(1)
        .minimumScaleFactor(0.6)
    }
}

/// The AI's plan ("Pro") as a small pill.
struct PlanChip: View {
    var plan: String

    var body: some View {
        Text(verbatim: plan)
            .font(.caption2.weight(.bold))
            .foregroundStyle(Palette.chipText)
            .lineLimit(1)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule().fill(Palette.chipBg))
    }
}

/// DW Bar's mark on the lavender plate (rounded square, radius about 28%).
struct LogoPlate: View {
    var size: CGFloat

    var body: some View {
        Image("DWLogoMark")
            .renderingMode(.original)
            .resizable()
            .fullColorInWidgets()
            .scaledToFit()
            .padding(size * 0.14)
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous).fill(Palette.lavender))
            .accessibilityHidden(true)
    }
}

/// Green when the computer uploaded recently, grey when it counts as offline.
struct StatusDot: View {
    var snapshot: SyncSnapshot
    var now: Date = .now
    var size: CGFloat = 6

    var body: some View {
        Circle()
            .fill(snapshot.isStale(now: now) ? Palette.muted : Palette.ok)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// The computer's battery in the same visual language: one full ring and a computer symbol.
struct BatteryRing: View {
    var battery: SyncSnapshot.Battery
    var os: String

    var body: some View {
        let level = Level(remaining: Double(battery.percent))
        GeometryReader { geo in
            let s = min(geo.size.width, geo.size.height)
            ZStack {
                Circle()
                    .stroke(Palette.ringTrack, lineWidth: s * 0.09)
                    .frame(width: s * 0.87, height: s * 0.87)
                Circle().trim(from: 0, to: CGFloat(battery.percent) / 100)
                    .rotation(.degrees(-90))
                    .stroke(Palette.color(level), style: StrokeStyle(lineWidth: s * 0.09, lineCap: .round))
                    .frame(width: s * 0.87, height: s * 0.87)
                Circle().fill(Palette.ringCenter).frame(width: s * 0.62, height: s * 0.62)
                Image(systemName: os == "macos" ? "laptopcomputer" : "pc")
                    .font(.system(size: s * 0.26, weight: .semibold))
                    .foregroundStyle(Palette.heading)
                if battery.charging {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: s * 0.2, weight: .bold))
                        .foregroundStyle(Palette.color(level))
                        .offset(y: -s * 0.43)
                }
            }
            .frame(width: s, height: s)
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

extension Image {
    /// Keep full-colour icons on tinted home screens (iOS 18+). Call after `resizable()`.
    @ViewBuilder
    func fullColorInWidgets() -> some View {
        if #available(iOS 18.0, *) {
            self.widgetAccentedRenderingMode(.fullColor)
        } else {
            self
        }
    }
}

/// "4時22分" / "2天21時" / "53分" until `date`.
enum Countdown {
    static func text(until date: Date?, now: Date = .now) -> String? {
        guard let date else { return nil }
        let mins = max(0, Int(date.timeIntervalSince(now) / 60))
        let d = mins / 1440, h = (mins % 1440) / 60, m = mins % 60
        if d > 0 { return String(format: String(localized: "%lld天%lld時"), d, h) }
        if h > 0 { return String(format: String(localized: "%lld時%lld分"), h, m) }
        return String(format: String(localized: "%lld分"), m)
    }
}

/// A countdown that stays right between widget timeline entries: under a day it is a live
/// timer ("4:22:10", stops at 0), longer ones show days and hours ("2天21時"), and a window
/// whose reset time has passed says so.
struct CountdownText: View {
    var until: Date?
    var didReset: Bool
    var now: Date
    var alignment: TextAlignment = .center

    var body: some View {
        if didReset {
            Text("已重置")
        } else if let until, until > now {
            if until.timeIntervalSince(now) < 24 * 3600 {
                // Timer text in widgets takes the full width it is given; align it explicitly.
                Text(timerInterval: now...until, countsDown: true, showsHours: true)
                    .multilineTextAlignment(alignment)
            } else {
                Text(Countdown.text(until: until, now: now) ?? "")
            }
        } else {
            Text(" ")
        }
    }
}
