import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        NavigationStack {
            Group {
                if model.pairing == nil {
                    OnboardingView()
                } else {
                    UsageListView()
                }
            }
            .alert(model.notice ?? "", isPresented: Binding(get: { model.notice != nil }, set: { if !$0 { model.notice = nil } })) {
                Button("好") { model.notice = nil }
            }
        }
        .tint(Palette.accent)
    }
}

// MARK: - Not paired yet

struct OnboardingView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                Image("DWLogo")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 120, height: 120)
                    .padding(.top, 30)
                VStack(spacing: 8) {
                    Text("把 AI 用量放上主畫面")
                        .font(.title2.weight(.bold))
                    Text("DW Bar 會把電腦上讀到的用量加密後傳到這支 iPhone，顯示在小組件裡。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                VStack(alignment: .leading, spacing: 14) {
                    Step(n: 1, text: "在電腦上打開 DW Bar → 設定 → iPhone，打開「同步到 iPhone」。")
                    Step(n: 2, text: "用 iPhone 的相機掃描電腦上的 QR Code，點跳出的連結。")
                    Step(n: 3, text: "長按主畫面 → 編輯 → 加入小工具 → DW Bar。")
                }
                .padding(18)
                .background(RoundedRectangle(cornerRadius: 18).fill(Color(.secondarySystemBackground)))
                VStack(spacing: 10) {
                    Button {
                        model.pasteLink()
                    } label: {
                        Label("貼上配對連結", systemImage: "doc.on.clipboard")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    Button("先看示範") { model.pair(.demo) }
                        .controlSize(.large)
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 30)
        }
    }

    struct Step: View {
        var n: Int
        var text: LocalizedStringKey

        var body: some View {
            HStack(alignment: .top, spacing: 12) {
                Text("\(n)")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(Palette.accent))
                Text(text).font(.subheadline)
            }
        }
    }
}

// MARK: - Paired

struct UsageListView: View {
    @EnvironmentObject private var model: AppModel
    @State private var confirmUnpair = false

    var body: some View {
        List {
            if let s = model.snapshot {
                Section {
                    ComputerRow(snapshot: s)
                }
                Section {
                    ForEach(s.agents) { a in AgentRow(agent: a) }
                } footer: {
                    if model.pairing?.isDemo == true {
                        Text("這是示範資料。配對電腦後就會顯示你的用量。")
                    } else {
                        Text("用量在電腦上加密，只有這支 iPhone 解得開。")
                    }
                }
            } else {
                Section {
                    if model.loading {
                        HStack { ProgressView(); Text("讀取中…").foregroundStyle(.secondary) }
                    } else {
                        Text(model.error ?? String(localized: "等待電腦同步…"))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if let e = model.error, model.snapshot != nil {
                Section { Label(e, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary) }
            }
        }
        .navigationTitle(model.pairing?.isDemo == true ? String(localized: "示範") : (model.pairing?.name.isEmpty == false ? model.pairing!.name : "DW Bar"))
        .refreshable { await model.refresh() }
        .task { await model.refresh() }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("重新整理", systemImage: "arrow.clockwise") { Task { await model.refresh() } }
                    Button("取消配對", systemImage: "link.badge.plus", role: .destructive) { confirmUnpair = true }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .confirmationDialog("取消配對這台電腦？", isPresented: $confirmUnpair, titleVisibility: .visible) {
            Button("取消配對", role: .destructive) { model.unpair() }
        }
    }
}

struct ComputerRow: View {
    var snapshot: SyncSnapshot

    var body: some View {
        HStack(spacing: 14) {
            if let b = snapshot.battery {
                BatteryRing(battery: b, os: snapshot.device.os).frame(width: 52, height: 52)
            } else {
                Image(systemName: snapshot.device.os == "macos" ? "laptopcomputer" : "pc")
                    .font(.title)
                    .frame(width: 52, height: 52)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(snapshot.device.name).font(.headline)
                HStack(spacing: 6) {
                    Circle().fill(snapshot.isStale() ? Color.secondary : Palette.ok).frame(width: 7, height: 7)
                    Text(snapshot.isStale() ? String(localized: "電腦離線") : String(localized: "電腦在線上"))
                    Text("·")
                    Text(snapshot.updated, style: .relative)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            if let b = snapshot.battery {
                VStack(alignment: .trailing) {
                    Text("\(b.percent)%").font(.title3.weight(.bold)).monospacedDigit()
                    if b.charging {
                        Label("充電中", systemImage: "bolt.fill").font(.caption).foregroundStyle(Palette.ok)
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }
}

struct AgentRow: View {
    var agent: Agent

    var body: some View {
        let g = Gauge(agent)
        HStack(alignment: .top, spacing: 14) {
            DWRing(agent: agent).frame(width: 52, height: 52)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(agent.name).font(.headline)
                    if let plan = agent.plan {
                        Text(plan)
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color(.tertiarySystemFill)))
                    }
                    Spacer()
                    Text(g.main.map { "\(Int($0.rounded()))%" } ?? "–")
                        .font(.title3.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(g.blocked ? .secondary : .primary)
                }
                if agent.ok {
                    if g.blocked {
                        Text("每週額度已用完，要等每週重置後才能再用")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(Array(agent.windows.enumerated()), id: \.offset) { _, w in
                        HStack {
                            Text(windowName(w)).font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            if let c = Countdown.text(until: w.resetDate) {
                                Text(String(format: String(localized: "%@後重置"), c))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Text(String(format: String(localized: "剩 %lld%%"), Int(w.left.rounded())))
                                .font(.caption.weight(.semibold))
                                .monospacedDigit()
                        }
                        WindowBar(window: w, color: w.isLong && g.mode == .split ? Palette.weekly : Palette.color(Level(remaining: w.left)))
                    }
                } else {
                    Text(agent.notice ?? String(localized: "沒有資料"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 6)
    }

    private func windowName(_ w: UsageWindow) -> String {
        switch w.period {
        case "five_hour": return String(localized: "5 小時")
        case "day": return String(localized: "每日")
        case "week": return String(localized: "每週")
        case "month": return String(localized: "本期")
        default: return w.label
        }
    }

    struct WindowBar: View {
        var window: UsageWindow
        var color: Color

        var body: some View {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Palette.track)
                    Capsule().fill(color).frame(width: geo.size.width * window.left / 100)
                }
            }
            .frame(height: 6)
        }
    }
}
