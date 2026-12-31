#if canImport(ActivityKit)
import ActivityKit
import Foundation

// アプリを閉じた(ホーム画面に行った・画面を消した)とき、予定のタイマーが動いていなければ、
// ダイナミックアイランドとロック画面に「離脱 1:12:42」のように、その日の合計を数えて出すためのデータの形。
// (名前に Anki と付いているのは、最初は Anki の画面だけで数えていたため)
// アプリ(表示を始める側)とウィジェット(表示する側)の両方で使います。
struct AnkiAwayActivityAttributes: ActivityAttributes {
    /// 数え方。睡眠・生活の予定のあいだは止める(計算は AnkiAwayPlan.counts)
    struct Count: Codable, Hashable {
        /// from の時点での、今日の離脱の合計(秒)
        var seconds: Double
        /// そのうち、今回より前の分(秒)
        var carried: Double
        /// ここから数え上げる。nil なら止まっている
        var from: Date?
        /// ここまで数えたら止まる(睡眠・生活の予定が始まる時刻)
        var until: Date?
        /// 止まっているときの、予定の題名
        var pausedTitle: String?

        /// 今日の合計を数え上げる、もとの時刻(ここからの経過時間 = 合計)
        var totalBase: Date? { from.map { $0.addingTimeInterval(-seconds) } }
        /// 今回の分(秒。止まっているとき)
        var currentSeconds: Double { max(0, seconds - carried) }
        /// 今回の分を数え上げる、もとの時刻
        var currentBase: Date? { from.map { $0.addingTimeInterval(-currentSeconds) } }
    }

    struct ContentState: Codable, Hashable {
        /// 離れた時刻。nil ならアプリに戻っている
        var awayStart: Date?
        /// 今日(起きる時刻から)の離脱の合計(秒)。今回の分は入っていない
        var todayAwaySeconds: Double
        /// どこで閉じたか(「Anki・民法」「今日」など)
        var place: String? = nil
        /// 今の数え方
        var first: Count? = nil
        /// switchAt をすぎたあとの数え方(予定が終わって動き出す・起きる時刻で 0 に戻る)
        var second: Count? = nil
        /// 数え方を切りかえる時刻(表示の staleDate にも入れる。その時刻に iOS が描き直す)
        var switchAt: Date? = nil

        /// 今の数え方(isStale: iOS が staleDate をすぎたとしているか)。アプリに戻っていれば nil
        func count(isStale: Bool, now: Date = Date()) -> Count? {
            guard let awayStart else { return nil }
            if let second, let switchAt, isStale || now >= switchAt { return second }
            // 前の版が出した表示には first がない
            return first ?? Count(seconds: todayAwaySeconds, carried: todayAwaySeconds, from: awayStart)
        }
    }

    /// 表示の名前(表示中は変わらない。前は開いているデッキの名前だった)
    var deckName: String
}
#endif
