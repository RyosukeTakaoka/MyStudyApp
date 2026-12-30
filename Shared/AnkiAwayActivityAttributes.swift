#if canImport(ActivityKit)
import ActivityKit
import Foundation

// アプリを閉じた(ホーム画面に行った・画面を消した)とき、予定のタイマーが動いていなければ、
// ダイナミックアイランドとロック画面に「離脱 1:12:42」のように、その日の合計を数えて出すためのデータの形。
// (名前に Anki と付いているのは、最初は Anki の画面だけで数えていたため)
// アプリ(表示を始める側)とウィジェット(表示する側)の両方で使います。
struct AnkiAwayActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// 離れた時刻。nil ならアプリに戻っている
        var awayStart: Date?
        /// 今日(起きる時刻から)の離脱の合計(秒)。今回の分は入っていない
        var todayAwaySeconds: Double
        /// どこで閉じたか(「Anki・民法」「今日」など)
        var place: String? = nil
        /// 今日の合計を 0 に戻す時刻(次の日の起きる時刻)
        var resetAt: Date? = nil

        /// 0 に戻す時刻をすぎたか(isStale: 表示が「古い」とされたか。staleDate に resetAt を入れてある)
        private func isNewDay(isStale: Bool, now: Date) -> Bool {
            guard let resetAt else { return false }
            return isStale || now >= resetAt
        }

        /// 今日の合計を数え上げる、もとの時刻(ここからの経過時間 = 今日の合計 + 今回の分)
        func totalBase(isStale: Bool, now: Date = Date()) -> Date? {
            guard let awayStart else { return nil }
            if isNewDay(isStale: isStale, now: now), let resetAt { return max(awayStart, resetAt) }
            return awayStart.addingTimeInterval(-todayAwaySeconds)
        }

        /// 今回の分を数え上げる、もとの時刻
        func currentBase(isStale: Bool, now: Date = Date()) -> Date? {
            guard let awayStart else { return nil }
            if isNewDay(isStale: isStale, now: now), let resetAt { return max(awayStart, resetAt) }
            return awayStart
        }
    }

    /// 表示の名前(表示中は変わらない。前は開いているデッキの名前だった)
    var deckName: String
}
#endif
