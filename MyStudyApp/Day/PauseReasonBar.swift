import SwiftUI

/// 「止めた理由」を選ぶときに覚えておくこと(どのタイマーの記録か)
struct PausePrompt: Equatable {
    var sessionId: UUID
    var title: String
}

/// 勉強のタイマーを止めたあと、画面の下に小さく出す「止めた理由」のチップ
/// ・1タップで選ぶ。選ばなくてもよい(✕ か、何もしなければ数秒で消える)
/// ・あとで「どんな理由で止まることが多いか」を見るためだけに使う
struct PauseReasonBar: View {
    let title: String
    let onPick: (PauseReason) -> Void
    let onSkip: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("止めた理由は?(選ばなくてOK)")
                    .font(.caption.weight(.semibold))
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                Button {
                    onSkip()
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.semibold))
                        .padding(4)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel("選ばずに閉じる")
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(PauseReason.allCases, id: \.self) { reason in
                        Button {
                            onPick(reason)
                        } label: {
                            Label(reason.rawValue, systemImage: reason.systemImage)
                                .font(.footnote)
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(Capsule().fill(Color.accentColor.opacity(0.15)))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
    }
}
