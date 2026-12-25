import SwiftUI

/// 設定: the account, its devices, widgets help, problem reports, privacy and version.
struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var confirmSignOut = false
    @State private var confirmDelete = false
    @State private var removing: DeviceInfo?
    @State private var showReport = false

    var body: some View {
        Form {
            if model.isDemo {
                Section {
                    Text("示範模式只顯示範例資料。登入後就會看到你自己的電腦和 AI 用量。")
                        .foregroundStyle(Palette.secondaryText)
                    Button("結束示範") { model.endDemo() }
                        .fontWeight(.bold)
                } header: {
                    Text("示範")
                }
            } else {
                accountSection
                aiSection
                devicesSection
            }

            Section {
                NavigationLink {
                    WidgetHelpView()
                } label: {
                    Label("加入小工具", systemImage: "square.grid.2x2")
                }
                Button {
                    showReport = true
                } label: {
                    Label("回報問題", systemImage: "exclamationmark.bubble")
                }
                Link(destination: AppConfig.privacyURL) {
                    Label("隱私權政策", systemImage: "hand.raised")
                }
            } header: {
                Text("幫助")
            }

            Section {
                LabeledContent("版本") {
                    Text(verbatim: "\(AppConfig.version) (\(AppConfig.build))")
                }
            } footer: {
                DisclaimerText()
                    .padding(.top, 8)
            }

            if model.phase == .signedIn {
                Section {
                    Button("登出") { confirmSignOut = true }
                    Button("刪除帳號", role: .destructive) { confirmDelete = true }
                } footer: {
                    Text("刪除帳號會刪除帳號、所有裝置和同步的資料，無法復原。")
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Palette.page.ignoresSafeArea())
        .navigationTitle(Text("設定"))
        .navigationBarTitleDisplayMode(.large)
        .disabled(model.busy)
        .overlay {
            if model.busy { ProgressView().controlSize(.large) }
        }
        .task { await model.loadAccount() }
        .refreshable { await Task { await model.loadAccount() }.value }
        .sheet(isPresented: $showReport) {
            ReportView()
                .environmentObject(model)
        }
        .confirmationDialog("登出 DW Bar？", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("登出", role: .destructive) { Task { await model.signOut() } }
        } message: {
            Text("這台裝置會停止同步，小工具也會清空。")
        }
        .alert("刪除帳號？", isPresented: $confirmDelete) {
            Button("刪除帳號", role: .destructive) { Task { await model.deleteAccount() } }
            Button("取消", role: .cancel) {}
        } message: {
            Text("會刪除帳號、所有裝置和同步的資料，所有電腦和手機都會被登出。這個動作無法復原。")
        }
        .confirmationDialog("移除這台裝置？", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            titleVisibility: .visible, presenting: removing) { d in
            Button("移除", role: .destructive) {
                Task { await model.removeDevice(d.id) }
            }
        } message: { d in
            Text(String(format: String(localized: "「%@」會被登出，它的資料也會刪除。"), d.name))
        }
    }

    @ViewBuilder
    private var accountSection: some View {
        Section {
            if let s = model.session {
                HStack(spacing: 14) {
                    AccountBadge(email: s.account.email, size: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: s.account.email)
                            .font(.headline)
                            .foregroundStyle(Palette.text)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Text(s.method == "apple" ? String(localized: "以 Apple 帳號登入") : String(localized: "以 Google 帳號登入"))
                            .font(.subheadline)
                            .foregroundStyle(Palette.secondaryText)
                    }
                }
                .padding(.vertical, 4)
                .accessibilityElement(children: .combine)
            }
        } header: {
            Text("帳號")
        } footer: {
            Text("在電腦和手機用同一個帳號登入，就能在這裡看到每台裝置。")
        }
    }

    private var aiSection: some View {
        Section {
            NavigationLink {
                DeepSeekView()
            } label: {
                LabeledContent {
                    Text(verbatim: model.deepSeekLinked ? model.deepSeek?.balanceText ?? String(localized: "已登入") : String(localized: "未登入"))
                } label: {
                    Label {
                        Text(verbatim: "DeepSeek")
                    } icon: {
                        Image(systemName: "key")
                    }
                }
            }
        } header: {
            Text("在這台裝置登入 AI")
        } footer: {
            Text("用你的 API key 直接讀 DeepSeek 的餘額，不用開電腦。其他 AI 由電腦同步。")
        }
    }

    @ViewBuilder
    private var devicesSection: some View {
        let devices = model.accountDevices ?? model.state?.sortedDevices ?? []
        Section {
            if devices.isEmpty {
                Text("沒有其他裝置")
                    .foregroundStyle(Palette.muted)
            }
            ForEach(devices) { d in
                HStack(spacing: 12) {
                    Image(systemName: Names.deviceSymbol(d))
                        .foregroundStyle(Palette.heading)
                        .frame(width: 28)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: d.name)
                            .foregroundStyle(Palette.text)
                            .lineLimit(1)
                        Text(verbatim: detail(d))
                            .font(.caption)
                            .foregroundStyle(Palette.muted)
                    }
                    Spacer(minLength: 8)
                    if d.id != model.deviceId {
                        Button(role: .destructive) {
                            removing = d
                        } label: {
                            Label("移除", systemImage: "minus.circle")
                                .labelStyle(.iconOnly)
                                .foregroundStyle(Palette.crit)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(Text(String(format: String(localized: "移除 %@"), d.name)))
                    }
                }
            }
        } header: {
            Text("裝置")
        }
    }

    private func detail(_ d: DeviceInfo) -> String {
        var parts = [Names.os(of: d)]
        if d.id == model.deviceId { parts.append(String(localized: "這台裝置")) }
        if let v = d.app_version { parts.append("DW Bar \(v)") }
        if let u = d.updatedDate { parts.append(Names.ago(u)) }
        return parts.joined(separator: " · ")
    }
}

