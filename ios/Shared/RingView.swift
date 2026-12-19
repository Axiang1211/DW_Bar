import SwiftUI
import UIKit
import WidgetKit

/// DW Bar's colours (same as the desktop capsule, dark / light).
enum Palette {
    static func dynamic(_ dark: UInt32, _ light: UInt32) -> Color {
        Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light) })
    }
    static let ok = dynamic(0x3CCF6E, 0x1F9D4C)
    static let warn = dynamic(0xF0B03C, 0xC98512)
    static let crit = dynamic(0xF06450, 0xD4402E)
    static let weekly = dynamic(0x8B80F9, 0x6A5EE6)
    static let track = Color.primary.opacity(0.14)
    static let off = Color.secondary.opacity(0.55)
    static let logoBg = dynamic(0x18161F, 0xF4F3F7)
    static let accent = Color(UIColor(hex: 0xF07052))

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
                        .foregroundStyle(.primary)
                }
            }
            .frame(width: d, height: d)
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
    }
}

/// DW Bar's ring: the 5-hour window as the upper half arc (colour = level), the weekly
/// window as the inner purple circle, the AI's icon in the middle. Weekly-only AIs get two
/// full laps in the level colour.
struct DWRing: View {
    var agent: Agent
    var now: Date = .now
    var showLogo = true

    var body: some View {
        let g = Gauge(agent, now: now)
        GeometryReader { geo in
            let s = min(geo.size.width, geo.size.height)
            ZStack {
                switch g.mode {
                case .split:
                    // Outer: upper half arc. A Circle starts at 3 o'clock and runs clockwise;
                    // turned 180° it starts at 9 o'clock and runs over the top.
                    Circle().trim(from: 0, to: 0.5)
                        .rotation(.degrees(180))
                        .stroke(Palette.track, style: StrokeStyle(lineWidth: s * 0.09, lineCap: .round))
                        .frame(width: s * 0.87, height: s * 0.87)
                    Circle().trim(from: 0, to: 0.5 * frac(g.short))
                        .rotation(.degrees(180))
                        .stroke(Palette.color(g.level), style: StrokeStyle(lineWidth: s * 0.09, lineCap: .round))
                        .frame(width: s * 0.87, height: s * 0.87)
                    // Inner: weekly circle from 12 o'clock.
                    Circle()
                        .stroke(Palette.track, lineWidth: s * 0.07)
                        .frame(width: s * 0.66, height: s * 0.66)
                    Circle().trim(from: 0, to: frac(g.long))
                        .rotation(.degrees(-90))
                        .stroke(Palette.weekly, style: StrokeStyle(lineWidth: s * 0.07, lineCap: .round))
                        .frame(width: s * 0.66, height: s * 0.66)
                case .laps:
                    let main = g.main ?? 0
                    Circle()
                        .stroke(Palette.track, lineWidth: s * 0.09)
                        .frame(width: s * 0.87, height: s * 0.87)
                    Circle().trim(from: 0, to: frac(max(0, min(100, (main - 50) * 2))))
                        .rotation(.degrees(-90))
                        .stroke(Palette.color(g.level), style: StrokeStyle(lineWidth: s * 0.09, lineCap: .round))
                        .frame(width: s * 0.87, height: s * 0.87)
                    Circle()
                        .stroke(Palette.track, lineWidth: s * 0.07)
                        .frame(width: s * 0.66, height: s * 0.66)
                    Circle().trim(from: 0, to: frac(max(0, min(100, main * 2))))
                        .rotation(.degrees(-90))
                        .stroke(Palette.color(g.level), style: StrokeStyle(lineWidth: s * 0.07, lineCap: .round))
                        .frame(width: s * 0.66, height: s * 0.66)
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
                    .stroke(Palette.track, lineWidth: s * 0.09)
                    .frame(width: s * 0.87, height: s * 0.87)
                Circle().trim(from: 0, to: CGFloat(battery.percent) / 100)
                    .rotation(.degrees(-90))
                    .stroke(Palette.color(level), style: StrokeStyle(lineWidth: s * 0.09, lineCap: .round))
                    .frame(width: s * 0.87, height: s * 0.87)
                Circle().fill(Palette.logoBg).frame(width: s * 0.62, height: s * 0.62)
                Image(systemName: os == "macos" ? "laptopcomputer" : "pc")
                    .font(.system(size: s * 0.26, weight: .semibold))
                    .foregroundStyle(.primary)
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
