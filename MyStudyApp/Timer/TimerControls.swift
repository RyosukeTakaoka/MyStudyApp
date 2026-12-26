import SwiftUI

/// 「タイマーをはじめる」の青いボタン。押した場所(画面の中の位置)を渡すので、そこから青いしずくを飛ばせる
struct StartButton: View {
    var title = "タイマーをはじめる"
    var height: CGFloat = 50
    let action: (CGRect?) -> Void
    @State private var frame: CGRect?

    var body: some View {
        Button { action(frame) } label: {
            HStack(spacing: 8) {
                if height >= 50 { Image(systemName: "timer").accessibilityHidden(true) }
                Text(title)
            }
        }
        .buttonStyle(PrimaryButtonStyle(height: height))
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
    }
}

extension View {
    /// 「おわる」を押したときの選ぶ画面。いちばん下に、いつも「キャンセル」がある
    func stopDialog(isPresented: Binding<Bool>, title: String, onStop: @escaping (_ markDone: Bool) -> Void) -> some View {
        alert("「\(title)」を終わりますか?", isPresented: isPresented) {
            Button("完了にする") { onStop(true) }
            Button("記録だけして終わる") { onStop(false) }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text("「完了にする」は、予定にチェックを付けます。どちらも、ここまでの時間は記録に残ります。")
        }
    }
}

/// 「止めた理由」のチップ。今日・カレンダー・タイマーの画面で、下に出す
struct PauseReasonOverlay: View {
    let hub: TimerHub

    var body: some View {
        if let prompt = hub.pausePrompt {
            PauseReasonBar(title: prompt.title) { reason in
                UISelectionFeedbackGenerator().selectionChanged()
                hub.store.setPauseReason(sessionId: prompt.sessionId, reason: reason)
                withAnimation { hub.pausePrompt = nil }
            } onSkip: {
                withAnimation { hub.pausePrompt = nil }
            }
            .frame(maxWidth: 520)
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}
