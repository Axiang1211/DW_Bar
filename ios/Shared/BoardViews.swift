import SwiftUI
import WidgetKit

// 組合看板 (2.0.6): the grid and its cells, drawn the same in the app's editor and in the widget.

extension Palette {
    /// A cell's tile on the board.
    static let boardTile = dynamic(0x1F1840, 0xF1EEFC)
}

/// Everything a board needs to draw itself.
struct BoardContext {
    var doc: ToolsDoc
    var state: CloudState?
    var thisDevice: String
    var thisName: String
    var localBattery: Battery? = nil
    var now: Date
}

/// The cells of a board on its grid. `maxRows`: rows below are left out (widget sizes).
struct BoardGridView: View {
    var board: ToolItem
    var context: BoardContext
    var maxRows: Int? = nil
    var spacing: CGFloat = 6
    /// The editor: the picked cell is outlined.
    var selected: String? = nil
    var dragging: String? = nil

    var body: some View {
        let cells = board.cells
        let layout = BoardLayout.place(cells, cols: board.cols)
        let rows = max(1, min(layout.rows, maxRows ?? layout.rows))
        GeometryReader { geo in
            let cols = CGFloat(board.cols)
            let uw = (geo.size.width - spacing * (cols - 1)) / cols
            let uh = (geo.size.height - spacing * CGFloat(rows - 1)) / CGFloat(rows)
            ZStack(alignment: .topLeading) {
                ForEach(Array(cells.prefix(BoardLayout.maxCells).enumerated()), id: \.element.key) { n, cell in
                    if n < layout.places.count, let p = layout.places[n], p.y + p.h <= rows {
                        let w = uw * CGFloat(p.w) + spacing * CGFloat(p.w - 1)
                        let h = uh * CGFloat(p.h) + spacing * CGFloat(p.h - 1)
                        BoardCellView(cell: cell, data: BoardResolver.data(cell, doc: context.doc, state: context.state,
                                                                            thisDevice: context.thisDevice, thisName: context.thisName,
                                                                            localBattery: context.localBattery, now: context.now),
                                      now: context.now, wide: p.w > p.h, big: p.w >= 2 && p.h >= 2)
                            .frame(width: w, height: h)
                            .overlay {
                                if selected == cell.key {
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .stroke(Palette.amber, lineWidth: 2.5)
                                }
                            }
                            .opacity(dragging == cell.key ? 0.35 : 1)
                            .offset(x: (uw + spacing) * CGFloat(p.x), y: (uh + spacing) * CGFloat(p.y))
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
    }
}

/// One cell in its style.
struct BoardCellView: View {
    var cell: BoardCell
    var data: BoardCellData
    var now: Date
    /// Wider than tall: a ring sits beside its value.
    var wide = false
    /// At least 2 × 2: larger type.
    var big = false
    @Environment(\.widgetRenderingMode) private var renderingMode

    private var title: String {
        let l = cell.label.trimmingCharacters(in: .whitespaces)
        return l.isEmpty ? data.name : l
    }

    var body: some View {
        GeometryReader { geo in
            let s = min(geo.size.width, geo.size.height)
            content(size: geo.size, s: s)
                .padding(cell.style == .code ? 5 : max(6, s * 0.09))
                .frame(width: geo.size.width, height: geo.size.height)
        }
        .background {
            if cell.style == .code && data.item != nil {
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white)
            } else {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(renderingMode == .vibrant ? Color.white.opacity(0.12) : Palette.boardTile)
            }
        }
        .opacity(data.missing ? 0.6 : 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(title) \(data.value)\(data.unit)" + (data.saver ? ", " + String(localized: "省電模式") : "")))
    }

    // MARK: Pieces

    @ViewBuilder
    private var icon: some View {
        if cell.showIcon {
            if let a = data.agent, !a.isEmpty {
                AgentLogo(agent: a)
            } else {
                Image(systemName: data.symbol)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(data.missing ? Palette.muted : Palette.text)
            }
        }
    }

    @ViewBuilder
    private func nameText(_ size: CGFloat) -> some View {
        if cell.showLabel {
            Text(verbatim: title)
                .font(.system(size: size, weight: .bold))
                .foregroundStyle(Palette.muted)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }

    @ViewBuilder
    private func valueText(_ size: CGFloat) -> some View {
        if cell.showValue {
            HStack(alignment: .firstTextBaseline, spacing: 1) {
                if data.charging && !data.offline {
                    ChargingBolt(size: size * 0.55)
                }
                Text(verbatim: data.value)
                    .font(.system(size: size, weight: .heavy, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(data.offline ? Palette.muted : data.textColor)
                if !data.unit.isEmpty {
                    Text(verbatim: data.unit)
                        .font(.system(size: size * 0.5, weight: .bold, design: .rounded))
                        .foregroundStyle(Palette.muted)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.5)
        }
    }

    // MARK: Styles

    @ViewBuilder
    private func content(size: CGSize, s: CGFloat) -> some View {
        switch cell.style {
        case .ring:
            let ring = PercentRing(value: data.fraction.map { $0 * 100 }, color: data.color, thickness: 0.13) {
                icon.padding(s * 0.16)
            }
            if wide {
                HStack(spacing: s * 0.12) {
                    ring.frame(height: size.height * 0.82)
                    VStack(alignment: .leading, spacing: 2) {
                        valueText(s * 0.3)
                        nameText(max(9, s * 0.15))
                    }
                    Spacer(minLength: 0)
                }
            } else {
                VStack(spacing: s * 0.04) {
                    ring
                    valueText(s * (big ? 0.18 : 0.2))
                    if big { nameText(max(9, s * 0.09)) }
                }
            }
        case .bar, .dots, .text:
            VStack(alignment: .leading, spacing: s * 0.08) {
                Spacer(minLength: 0)
                HStack(spacing: 5) {
                    icon.frame(width: s * (big ? 0.2 : 0.24), height: s * (big ? 0.2 : 0.24))
                    nameText(max(9, s * (big ? 0.1 : 0.15)))
                    Spacer(minLength: 2)
                    if cell.style == .text || !big { valueText(s * (big ? 0.18 : 0.22)) }
                }
                if big && cell.style != .text { valueText(s * 0.32) }
                if cell.style == .bar {
                    QuotaBar(value: data.fraction.map { $0 * 100 }, color: data.color, height: max(5, s * 0.1))
                } else if cell.style == .dots {
                    BoardDots(fraction: data.fraction, color: data.color)
                        .frame(height: s * (big ? 0.3 : 0.24))
                }
                Spacer(minLength: 0)
            }
        case .number:
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    icon.frame(width: s * 0.2, height: s * 0.2)
                    nameText(max(9, s * (big ? 0.1 : 0.14)))
                    Spacer(minLength: 0)
                }
                Spacer(minLength: 0)
                valueText(s * (big ? 0.42 : 0.38))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .digital:
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    icon.frame(width: s * 0.18, height: s * 0.18)
                    nameText(max(9, s * (big ? 0.1 : 0.14)))
                    Spacer(minLength: 0)
                }
                Spacer(minLength: 0)
                if cell.showValue {
                    Text(verbatim: data.value)
                        .font(.system(size: s * (big ? 0.36 : 0.34), weight: .heavy, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(data.color)
                        .lineLimit(1)
                        .minimumScaleFactor(0.4)
                }
                if let z = data.zone {
                    Text(verbatim: ClockText.day(now, zone: z.timeZone) + " " + ClockText.offset(now, zone: z.timeZone))
                        .font(.system(size: max(8, s * 0.1), weight: .medium))
                        .foregroundStyle(Palette.muted)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .analog:
            VStack(spacing: 3) {
                AnalogClockFace(date: now, zone: data.zone?.timeZone ?? .current,
                                hand: ToolColor.all.contains(cell.color) ? data.color : Palette.text)
                nameText(max(9, s * 0.12))
            }
        case .list:
            VStack(alignment: .leading, spacing: 3) {
                ForEach(Array(data.zones.prefix(4).enumerated()), id: \.offset) { _, z in
                    HStack(spacing: 6) {
                        Text(verbatim: z.displayName)
                            .font(.system(size: max(9, s * 0.13), weight: .bold))
                            .foregroundStyle(Palette.muted)
                            .lineLimit(1)
                        Spacer(minLength: 2)
                        Text(verbatim: ClockText.time(now, zone: z.timeZone, h24: data.h24))
                            .font(.system(size: max(11, s * 0.17), weight: .heavy, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(data.color)
                            .lineLimit(1)
                    }
                }
            }
            .minimumScaleFactor(0.6)
        case .code:
            if let it = data.item {
                VStack(spacing: 2) {
                    CodePlate(format: it.format, content: it.content, caption: size.height > 120, cornerRadius: 10, padding: 2)
                    if cell.showLabel {
                        Text(verbatim: title)
                            .font(.system(size: max(9, s * 0.09), weight: .heavy))
                            .foregroundStyle(Color.black.opacity(0.7))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                }
                .environment(\.colorScheme, .light)
            } else {
                missingView(s)
            }
        case .label:
            VStack(spacing: 4) {
                icon.frame(width: s * 0.34, height: s * 0.34)
                nameText(max(9, s * 0.14))
            }
        }
    }

    private func missingView(_ s: CGFloat) -> some View {
        VStack(spacing: 4) {
            Image(systemName: data.symbol)
                .font(.system(size: s * 0.24, weight: .semibold))
                .foregroundStyle(Palette.muted)
            Text("在 App 新增")
                .font(.system(size: max(9, s * 0.1), weight: .medium))
                .foregroundStyle(Palette.muted)
                .multilineTextAlignment(.center)
        }
    }
}

/// Twenty dots, filled from the left: another way to show a share.
struct BoardDots: View {
    var fraction: Double?
    var color: Color
    var count = 20
    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        let on = Int((max(0, min(1, fraction ?? 0)) * Double(count)).rounded())
        let vibrant = renderingMode == .vibrant
        GeometryReader { geo in
            let perRow = count / 2
            let gap: CGFloat = 3
            let d = min((geo.size.width - gap * CGFloat(perRow - 1)) / CGFloat(perRow), (geo.size.height - gap) / 2)
            VStack(alignment: .leading, spacing: gap) {
                ForEach(0..<2, id: \.self) { r in
                    HStack(spacing: gap) {
                        ForEach(0..<perRow, id: \.self) { c in
                            let i = r * perRow + c
                            Circle()
                                .fill(i < on ? (vibrant ? Color.white : color) : (vibrant ? Color.white.opacity(0.25) : Palette.track))
                                .frame(width: d, height: d)
                        }
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// A clock face with hour and minute hands, at `date` in `zone`.
struct AnalogClockFace: View {
    var date: Date
    var zone: TimeZone
    var hand: Color = Palette.text

    var body: some View {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone
        let c = cal.dateComponents([.hour, .minute], from: date)
        let m = Double(c.minute ?? 0)
        let h = Double((c.hour ?? 0) % 12) + m / 60
        return GeometryReader { geo in
            let s = min(geo.size.width, geo.size.height)
            ZStack {
                Circle().fill(Palette.ringCenter)
                ForEach(0..<12, id: \.self) { i in
                    Capsule()
                        .fill(Palette.muted)
                        .frame(width: s * (i % 3 == 0 ? 0.045 : 0.03), height: s * (i % 3 == 0 ? 0.1 : 0.06))
                        .offset(y: -s * 0.4)
                        .rotationEffect(.degrees(Double(i) * 30))
                }
                Capsule()
                    .fill(hand)
                    .frame(width: s * 0.07, height: s * 0.28)
                    .offset(y: -s * 0.12)
                    .rotationEffect(.degrees(h * 30))
                Capsule()
                    .fill(hand)
                    .frame(width: s * 0.045, height: s * 0.4)
                    .offset(y: -s * 0.18)
                    .rotationEffect(.degrees(m * 6))
                Circle().fill(Palette.amber).frame(width: s * 0.1, height: s * 0.1)
            }
            .frame(width: s, height: s)
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}
