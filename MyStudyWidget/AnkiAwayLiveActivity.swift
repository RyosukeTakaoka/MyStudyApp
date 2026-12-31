import ActivityKit
import SwiftUI
import WidgetKit

// 離脱タイマー: アプリを閉じて(予定のタイマーなしで)離れている時間を、ダイナミックアイランドとロック画面に出します。
// 大きい数字は、その日(起きる時刻から)の離脱の合計。今回の分は、長押しで広げたときとロック画面に、小さく出します。
// 数字は表示側が自動で進めるので、アプリが後ろに下がっていても動きます。
struct AnkiAwayLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: AnkiAwayActivityAttributes.self) { context in
            // ロック画面・通知センターに出る表示
            AnkiAwayLockView(state: context.state, isStale: context.isStale)
                .padding()
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(context.state.awayStart == nil ? "勉強中" : "今日の離脱",
                          systemImage: AwayStyle.icon(context.state))
                        .font(.caption.bold())
                        .foregroundStyle(AwayStyle.color(context.state))
                        .lineLimit(1)
                        .onIsland()
                }
                DynamicIslandExpandedRegion(.trailing) {
                    AwayTotalText(state: context.state, isStale: context.isStale)
                        .font(.title3.bold().monospacedDigit())
                        .foregroundStyle(AwayStyle.color(context.state))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 100)
                        .onIsland()
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(AwayStyle.placeText(context.state))
                            .font(.headline)
                            .lineLimit(1)
                        AwayCurrentLine(state: context.state, isStale: context.isStale)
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
                AwayTotalText(state: context.state, isStale: context.isStale)
                    .font(.system(size: 15, weight: .semibold).monospacedDigit())
                    .foregroundStyle(AwayStyle.color(context.state))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .multilineTextAlignment(.trailing)
                    .frame(width: AwayStyle.compactWidth(context.state, isStale: context.isStale), alignment: .trailing)
                    .onIsland()
            } minimal: {
                // ほかのアプリが音楽・動画を流していると、小さい丸だけになる。そのときも合計の数字を出す
                if context.state.awayStart == nil {
                    Image(systemName: AwayStyle.icon(context.state))
                        .foregroundStyle(AwayStyle.color(context.state))
                        .onIsland()
                } else {
                    AwayTotalText(state: context.state, isStale: context.isStale)
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                        .foregroundStyle(AwayStyle.color(context.state))
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .multilineTextAlignment(.center)
                        .frame(width: 34)
                        .onIsland()
                }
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

    /// 自動で進む時間の文字は、幅を決めないと広がってしまう。
    /// 表示のとちゅうで1時間をこえても入るように、1時間をこえそうなら「1:00:00」の幅にしておく
    static func compactWidth(_ state: AnkiAwayActivityAttributes.ContentState, isStale: Bool) -> CGFloat {
        guard let base = state.totalBase(isStale: isStale) else { return 48 }   // 「勉強中」
        return Date().timeIntervalSince(base) >= 45 * 60 ? 60 : 44
    }

    /// 「Anki・民法 で閉じました」など
    static func placeText(_ state: AnkiAwayActivityAttributes.ContentState) -> String {
        guard let place = state.place, !place.isEmpty else { return "予定のタイマーなしで閉じています" }
        return "\(place) で閉じました"
    }
}

/// 今日の離脱の合計(今までの分 + 今回の分)。アプリにいるときは「勉強中」
private struct AwayTotalText: View {
    let state: AnkiAwayActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        if let base = state.totalBase(isStale: isStale) {
            Text(base, style: .timer)
        } else {
            Text("勉強中")
        }
    }
}

/// 「今回 2:15」。アプリにいるときは「今日の離脱 12分」
private struct AwayCurrentLine: View {
    let state: AnkiAwayActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        Group {
            if let base = state.currentBase(isStale: isStale) {
                Text("今回 \(Text(base, style: .timer))")
            } else {
                Text("今日の離脱 \(NowNext.durationText(Int(state.todayAwaySeconds / 60)))")
            }
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }
}

private struct AnkiAwayLockView: View {
    let state: AnkiAwayActivityAttributes.ContentState
    let isStale: Bool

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
                Text(state.awayStart == nil ? "おかえりなさい" : "今日の離脱")
                    .font(.headline)
                Spacer()
                AwayTotalText(state: state, isStale: isStale)
                    .font(.title2.bold().monospacedDigit())
                    .foregroundStyle(AwayStyle.color(state))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 120)
            }
            AwayCurrentLine(state: state, isStale: isStale)
        }
    }
}
