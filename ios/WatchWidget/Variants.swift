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
struct VW: Widget {
    var v = "A"
    init() {}
    init(_ v: String) { self.v = v }
    var body: some WidgetConfiguration {
        let v = v
        return StaticConfiguration(kind: "DWV\(v)", provider: VProvider()) { _ in VCorner(v: v).containerBackground(.black, for: .widget) }
            .configurationDisplayName("V\(v)").supportedFamilies([.accessoryCorner])
    }
}
struct VBundle: WidgetBundle {
    var body: some Widget { VW("A"); VW("B"); VW("C"); VW("D"); VW("E"); VW("F"); VW("G"); VW("H") }
}
