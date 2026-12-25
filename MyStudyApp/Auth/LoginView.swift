import AuthenticationServices
import SwiftUI

// ログイン画面。
struct LoginView: View {
    let auth: AuthStore
    /// 「サインインしないで見てみる」
    let onGuest: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Spacer()
            PlanMark()
            Text("MyStudy")
                .font(.system(size: 44, weight: .black))
                .tracking(-1)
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
            .signInWithAppleButtonStyle(.white)
            .frame(height: 54)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .disabled(auth.isWorking || !AppConfig.isConfigured)
            Button("サインインしないで見てみる", action: onGuest)
                .buttonStyle(OutlineButtonStyle(height: 52))
        }
        .padding(24)
        .frame(maxWidth: 480)
        .frame(maxWidth: .infinity)
        .background(Theme.bg.ignoresSafeArea())
    }
}

/// ログイン画面のしるし: 点線の予定と、となりのぬりつぶした実際
private struct PlanMark: View {
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            column([(54, nil), (34, nil), (72, nil)])
            column([(62, .appBlue), (30, .appGreen), (76, .appYellow)]).padding(.top, 8)
        }
        .padding(.bottom, 10)
        .accessibilityHidden(true)
    }

    private func column(_ blocks: [(CGFloat, Color?)]) -> some View {
        VStack(spacing: 7) {
            ForEach(blocks.indices, id: \.self) { index in
                if let color = blocks[index].1 {
                    RoundedRectangle(cornerRadius: 10).fill(color).frame(width: 74, height: blocks[index].0)
                } else {
                    Color.clear.frame(width: 74, height: blocks[index].0).dashedBorder(radius: 10)
                }
            }
        }
    }
}
