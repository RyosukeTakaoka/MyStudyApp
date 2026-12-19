import ActivityKit
import SwiftUI
import WidgetKit

// 離脱タイマー: Anki の勉強画面から離れている時間を、ダイナミックアイランドとロック画面に出します。
// 数字は表示側が自動で進めるので、アプリが後ろに下がっていても動きます。
struct AnkiAwayLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: AnkiAwayActivityAttributes.self) { context in
            // ロック画面・通知センターに出る表示
            AnkiAwayLockView(deckName: context.attributes.deckName, state: context.state)
                .padding()
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(context.state.awayStart == nil ? "Anki 中" : "離脱",
                          systemImage: context.state.awayStart == nil ? "rectangle.stack.fill" : "figure.walk.departure")
                        .font(.caption.bold())
                        .foregroundStyle(AwayStyle.color(context.state))
                        .lineLimit(1)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    AwayElapsedText(state: context.state)
                        .font(.title3.bold().monospacedDigit())
                        .foregroundStyle(AwayStyle.color(context.state))
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 90)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(context.attributes.deckName)
                            .font(.headline)
                            .lineLimit(1)
                        AwayTodayLine(state: context.state)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } compactLeading: {
                Image(systemName: context.state.awayStart == nil ? "rectangle.stack.fill" : "figure.walk.departure")
                    .foregroundStyle(AwayStyle.color(context.state))
            } compactTrailing: {
                AwayElapsedText(state: context.state)
                    .monospacedDigit()
                    .foregroundStyle(AwayStyle.color(context.state))
                    .frame(maxWidth: 56)
            } minimal: {
                Image(systemName: context.state.awayStart == nil ? "rectangle.stack.fill" : "figure.walk.departure")
                    .foregroundStyle(AwayStyle.color(context.state))
            }
        }
    }
}

private enum AwayStyle {
    static func color(_ state: AnkiAwayActivityAttributes.ContentState) -> Color {
        state.awayStart == nil ? .green : .orange
    }
}

/// 離れてからの時間(毎回 0:00 から)。Anki の画面にいるときは「Anki」
private struct AwayElapsedText: View {
    let state: AnkiAwayActivityAttributes.ContentState

    var body: some View {
        if let start = state.awayStart {
            // 上限を決めておく必要があるので、長めに 12時間にしている
            Text(timerInterval: start...start.addingTimeInterval(12 * 3600), countsDown: false)
        } else {
            Text("Anki")
        }
    }
}

/// 「今日の離脱 12分」
private struct AwayTodayLine: View {
    let state: AnkiAwayActivityAttributes.ContentState

    var body: some View {
        Text("今日の離脱 \(NowNext.durationText(Int(state.todayAwaySeconds / 60)))(今回の分は戻ったときに足します)")
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }
}

private struct AnkiAwayLockView: View {
    let deckName: String
    let state: AnkiAwayActivityAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(state.awayStart == nil ? "Anki で勉強中" : "Anki から離れています",
                      systemImage: state.awayStart == nil ? "rectangle.stack.fill" : "figure.walk.departure")
                    .font(.caption.bold())
                    .foregroundStyle(AwayStyle.color(state))
                Spacer()
                Text(deckName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            HStack(alignment: .firstTextBaseline) {
                Text(state.awayStart == nil ? "おかえりなさい" : "離脱")
                    .font(.headline)
                Spacer()
                AwayElapsedText(state: state)
                    .font(.title2.bold().monospacedDigit())
                    .foregroundStyle(AwayStyle.color(state))
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 110)
            }
            AwayTodayLine(state: state)
        }
    }
}
