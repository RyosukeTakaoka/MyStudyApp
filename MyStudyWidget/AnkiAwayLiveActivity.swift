import ActivityKit
import SwiftUI
import WidgetKit

// 離脱タイマー: アプリを閉じて(予定のタイマーなしで)離れている時間を、ダイナミックアイランドとロック画面に出します。
// 数字は表示側が自動で進めるので、アプリが後ろに下がっていても動きます。
struct AnkiAwayLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: AnkiAwayActivityAttributes.self) { context in
            // ロック画面・通知センターに出る表示
            AnkiAwayLockView(state: context.state)
                .padding()
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(context.state.awayStart == nil ? "勉強中" : "離脱",
                          systemImage: AwayStyle.icon(context.state))
                        .font(.caption.bold())
                        .foregroundStyle(AwayStyle.color(context.state))
                        .lineLimit(1)
                        .onIsland()
                }
                DynamicIslandExpandedRegion(.trailing) {
                    AwayElapsedText(state: context.state)
                        .font(.title3.bold().monospacedDigit())
                        .foregroundStyle(AwayStyle.color(context.state))
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 90)
                        .onIsland()
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(AwayStyle.placeText(context.state))
                            .font(.headline)
                            .lineLimit(1)
                        AwayTodayLine(state: context.state)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onIsland()
                }
            } compactLeading: {
                // タイマーとまちがえないように、ことばでも書く
                HStack(spacing: 3) {
                    Image(systemName: AwayStyle.icon(context.state)).font(.system(size: 12))
                    if context.state.awayStart != nil { Text("離脱").font(.system(size: 13, weight: .semibold)) }
                }
                .foregroundStyle(AwayStyle.color(context.state))
                .onIsland()
            } compactTrailing: {
                AwayElapsedText(state: context.state)
                    .monospacedDigit()
                    .foregroundStyle(AwayStyle.color(context.state))
                    .frame(maxWidth: 56)
                    .onIsland()
            } minimal: {
                Image(systemName: AwayStyle.icon(context.state))
                    .foregroundStyle(AwayStyle.color(context.state))
                    .onIsland()
            }
        }
    }
}

private enum AwayStyle {
    static func color(_ state: AnkiAwayActivityAttributes.ContentState) -> Color {
        state.awayStart == nil ? .appDone : .appNow
    }

    static func icon(_ state: AnkiAwayActivityAttributes.ContentState) -> String {
        state.awayStart == nil ? "book.fill" : "figure.walk.departure"
    }

    /// 「Anki・民法 で閉じました」など
    static func placeText(_ state: AnkiAwayActivityAttributes.ContentState) -> String {
        guard let place = state.place, !place.isEmpty else { return "予定のタイマーなしで閉じています" }
        return "\(place) で閉じました"
    }
}

/// 離れてからの時間(毎回 0:00 から)。アプリにいるときは「勉強中」
private struct AwayElapsedText: View {
    let state: AnkiAwayActivityAttributes.ContentState

    var body: some View {
        if let start = state.awayStart {
            // 上限を決めておく必要があるので、長めに 12時間にしている
            Text(timerInterval: start...start.addingTimeInterval(12 * 3600), countsDown: false)
        } else {
            Text("勉強中")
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
    let state: AnkiAwayActivityAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(state.awayStart == nil ? "勉強中" : "アプリから離れています",
                      systemImage: AwayStyle.icon(state))
                    .font(.caption.bold())
                    .foregroundStyle(AwayStyle.color(state))
                Spacer()
                Text(state.place ?? "")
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
