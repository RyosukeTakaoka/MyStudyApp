import AuthenticationServices
import SwiftUI

// ログイン画面。
struct LoginView: View {
    let auth: AuthStore
    /// 「サインインしないで見てみる」
    let onGuest: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Spacer()
            LogoMark().frame(width: 96, height: 96)
            Text("MyStudyApp")
                .font(.system(size: 34, weight: .bold))
                .tracking(-0.5)
                .foregroundStyle(Theme.text)
            Text("予定と実際を、1日ずつ。")
                .font(.system(size: 15))
                .foregroundStyle(Theme.secondary)
            Spacer()

            if let message = auth.errorMessage {
                Text(message).font(.system(size: 12)).foregroundStyle(Color.appRed)
            }
            if auth.isWorking {
                ProgressView("ログイン中…").frame(maxWidth: .infinity)
            }
            // Apple が用意している公式のボタン
            SignInWithAppleButton(.signIn) { request in
                auth.prepareAppleRequest(request)
            } onCompletion: { result in
                Task { await auth.handleAppleCompletion(result) }
            }
            .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
            .id(colorScheme)   // 色は、作り直さないと変わらない
            .frame(height: 50)
            .clipShape(Capsule())
            .disabled(auth.isWorking || !AppConfig.isConfigured)
            Button("サインインしないで見てみる", action: onGuest)
                .buttonStyle(OutlineButtonStyle())
        }
        .padding(16)
        .frame(maxWidth: 480)
        .frame(maxWidth: .infinity)
        .background(Theme.bg.ignoresSafeArea())
    }
}
