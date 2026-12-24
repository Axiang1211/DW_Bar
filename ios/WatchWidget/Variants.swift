import SwiftUI
import WidgetKit

// Preview branch only: ways to draw a corner, side by side on a real face.
struct VEntry: TimelineEntry { let date: Date }
struct VProvider: TimelineProvider {
    func placeholder(in context: Context) -> VEntry { VEntry(date: .now) }
    func getSnapshot(in context: Context, completion: @escaping (VEntry) -> Void) { completion(VEntry(date: .now)) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<VEntry>) -> Void) { completion(Timeline(entries: [VEntry(date: .now)], policy: .never)) }
}
struct VCorner: View {
    var v: String
    var big: some View { Text(verbatim: "45%").font(.system(size: 20, weight: .bold, design: .rounded)).widgetCurvesContent() }
    var disc: some View { ZStack { AccessoryWidgetBackground(); Image(systemName: "computermouse").font(.system(size: 18, weight: .semibold)) } }
    var body: some View {
        switch v {
        case "A": big.widgetLabel { ProgressView(value: 0.45).tint(.orange) }
        case "B": disc.widgetLabel { ProgressView(value: 0.45) { Text(verbatim: "45%") }.tint(.orange) }
        case "C": disc.widgetLabel { Text(verbatim: "滑鼠 45%") }
        case "D": big.widgetLabel { SwiftUI.Gauge(value: 0.45) { Text("x") } currentValueLabel: { Text("45") } minimumValueLabel: { AnyView(Image(systemName: "computermouse")) } maximumValueLabel: { AnyView(EmptyView()) }.gaugeStyle(.accessoryLinearCapacity).tint(.orange) }
        case "E": disc.widgetLabel { SwiftUI.Gauge(value: 0.45) { Text(verbatim: "45%") }.gaugeStyle(.accessoryLinearCapacity).tint(.orange) }
        case "F": big.widgetLabel { Text(verbatim: "MX Master 3S") }
        case "G": Text(verbatim: "滑鼠 45%").font(.system(size: 18, weight: .bold)).widgetCurvesContent().widgetLabel { ProgressView(value: 0.45).tint(.orange) }
        default: big.widgetLabel { SwiftUI.Gauge(value: 0.45) { Image(systemName: "computermouse") }.gaugeStyle(.accessoryLinearCapacity).tint(.orange) }
        }
    }
}
struct VWA: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "DWVA", provider: VProvider()) { _ in VCorner(v: "A").containerBackground(.black, for: .widget) }
            .configurationDisplayName("VA").supportedFamilies([.accessoryCorner])
    }
}
struct VWB: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "DWVB", provider: VProvider()) { _ in VCorner(v: "B").containerBackground(.black, for: .widget) }
            .configurationDisplayName("VB").supportedFamilies([.accessoryCorner])
    }
}
struct VWC: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "DWVC", provider: VProvider()) { _ in VCorner(v: "C").containerBackground(.black, for: .widget) }
            .configurationDisplayName("VC").supportedFamilies([.accessoryCorner])
    }
}
struct VWD: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "DWVD", provider: VProvider()) { _ in VCorner(v: "D").containerBackground(.black, for: .widget) }
            .configurationDisplayName("VD").supportedFamilies([.accessoryCorner])
    }
}
struct VWE: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "DWVE", provider: VProvider()) { _ in VCorner(v: "E").containerBackground(.black, for: .widget) }
            .configurationDisplayName("VE").supportedFamilies([.accessoryCorner])
    }
}
struct VWF: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "DWVF", provider: VProvider()) { _ in VCorner(v: "F").containerBackground(.black, for: .widget) }
            .configurationDisplayName("VF").supportedFamilies([.accessoryCorner])
    }
}
struct VWG: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "DWVG", provider: VProvider()) { _ in VCorner(v: "G").containerBackground(.black, for: .widget) }
            .configurationDisplayName("VG").supportedFamilies([.accessoryCorner])
    }
}
struct VWH: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "DWVH", provider: VProvider()) { _ in VCorner(v: "H").containerBackground(.black, for: .widget) }
            .configurationDisplayName("VH").supportedFamilies([.accessoryCorner])
    }
}