/// How to add and set up the widgets.
struct WidgetHelpView: View {
    var body: some View {
        Form {
            Section {
                Step(n: 1, text: "長按主畫面的空白處，點左上角的「編輯」→「加入小工具」。")
                Step(n: 2, text: "搜尋 DW Bar，選「AI 用量」、「雙圓環」或「藍牙裝置」，再選大小。")
                Step(n: 3, text: "加好後長按小工具 →「編輯小工具」，就能設定要顯示的內容。")
            } header: {
                Text("主畫面")
            }
            Section {
                Text("顯示：最少剩餘、最多剩餘，或自訂一個 AI（Antigravity 可以選模型分組）。")
                Text("額度：5 小時、每週，或兩個都顯示。")
                Text("電腦：全部電腦，或只看某一台。")
                Text("重置時間：倒數，或顯示幾點恢復。")
                Text("樣式：數字、圓環或額度條。")
            } header: {
                Text("可以設定")
            }
            Section {
                Text("在鎖定畫面長按 →「自訂」→ 鎖定畫面 → 點小工具區域，加入 DW Bar。")
            } header: {
                Text("鎖定畫面")
            }
            Section {
                Step(n: 1, text: "在 iPhone 的 Watch App 安裝 DW Bar，再到手錶上打開一次，它會自動登入。")
                Step(n: 2, text: "長按錶面 →「編輯」→ 滑到「複雜功能」，點一個位置，選 DW Bar 的「電量」或「AI 用量」。")
                Step(n: 3, text: "智慧型疊放：在錶面往上滑，長按 →「＋」，選 DW Bar 的「電量＋AI」。")
                Text("錶面上的數字大約每 15 到 60 分鐘更新一次，由 watchOS 決定；點一下打開就是最新的。")
            } header: {
                Text("Apple Watch")
            }
            Section {
                Text("小工具大約每 15 分鐘更新一次；打開 App 時會立刻更新。")
            }
            Section {
                Text("把任一個會顯示用量或電量的 DW Bar 小工具放在主畫面，沒打開 App 時，這台裝置的電量也會跟著小工具上傳，大約 15 到 60 分鐘一次。")
                Text("想更準時：在「捷徑」App 建立自動化（例如接上充電器時），加入 DW Bar 的「同步電量」。")
                Text("設定 → 一般 → 背景 App 重新整理要開著，也不要從多工畫面把 DW Bar 滑掉。")
            } header: {
                Text("讓其他裝置看到這台的電量")
            }
        }
        .font(.subheadline)
        .foregroundStyle(Palette.text)
        .scrollContentBackground(.hidden)
        .background(Palette.page.ignoresSafeArea())
        .navigationTitle(Text("加入小工具"))
        .navigationBarTitleDisplayMode(.inline)
    }

