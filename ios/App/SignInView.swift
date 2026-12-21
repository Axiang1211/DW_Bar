import AuthenticationServices
import SwiftUI

/// 一個帳號，看所有裝置: Sign in with Apple, Google, or the demo.
struct SignInView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                VStack(spacing: 22) {
                    LogoPlate(size: 112)
                        .shadow(color: Palette.purple.opacity(0.25), radius: 14, x: 0, y: 8)
                    VStack(spacing: 10) {
                        Text("一個帳號，看所有裝置")
                            .font(.title.weight(.black))
                            .foregroundStyle(Palette.heading)
                            .multilineTextAlignment(.center)
                        Text("在電腦和手機登入同一個帳號，就能看到每台電腦的 AI 用量和藍牙裝置電量。")
                            .font(.body)
                            .foregroundStyle(Palette.secondaryText)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.top, 56)

                Spacer(minLength: 48)

                VStack(spacing: 14) {
                    SignInWithAppleButton(.signIn) { request in
                        // Only the email: the account is keyed by it. No name is asked for.
                        request.requestedScopes = [.email]
                    } onCompletion: { result in
                        var token: String?
                        var code: String?
                        switch result {
                        case .success(let auth):
                            if let cred = auth.credential as? ASAuthorizationAppleIDCredential {
                                token = cred.identityToken.flatMap { String(data: $0, encoding: .utf8) }
                                code = cred.authorizationCode.flatMap { String(data: $0, encoding: .utf8) }
                            }
                        case .failure(let error):
                            if !AppModel.isCancel(error) {
                                AppLog.write("[auth] apple: \((error as NSError).domain) \((error as NSError).code)")
                                model.notice = String(localized: "登入失敗，請再試一次")
                            }
                            return
                        }
                        let t = token, c = code
                        Task { await model.signInWithApple(identityToken: t, authorizationCode: c) }
                    }
                    .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
                    .frame(height: 54)
                    .clipShape(Capsule())
                    .id(colorScheme) // the style is read once; redraw it when the theme changes

                    Button {
                        Task { await model.signInWithGoogle(webAuthenticationSession) }
                    } label: {
                        HStack(spacing: 10) {
                            Text(verbatim: "G")
                                .font(.system(.title3, design: .rounded).weight(.black))
                                .accessibilityHidden(true)
                            Text("使用 Google 登入")
                                .font(.headline)
                        }
                        .foregroundStyle(Palette.text)
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .background(Capsule().fill(Palette.raised))
                        .overlay(Capsule().stroke(Palette.outline, lineWidth: 1.5))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)

                    Button {
                        model.startDemo()
                    } label: {
                        Text("先看示範")
                            .font(.headline)
                            .foregroundStyle(Palette.accentText)
                            .padding(.vertical, 10)
                            .padding(.horizontal, 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(Text("用範例資料看看 DW Bar，隨時可以結束示範"))
                }
                .disabled(model.busy)
                .overlay {
                    if model.busy { ProgressView().controlSize(.large) }
                }

                VStack(spacing: 8) {
                    Text("只同步用量百分比、重置時間和電量。不會上傳 AI 帳號的密碼、登入資料或對話內容。")
                        .font(.footnote)
                        .foregroundStyle(Palette.muted)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    Link("隱私權政策", destination: AppConfig.privacyURL)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Palette.accentText)
                }
                .padding(.top, 28)
                .padding(.bottom, 24)
            }
            .frame(maxWidth: 480)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(Palette.page.ignoresSafeArea())
    }
}
