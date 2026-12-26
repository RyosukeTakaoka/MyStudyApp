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

/// 動いているタイマーのボタン。上に大きな「一時停止 / 再開」、下に「完了」(予定にチェックを付ける)と「記録して終了」。
/// 押すと、確かめの画面を出さずにすぐ終わる(どちらも、ここまでの時間は記録に残る)
struct TimerActionButtons: View {
    let isPaused: Bool
    var height: CGFloat = 50
    let onTogglePause: () -> Void
    let onStop: (_ markDone: Bool) -> Void

    var body: some View {
        VStack(spacing: 10) {
            Button(action: onTogglePause) { label(isPaused ? "再開" : "一時停止", isPaused ? "play.fill" : "pause.fill") }
                .buttonStyle(PrimaryButtonStyle(height: height))
            HStack(spacing: 10) {
                Button { onStop(true) } label: { label("完了", "checkmark") }
                Button { onStop(false) } label: { label("記録して終了", "stop.fill") }
            }
            .buttonStyle(OutlineButtonStyle(height: height))
        }
    }

    private func label(_ title: String, _ icon: String) -> some View {
        Label(title, systemImage: icon).labelStyle(TightLabelStyle())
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