    struct Step: View {
        var n: Int
        var text: LocalizedStringKey

        var body: some View {
            HStack(alignment: .top, spacing: 10) {
                Text(verbatim: "\(n)")
                    .font(.system(.footnote, design: .rounded).weight(.heavy))
                    .foregroundStyle(Palette.onAmber)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(Palette.amber))
                    .accessibilityHidden(true)
                Text(text)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
            }
        }
    }
}

/// 回報問題: what happened, an optional email, and the app's log.
struct ReportView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var email = ""
    @State private var sending = false
    @State private var sent = false
    @State private var failure: String?
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Group {
                if sent {
                    sentView
                } else {
                    form
                }
            }
            .background(Palette.page.ignoresSafeArea())
            .navigationTitle(Text("回報問題"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if !sent {
                        Button("取消") { dismiss() }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if sent {
                        Button("完成") { dismiss() }
                            .fontWeight(.bold)
                    } else if sending {
                        ProgressView()
                    } else {
                        Button("送出") {
                            Task {
                                sending = true
                                failure = await model.sendReport(description: text, email: email)
                                sending = false
                                if failure == nil {
                                    focused = false
                                    sent = true
                                }
                            }
                        }
                        .fontWeight(.bold)
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
            .onAppear {
                focused = true
                if email.isEmpty, let mail = model.session?.account.email, !mail.contains("privaterelay.appleid.com") {
                    email = mail
                }
            }
        }
    }

    private var sentView: some View {
        VStack(spacing: 14) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 56))
                .foregroundStyle(Palette.ok)
                .accessibilityHidden(true)
            Text("已送出，謝謝你的回報")
                .font(.title3.weight(.bold))
                .foregroundStyle(Palette.text)
                .multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var form: some View {
            Form {
                if let failure {
                    Section {
                        Label(failure, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(Palette.crit)
                    }
                }
                Section {
                    TextEditor(text: $text)
                        .frame(minHeight: 140)
                        .focused($focused)
                        .overlay(alignment: .topLeading) {
                            if text.isEmpty {
                                Text("發生了什麼事？例如：哪個畫面、做了什麼、看到什麼。")
                                    .foregroundStyle(Palette.muted)
                                    .padding(.top, 8)
                                    .padding(.leading, 5)
                                    .allowsHitTesting(false)
                            }
                        }
                } header: {
                    Text("問題描述")
                }
                Section {
                    TextField(text: $email, prompt: Text(verbatim: "name@example.com")) {
                        Text(verbatim: "Email")
                    }
                    .keyboardType(.emailAddress)
                    .textContentType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                } header: {
                    Text("Email（選填）")
                } footer: {
                    Text("填了的話，開發者可以回信問你細節。")
                }
                Section {
                    Text("會一起送出 App 版本、系統版本、裝置型號和 App 的診斷紀錄。不會送出帳號的登入資料、AI 帳號或對話內容。")
                        .font(.footnote)
                        .foregroundStyle(Palette.secondaryText)
                }
            }
            .scrollContentBackground(.hidden)
    }
}
