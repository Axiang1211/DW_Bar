import SwiftUI
import WidgetKit

// Temporary branch only (never merged): the App Store pictures, with sample data.
// -dwstore YES, -dwtab overview|devices|widgets|settings, -dwdetail <agent>, -dwrender YES

enum StoreShots {
    static var on: Bool { UserDefaults.standard.bool(forKey: "dwstore") }
    static var tab: String { UserDefaults.standard.string(forKey: "dwtab") ?? "overview" }
    static var detail: String? { UserDefaults.standard.string(forKey: "dwdetail") }

    @MainActor static func prepare() {
        guard on else { return }
        CloudStore.shared.isDemo = true
        ToolsFile.save(doc())
        if UserDefaults.standard.bool(forKey: "dwrender") { DispatchQueue.main.asyncAfter(deadline: .now() + 2) { MainActor.assumeIsolated { render() } } }
    }

    static func doc() -> ToolsDoc {
        var d = ToolSamples.doc()
        for i in d.items.indices {
            switch d.items[i].id {
            case "w_s4": d.items[i].name = "DW Bar"
            case "w_s5":
                d.items[i].name = "DW Bar"
                d.items[i].content = "https://dwbar.app.dreamsworld.top"
            default: break
            }
        }
        var p = ToolItem(kind: .pomodoro)
        p.id = "w_s10"
        p.order = 20
        d.items.append(p)
        return d
    }

    @MainActor static func render() {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let now = Date()
        var log: [String] = []
        func opts(_ mode: ShowMode, _ style: WidgetStyle, _ quota: QuotaKind = .fiveHour) -> UsageOptions {
            var o = UsageOptions(); o.mode = mode; o.style = style; o.quota = quota; return o
        }
        func put<V: View>(_ name: String, _ family: WidgetFamily, _ view: V) {
            let size: CGSize = switch family {
            case .systemSmall: CGSize(width: 170, height: 170)
            case .systemMedium: CGSize(width: 364, height: 170)
            default: CGSize(width: 364, height: 382)
            }
            let scheme: ColorScheme = UIScreen.main.traitCollection.userInterfaceStyle == .dark ? .dark : .light
            do {
                let r = ImageRenderer(content: view
                    .environment(\.storeFamily, family)
                    .padding(16)
                    .frame(width: size.width, height: size.height)
                    .background(Palette.widgetBg)
                    .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                    .environment(\.colorScheme, scheme))
                r.scale = 4
                r.isOpaque = false
                guard let png = r.uiImage?.pngData() else { log.append("no image \(name)"); return }
                do { try png.write(to: dir.appendingPathComponent("\(name)-\(scheme == .dark ? "dark" : "light").png")); log.append("\(name) \(png.count)") } catch { log.append("\(name) \(error)") }
            }
        }
        let feed = WidgetLoader.sample
        let d = doc()
        func tool(_ id: String) -> ToolEntry { ToolEntry(date: now, doc: d, itemId: id, groupId: nil, feed: feed, sample: true) }
        put("usage-medium", .systemMedium, UsageWidgetView(entry: FeedEntry(date: now, feed: feed, options: opts(.lowest, .bar))))
        put("usage-rings", .systemMedium, UsageWidgetView(entry: FeedEntry(date: now, feed: feed, options: opts(.lowest, .ring, .both))))
        put("usage-small", .systemSmall, UsageWidgetView(entry: FeedEntry(date: now, feed: feed, options: opts(.lowest, .number))))
        put("ring-small", .systemSmall, RingWidgetView(entry: FeedEntry(date: now, feed: feed, options: opts(.highest, .ring, .both))))
        put("bluetooth-medium", .systemMedium, BluetoothWidgetView(entry: FeedEntry(date: now, feed: feed, options: UsageOptions())))
        put("countdown-small", .systemSmall, CountdownWidgetView(entry: tool("w_s1")))
        put("countdown-medium", .systemMedium, CountdownWidgetView(entry: tool("w_s1")))
        put("clock-medium", .systemMedium, ClockWidgetView(entry: tool("w_s6")))
        put("mix-medium", .systemMedium, MixWidgetView(entry: tool("w_s8")))
        put("progress-small", .systemSmall, ProgressWidgetView(entry: tool("w_s7")))
        put("code-small", .systemSmall, CodeWidgetView(entry: tool("w_s5")))
        put("board-large", .systemLarge, BoardWidgetView(entry: BoardProvider.sample()))
        try? Data(log.joined(separator: "\n").utf8).write(to: dir.appendingPathComponent("render.txt"))
    }
}

private struct StoreFamilyKey: EnvironmentKey { static let defaultValue: WidgetFamily = .systemSmall }
extension EnvironmentValues {
    var storeFamily: WidgetFamily {
        get { self[StoreFamilyKey.self] }
        set { self[StoreFamilyKey.self] = newValue }
    }
}
