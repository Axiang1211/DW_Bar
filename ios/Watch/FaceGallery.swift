#if DEBUG
import SwiftUI
import WidgetKit

/// Debug builds only: the complications' contents at their 46 mm sizes with sample numbers, for
/// screenshots (`-dwgallery circles|battery|ai|both`). The real ones are drawn by the watch face.
struct FaceGallery: View {
    var part: String

    var body: some View {
        let now = Date()
        let s = CloudState.watchDemo(now: now)
        let batteries = s.watchBatteries(thisId: "demo-watch", now: now).filter { $0.percent != nil }
        let ais = s.watchAIs(now: now)
        VStack(spacing: 10) {
            switch part {
            case "circles":
                HStack(spacing: 12) { ForEach(batteries.lowestFirst.prefix(3)) { BatteryCircleFace(battery: $0).frame(width: 50, height: 50) } }
                HStack(spacing: 12) { ForEach(ais.prefix(3)) { AICircleFace(slice: $0, now: now).frame(width: 50, height: 50) } }
            case "battery":
                card { BatteryRowFace(batteries: batteries) }
                if let b = batteries.first(where: \.saving) { card { BatteryWideFace(battery: b) } }
            case "ai":
                ForEach(ais.prefix(2)) { a in card { AIWideFace(slice: a, now: now) } }
            default:
                card { BothFace(batteries: batteries, ais: s.watchTopAIs(now: now), now: now) }
                // As on a face with a tint, where the system keeps only the opacity.
                card { BothFace(batteries: batteries, ais: s.watchTopAIs(now: now), now: now) }
                    .environment(\.widgetRenderingMode, .accented).grayscale(1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.ignoresSafeArea())
        .task {
            _ = await LogoStore.shared.prefetch(ais.map(\.agent.agent))
        }
    }

    private func card<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        c().padding(.horizontal, 10).padding(.vertical, 7).frame(width: 191, height: 81)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Palette.widgetBg))
    }
}
#endif
