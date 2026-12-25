import SwiftUI

/// 「今日」のいちばん上: 今日が終わる時刻と、目標とのちがい
struct DayHero: View {
    let store: DayStore
    let timer: StudyTimer
    /// 「今日のまとめ」を開く
    let onOpenSummary: () -> Void
    /// 終わる時刻の設定を開く
    let onOpenGoal: () -> Void

    var body: some View {
        TimelineView(.everyMinute) { context in
            let pace = store.pace(timer: timer, now: context.date)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(caption(pace))
                    Spacer()
                    // 勉強した時間 / 目標
                    Text("\(ClockText.hours(store.studiedMinutes(timer: timer, now: context.date))) / \(ClockText.hours(store.targetMinutes))")
                        .monospacedDigit()
                        .accessibilityLabel("勉強した時間 \(NowNext.durationText(store.studiedMinutes(timer: timer, now: context.date)))、目標 \(NowNext.durationText(store.targetMinutes))")
                }
                .font(.system(size: 13))
                .foregroundStyle(Theme.secondary)

                if let end = pace.projectedEnd {
                    Button(action: onOpenGoal) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(ClockText.text(end))
                                .font(.system(size: 60, weight: .heavy))
                                .tracking(-2)
                                .monospacedDigit()
                                .foregroundStyle(Theme.text)
                                .minimumScaleFactor(0.6)
                                .lineLimit(1)
                            if let late = pace.lateMinutes {
                                Pill(text: ClockText.lateText(late), color: late <= 0 ? .appGreen : (late <= 15 ? .appYellow : .appRed))
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("押すと、終わりの目標を変えられます")
                    if pace.missedCount > 0 {
                        Text("時間がすぎた予定が\(pace.missedCount)つあります。この時刻には入れていません。").note()
                    }
                } else if pace.isFinished {
                    Text("今日の予定は、\nここまでです。").headline()
                    Button("今日のまとめを見る", action: onOpenSummary)
                        .buttonStyle(PrimaryButtonStyle())
                } else {
                    Text("今日の予定は\nまだありません").headline()
                }
            }
        }
    }

    private func caption(_ pace: DayPace) -> String {
        pace.projectedEnd == nil ? DayKey.displayText(store.selectedDate) : "今日が終わる時刻"
    }
}
