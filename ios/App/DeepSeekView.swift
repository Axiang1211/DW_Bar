import SwiftUI

/// 設定 → DeepSeek: sign in with an API key, or see the balance and sign out.
struct DeepSeekView: View {
    @EnvironmentObject private var model: AppModel
    @State private var key = ""
    @State private var checking = false
    @State private var failure: String?
    @State private var confirmUnlink = false
    @FocusState private var focused: Bool

    var body: some View {
        Form {
            if model.deepSeekLinked {
                linked
            } else {
                steps
            }
        }
        .scrollContentBackground(.hidden)
        .background(Palette.page.ignoresSafeArea())
        .navigationTitle(Text(verbatim: "DeepSeek"))
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("登出 DeepSeek？", isPresented: $confirmUnlink, titleVisibility: .visible) {
            Button("登出", role: .destructive) { model.unlinkDeepSeek() }
        } message: {
            Text("API key 會從這台裝置刪除。不再使用的話，也請到 DeepSeek 網站刪掉那把 key。")
        }
    }

    @ViewBuilder
    private var linked: some View {
        Section {
            LabeledContent("API 餘額") {
                Text(verbatim: model.deepSeek?.balanceText ?? "–")
                    .fontWeight(.bold)
                    .monospacedDigit()
            }
            if let at = model.deepSeek?.updated {
                LabeledContent("更新時間") {
                    Text(verbatim: Names.ago(Date(timeIntervalSince1970: TimeInterval(at))))
                }
            }
            if let notice = model.deepSeek?.notice {
                Label(notice, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(Palette.crit)
            }
        } footer: {
            Text("餘額只顯示在這台裝置的 App 和小工具，不會上傳，其他裝置和 Apple Watch 看不到。")
        }
        Section {
            Link(destination: DeepSeekAPI.keysURL) {
                Label("管理 API key", systemImage: "arrow.up.right.square")
            }
            Button("登出 DeepSeek", role: .destructive) { confirmUnlink = true }
        }
    }

    @ViewBuilder
    private var steps: some View {
        Section {
            WidgetHelpView.Step(n: 1, text: "打開 DeepSeek 的 API key 頁面並登入。")
            Link(destination: DeepSeekAPI.keysURL) {
                Label("打開 DeepSeek 網站", systemImage: "arrow.up.right.square")
                    .fontWeight(.bold)
            }
            WidgetHelpView.Step(n: 2, text: "建立一把新的 key，名稱可以填 DW Bar，然後複製。")
            WidgetHelpView.Step(n: 3, text: "回到這裡貼上，按「登入」。")
        } header: {
            Text("怎麼登入")
        }
        Section {
            HStack(spacing: 10) {
                SecureField(text: $key, prompt: Text(verbatim: "sk-…")) {
                    Text(verbatim: "API key")
                }
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($focused)
                .submitLabel(.done)
                .onSubmit { link() }
                PasteButton(payloadType: String.self) { items in
                    let text = items.first ?? ""
                    Task { @MainActor in
                        key = text.trimmingCharacters(in: .whitespacesAndNewlines)
                        failure = nil
                    }
                }
                .labelStyle(.titleOnly)
                .buttonBorderShape(.capsule)
            }
            Button {
                link()
            } label: {
                HStack {
                    Text("登入")
                        .fontWeight(.bold)
                    if checking {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(checking || key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            if let failure {
                Label(failure, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(Palette.crit)
            }
        } header: {
            Text(verbatim: "API key")
        } footer: {
            Text("key 只存在這台裝置的鑰匙圈，只會傳給 DeepSeek 查餘額，不會傳到 DW Bar 的伺服器。拿到這把 key 的人可以花你的餘額，請不要傳給別人。")
        }
    }

    private func link() {
        guard !checking else { return }
        focused = false
        checking = true
        failure = nil
        Task {
            failure = await model.linkDeepSeek(key)
            if failure == nil { key = "" }
            checking = false
        }
    }
}
