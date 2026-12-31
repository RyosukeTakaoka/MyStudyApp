import ActivityKit
import SwiftUI
import WidgetKit

// 離脱タイマー: アプリを閉じて(予定のタイマーなしで)離れている時間を、ダイナミックアイランドとロック画面に出します。
// 睡眠・生活の予定のあいだは、数字を止めます(どこで止めるかは、アプリが先に決めて渡します)。
// ダイナミックアイランドは、左が今の離脱、右がその日(起きる時刻から)の離脱の合計です。
// ロック画面は、大きい数字が今日の合計、小さい数字が今回の分です。
// 数字は表示側が自動で進めるので、アプリが後ろに下がっていても動きます。
struct AnkiAwayLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: AnkiAwayActivityAttributes.self) { context in
            // ロック画面・通知センターに出る表示
            AnkiAwayLockView(state: context.state, isStale: context.isStale)
                .padding()
        } dynamicIsland: { context in
            DynamicIsland {
                // 閉じているときと同じ並び: 左 = 今の離脱、右 = 今日の合計
                DynamicIslandExpandedRegion(.leading) {
                    if context.state.awayStart == nil {
                        Label("勉強中", systemImage: AwayStyle.icon(context.state, isStale: context.isStale))
                            .font(.caption.bold())
                            .foregroundStyle(AwayStyle.color(context.state))
                            .lineLimit(1)
                            .onIsland()
                    } else {
                        AwayExpandedNumber(title: "今の離脱", state: context.state, isStale: context.isStale, isTotal: false)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if context.state.awayStart != nil {
                        AwayExpandedNumber(title: "今日の合計", state: context.state, isStale: context.isStale, isTotal: true)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(AwayStyle.placeText(context.state))
                            .font(.headline)
                            .lineLimit(1)
                        // 今の離脱は左上に出しているので、ここは止めているわけ・今日の合計だけ
                        if context.state.awayStart == nil || AwayStyle.isPaused(context.state, isStale: context.isStale) {
                            AwayCurrentLine(state: context.state, isStale: context.isStale)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onIsland()
                }
            } compactLeading: {
                // 左 = 今の離脱(12/31 本人の希望)。どちらの数字かわかるように、小さい見出しをつける
                if context.state.awayStart == nil {
                    Image(systemName: AwayStyle.icon(context.state, isStale: context.isStale))
                        .font(.system(size: 12))
                        .foregroundStyle(AwayStyle.color(context.state))
                        .onIsland()
                } else {
                    AwayCompactNumber(title: AwayStyle.isPaused(context.state, isStale: context.isStale) ? "予定の時間" : "今の離脱",
                                      state: context.state, isStale: context.isStale, isTotal: false)
                }
            } compactTrailing: {
                // 右 = 今日の合計
                if context.state.awayStart == nil {
                    Text("勉強中")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(AwayStyle.color(context.state))
                        .onIsland()
                } else {
                    AwayCompactNumber(title: "今日の合計", state: context.state, isStale: context.isStale, isTotal: true)
                }
            } minimal: {
                // ほかのアプリが音楽・動画を流していると、小さい丸だけになる。そのときも合計の数字を出す
                if context.state.awayStart == nil {
                    Image(systemName: AwayStyle.icon(context.state, isStale: context.isStale))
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

    static func icon(_ state: AnkiAwayActivityAttributes.ContentState, isStale: Bool) -> String {
        guard let count = state.count(isStale: isStale) else { return "book.fill" }
        // 睡眠・生活の予定で止めているあいだは、一時停止の印
        return count.pausedTitle == nil ? "figure.walk.departure" : "pause.fill"
    }

    /// 睡眠・生活の予定で、数字を止めているか
    static func isPaused(_ state: AnkiAwayActivityAttributes.ContentState, isStale: Bool) -> Bool {
        state.count(isStale: isStale)?.pausedTitle != nil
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
        if let count = state.count(isStale: isStale) {
            AwayTimerText(base: count.totalBase, until: count.until, seconds: count.seconds)
        } else {
            Text("勉強中")
        }
    }
}

/// 今の離脱(今回の分)。睡眠・生活の予定のあいだは止まる
private struct AwayCurrentText: View {
    let state: AnkiAwayActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        if let count = state.count(isStale: isStale) {
            AwayTimerText(base: count.currentBase, until: count.until, seconds: count.currentSeconds)
        }
    }
}

/// ダイナミックアイランドの片側: 小さい見出しと数字。
/// 自動で進む時間の文字は、幅を決めないと広がってしまう。閉じているあいだに1時間をこえても入るように、
/// はじめから「1:00:00」が入る幅にしておく(小さい iPhone の片側の幅 52 に合わせる)
private struct AwayCompactNumber: View {
    let title: String
    let state: AnkiAwayActivityAttributes.ContentState
    let isStale: Bool
    /// true = 今日の合計 / false = 今の離脱
    let isTotal: Bool

    var body: some View {
        VStack(spacing: -1) {
            Text(title).font(.system(size: 8, weight: .semibold)).opacity(0.85)
            Group {
                if isTotal { AwayTotalText(state: state, isStale: isStale) } else { AwayCurrentText(state: state, isStale: isStale) }
            }
            .font(.system(size: 13, weight: .semibold).monospacedDigit())
            .minimumScaleFactor(0.7)
            .multilineTextAlignment(.center)
        }
        .lineLimit(1)
        .foregroundStyle(AwayStyle.color(state))
        .frame(width: 52)
        .onIsland()
    }
}

/// 長押しで広げたときの、見出しと大きい数字
private struct AwayExpandedNumber: View {
    let title: String
    let state: AnkiAwayActivityAttributes.ContentState
    let isStale: Bool
    let isTotal: Bool

    var body: some View {
        VStack(alignment: isTotal ? .trailing : .leading, spacing: 0) {
            Text(title).font(.caption.bold())
            Group {
                if isTotal { AwayTotalText(state: state, isStale: isStale) } else { AwayCurrentText(state: state, isStale: isStale) }
            }
            .font(.title3.bold().monospacedDigit())
            .minimumScaleFactor(0.7)
            .multilineTextAlignment(isTotal ? .trailing : .leading)
        }
        .lineLimit(1)
        .foregroundStyle(AwayStyle.color(state))
        .frame(maxWidth: 100, alignment: isTotal ? .trailing : .leading)
        .onIsland()
    }
}

/// 自動で進む時間。until があれば、そこで止まる。base がなければ、止まった数字を出す
private struct AwayTimerText: View {
    let base: Date?
    let until: Date?
    let seconds: Double

    var body: some View { Self.text(base: base, until: until, seconds: seconds) }

    static func text(base: Date?, until: Date?, seconds: Double) -> Text {
        guard let base else {
            let total = Int(seconds)
            let (h, m, s) = (total / 3600, total / 60 % 60, total % 60)
            return Text(verbatim: h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s))
        }
        if let until, until > base { return Text(timerInterval: base...until, countsDown: false) }
        return Text(base, style: .timer)
    }
}

/// 「今回 2:15」。アプリにいるときは「今日の離脱 12分」、予定のあいだは「昼ごはん の時間なので止めています」
private struct AwayCurrentLine: View {
    let state: AnkiAwayActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        Group {
            if let count = state.count(isStale: isStale) {
                if let title = count.pausedTitle {
                    Text("「\(title)」の時間なので止めています")
                } else {
                    Text("今回 \(AwayTimerText.text(base: count.currentBase, until: count.until, seconds: count.currentSeconds))")
                }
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
                      systemImage: AwayStyle.icon(state, isStale: isStale))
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
