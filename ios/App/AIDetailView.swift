import SwiftUI

/// The detail of one AI as a sheet (iPhone): looked up by id so it follows each refresh.
struct AIDetailSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    var entryId: String

    var body: some View {
        NavigationStack {
            Group {
                if let entry = model.entries.first(where: { $0.id == entryId }) {
                    AIDetailContent(entry: entry)
                } else {
                    ContentUnavailableView("沒有資料", systemImage: "questionmark.circle")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Palette.page.ignoresSafeArea())
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        dismiss()
                    } label: {
                        Label("關閉", systemImage: "xmark")
                    }
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }
}

/// Every window of one AI, labelled, grouped by model group (Antigravity), with when each
/// comes back and which devices reported it.
struct AIDetailContent: View {
    var entry: AIEntry

    var body: some View {
        TimelineView(.everyMinute) { ctx in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    if entry.agent.ok {
                        ForEach(entry.slices) { slice in
                            SliceCard(slice: slice, grouped: entry.isGrouped || slice.group != nil, now: ctx.date)
                        }
                    } else {
                        Text(verbatim: entry.agent.notice ?? String(localized: "沒有資料"))
                            .font(.subheadline)
                            .foregroundStyle(Palette.secondaryText)
                            .card()
                    }
                    if entry.agent.ok, let notice = entry.agent.notice {
                        Label(notice, systemImage: "info.circle")
                            .font(.footnote)
                            .foregroundStyle(Palette.secondaryText)
                            .card(padding: 14)
                    }
                    SourcesCard(sources: entry.sources, now: ctx.date)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
                .readableColumn()
            }
        }
        .background(Palette.page.ignoresSafeArea())
        .navigationTitle(Text(verbatim: entry.displayName))
        .navigationBarTitleDisplayMode(.inline)
    }

    private var header: some View {
        HStack(spacing: 14) {
            AgentLogo(agent: entry.agent.agent)
                .frame(width: 52, height: 52)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: entry.displayName)
                    .font(.title2.weight(.heavy))
                    .foregroundStyle(Palette.heading)
                if let sub = subtitle {
                    Text(verbatim: sub)
                        .font(.subheadline)
                        .foregroundStyle(Palette.secondaryText)
                }
            }
        }
        .padding(.top, 8)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    /// "Pro 方案 · 額度依模型分開計算"
    private var subtitle: String? {
        var parts: [String] = []
        if let plan = entry.agent.plan { parts.append(String(format: String(localized: "%@ 方案"), plan)) }
        if entry.isGrouped { parts.append(String(localized: "額度依模型分開計算")) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// One model group (or the whole AI): each window with its number, bar and reset.
struct SliceCard: View {
    var slice: AISlice
    var grouped: Bool
    var now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if grouped, let g = slice.groupName {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: g)
                        .font(.title3.weight(.heavy))
                        .foregroundStyle(Palette.text)
                    Text(String(format: String(localized: "%@ 回報的模型分組"), slice.agent.name))
                        .font(.caption)
                        .foregroundStyle(Palette.muted)
                }
                .accessibilityAddTraits(.isHeader)
            } else {
                Text("額度")
                    .font(.title3.weight(.heavy))
                    .foregroundStyle(Palette.text)
                    .accessibilityAddTraits(.isHeader)
            }
            let gauge = Gauge(slice.agent, now: now)
            if gauge.blocked {
                Text("每週額度已用完，要等每週重置後才能再用")
                    .font(.caption)
                    .foregroundStyle(Palette.accentText)
            }
            ForEach(Array(ordered.enumerated()), id: \.offset) { _, w in
                WindowDetailRow(window: w, now: now)
            }
            if let balance = slice.agent.balanceText {
                HStack(alignment: .firstTextBaseline) {
                    Text("API 餘額")
                        .font(.body)
                        .foregroundStyle(Palette.text)
                    Spacer(minLength: 8)
                    PercentLabel(value: nil, color: Palette.text, instead: balance)
                }
                .accessibilityElement(children: .combine)
            } else if slice.agent.windows.isEmpty {
                Text("沒有資料")
                    .font(.subheadline)
                    .foregroundStyle(Palette.muted)
            }
        }
        .card(padding: 18)
    }

    /// Short windows first, then long ones, then anything else.
    private var ordered: [UsageWindow] {
        let rank: [String: Int] = ["five_hour": 0, "day": 1, "week": 2, "month": 3]
        return slice.agent.windows.enumerated()
            .sorted { (rank[$0.element.period] ?? 4, $0.offset) < (rank[$1.element.period] ?? 4, $1.offset) }
            .map(\.element)
    }
}

/// "5 小時額度 … 19%", the bar, and "剩 19% · 3時24分後恢復（15:39）".
struct WindowDetailRow: View {
    var window: UsageWindow
    var now: Date

    var body: some View {
        let left = window.left(at: now)
        let color = window.isLong ? Palette.weekly : Palette.color(Level(remaining: left))
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: window.quotaName)
                    .font(.body)
                    .foregroundStyle(Palette.text)
                Spacer(minLength: 8)
                PercentLabel(value: left, color: color, style: .title2)
            }
            QuotaBar(value: left, color: color, height: 12)
            Text(verbatim: caption(left: left))
                .font(.footnote)
                .foregroundStyle(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private func caption(left: Double) -> String {
        let remaining = String(format: String(localized: "剩 %lld%%"), Int(left.rounded()))
        let when: String
        if window.hasReset(at: now) {
            when = String(localized: "已重置")
        } else if let r = window.resetDate, let c = Countdown.text(until: r, now: now) {
            when = String(format: String(localized: "%1$@後恢復（%2$@）"), c, Names.clock(r, now: now))
        } else if left >= 99.5 {
            when = String(localized: "用了才開始計時")
        } else {
            when = String(localized: "重置時間未知")
        }
        return "\(remaining) · \(when)"
    }
}

/// 資料來源: the devices that reported this AI, newest first.
struct SourcesCard: View {
    var sources: [AISource]
    var now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("資料來源")
                .font(.title3.weight(.heavy))
                .foregroundStyle(Palette.text)
                .accessibilityAddTraits(.isHeader)
            ForEach(sources) { s in
                HStack(spacing: 10) {
                    StatusDot(online: now.timeIntervalSince(s.updatedDate) <= 50 * 60, size: 9)
                    Text(verbatim: s.deviceName)
                        .font(.body)
                        .foregroundStyle(Palette.text)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Text(verbatim: Names.ago(s.updatedDate, now: now))
                        .font(.subheadline)
                        .foregroundStyle(Palette.secondaryText)
                }
                .accessibilityElement(children: .combine)
            }
            if sources.count > 1 {
                Text("多台電腦回報同一個帳號時，顯示最新的一筆。")
                    .font(.caption)
                    .foregroundStyle(Palette.muted)
            }
        }
        .card(padding: 18)
    }
}
