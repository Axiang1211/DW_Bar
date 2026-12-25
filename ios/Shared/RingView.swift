import SwiftUI
import UIKit
import WidgetKit

/// DW Bar's colours: 「夜紫琥珀」 (night purple and amber, from the logo), dark / light.
/// Every screen and widget takes its colours from here.
enum Palette {
    static func dynamic(_ dark: UInt32, _ light: UInt32) -> Color {
        #if os(watchOS)
        return fixed(dark) // the watch is always dark
        #else
        return Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light) })
        #endif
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
    /// Amber used as text on the page: darker in light mode so it stays readable on white.
    static let accentText = dynamic(0xF8A628, 0x9A5B00)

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

extension WidgetRenderingMode {
    /// The system paints the widget in one colour and only keeps how opaque things are: the Lock
    /// Screen, and on Apple Watch every face with a tint.
    var isOneColor: Bool {
        #if os(watchOS)
        return self != .fullColor
        #else
        return self == .vibrant
        #endif
    }
}

/// The AI's icon on a round disc.
struct AgentLogo: View {
    var agent: String
    @Environment(\.displayScale) private var scale
    #if os(watchOS)
    @Environment(\.widgetRenderingMode) private var renderingMode
    private var disc: Color { renderingMode.isOneColor ? .white.opacity(0.15) : Palette.logoBg }
    /// One colour: only the drawing in the icon, not its background.
    private var glyphOnly: Bool { renderingMode.isOneColor }
    #else
    private var disc: Color { Palette.logoBg }
    private var glyphOnly: Bool { false }
    #endif

    var body: some View {
        GeometryReader { geo in
            let d = min(geo.size.width, geo.size.height)
            ZStack {
                Circle().fill(disc)
                if let img = glyphOnly ? LogoStore.glyph(agent, pixels: d * scale) : LogoStore.image(agent, pixels: d * scale) {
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
        let vibrant = renderingMode.isOneColor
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
        let vibrant = renderingMode.isOneColor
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
    /// The number's colour (default: the text colour).
    var color: Color? = nil
    /// Shown instead of "–" when there is no percentage (an AI with a balance).
    var instead: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 1) {
            Text(verbatim: value.map { String(Int($0.rounded())) } ?? instead ?? "–")
                .font(.system(size: value == nil && instead != nil ? size * 0.72 : size, weight: .heavy, design: .rounded))
            if value != nil {
                Text(verbatim: "%")
                    .font(.system(size: size * 0.5, weight: .bold, design: .rounded))
            }
        }
        .monospacedDigit()
        .foregroundStyle(dim ? Palette.muted : (value == nil && instead != nil ? Palette.text : color ?? Palette.text))
        .lineLimit(1)
        .minimumScaleFactor(0.5)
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
    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        #if os(watchOS)
        // One colour: the plate would hide the mark, so only a hint of it stays.
        let plain = renderingMode.isOneColor
        #else
        let plain = false
        #endif
        // The full mark is 512 px: too big for the small widgets (see LogoStore.image).
        Image(size <= 40 ? "DWLogoMarkSmall" : "DWLogoMark")
            .renderingMode(plain ? .template : .original)
            .resizable()
            .fullColorInWidgets()
            .scaledToFit()
            .foregroundStyle(.white)
            .padding(size * 0.14)
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous).fill(plain ? .white.opacity(0.18) : Palette.lavender))
            .accessibilityHidden(true)
    }
}

/// Green when the device uploaded recently, grey when it counts as offline.
struct StatusDot: View {
    var online: Bool
    var size: CGFloat = 6

    var body: some View {
        Circle()
            .fill(online ? Palette.ok : Palette.muted)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// One full ring showing a percent (a Bluetooth device's battery, one quota window), with
/// whatever goes in the middle.
struct PercentRing<Center: View>: View {
    var value: Double?
    var color: Color
    /// Ring thickness as a share of the size.
    var thickness: CGFloat = 0.12
    @ViewBuilder var center: () -> Center
    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        let vibrant = renderingMode.isOneColor
        GeometryReader { geo in
            let s = min(geo.size.width, geo.size.height)
            let line = s * thickness
            ZStack {
                Circle()
                    .stroke(vibrant ? Color.white.opacity(0.28) : Palette.ringTrack, lineWidth: line)
                    .frame(width: s - line, height: s - line)
                Circle().trim(from: 0, to: CGFloat(max(0, min(100, value ?? 0)) / 100))
                    .rotation(.degrees(-90))
                    .stroke(vibrant ? Color.white : color, style: StrokeStyle(lineWidth: line, lineCap: .round))
                    .frame(width: s - line, height: s - line)
                    .widgetAccentable()
                center()
            }
            .frame(width: s, height: s)
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

/// Two rings: the 5-hour window outside (level colour), the weekly one inside (purple), and
/// the AI's icon in the middle. Weekly-only AIs fill the outer ring with the weekly window.
struct DualRing: View {
    var agent: Agent
    var now: Date
    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        let g = Gauge(agent, now: now)
        let vibrant = renderingMode.isOneColor
        let track = vibrant ? Color.white.opacity(0.28) : Palette.ringTrack
        let outerColor = vibrant ? Color.white : Palette.color(g.blocked ? .off : g.level)
        let innerColor = vibrant ? Color.white.opacity(0.75) : Palette.weekly
        let outer = g.mode == .laps ? g.long : g.short
        let inner = g.mode == .laps ? nil : g.long
        GeometryReader { geo in
            let s = min(geo.size.width, geo.size.height)
            ZStack {
                ring(outer, color: outerColor, track: track, diameter: s * 0.9, line: s * 0.1)
                if g.mode == .split {
                    ring(inner, color: innerColor, track: track, diameter: s * 0.66, line: s * 0.08)
                }
                AgentLogo(agent: agent.agent)
                    .frame(width: s * 0.44, height: s * 0.44)
            }
            .frame(width: s, height: s)
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
        .aspectRatio(1, contentMode: .fit)
    }

    @ViewBuilder
    private func ring(_ value: Double?, color: Color, track: Color, diameter: CGFloat, line: CGFloat) -> some View {
        Circle()
            .stroke(track, lineWidth: line)
            .frame(width: diameter, height: diameter)
        Circle().trim(from: 0, to: CGFloat(max(0, min(100, value ?? 0)) / 100))
            .rotation(.degrees(-90))
            .stroke(color, style: StrokeStyle(lineWidth: line, lineCap: .round))
            .frame(width: diameter, height: diameter)
            .widgetAccentable()
    }
}

extension Image {
    /// Keep full-colour icons on tinted home screens (iOS 18+). Call after `resizable()`.
    @ViewBuilder
    func fullColorInWidgets() -> some View {
        if #available(iOS 18.0, watchOS 11.0, *) {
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

extension View {
    /// Low Power Mode is only a colour on screen, so VoiceOver says it after the percent.
    func lowPowerLabel(_ on: Bool, _ value: String) -> some View {
        accessibilityLabel(Text(verbatim: on ? "\(value), \(String(localized: "省電模式"))" : value))
    }
}

/// A green bolt shown next to (or on) a battery percent while the device is charging.
struct ChargingBolt: View {
    var size: CGFloat = 11

    var body: some View {
        Image(systemName: "bolt.fill")
            .font(.system(size: size, weight: .bold))
            .foregroundStyle(Palette.ok)
            .accessibilityLabel(Text("充電中"))
    }
}
