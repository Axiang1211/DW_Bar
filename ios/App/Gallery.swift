import SwiftUI

/// Preview branch only: the widget layouts with this device's state, drawn in the app.
struct WidgetGallery: View {
    var body: some View {
        let state = WidgetLoader.knownState() ?? .demo()
        let now = Date()
        let all = state.slices()
        let ds = all.filter { $0.agent.agent == "deepseek" }
        ScrollView {
            VStack(spacing: 14) {
                HStack(spacing: 14) {
                    ForEach([WidgetStyle.number, .ring], id: \.self) { st in
                        let o = opts(st)
                        Group { if let s = ds.first { if st == .number { SmallNumberView(slice: s, options: o, now: now) } else { SmallRingView(slice: s, options: o, now: now) } } }
                            .padding(14).frame(width: 164, height: 164).background(WidgetBackground()).clipShape(RoundedRectangle(cornerRadius: 24))
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    WidgetHeader(title: "AI 用量", trailing: "全部電腦")
                    BarListView(slices: Array((ds + all.filter { $0.agent.agent != "deepseek" }).prefix(4)), options: opts(.bar), now: now, compact: false)
                }.padding(14).frame(width: 344, height: 164).background(WidgetBackground()).clipShape(RoundedRectangle(cornerRadius: 24))
                RingRowView(slices: Array((all.filter { $0.agent.agent != "deepseek" } + ds).prefix(4)), options: opts(.ring), now: now)
                    .padding(14).frame(width: 344, height: 164).background(WidgetBackground()).clipShape(RoundedRectangle(cornerRadius: 24))
            }.padding()
        }.background(Color.gray.opacity(0.4))
    }
    func opts(_ s: WidgetStyle) -> UsageOptions {
        var o = UsageOptions()
        o.style = s; o.mode = .custom
        return o
    }
}
