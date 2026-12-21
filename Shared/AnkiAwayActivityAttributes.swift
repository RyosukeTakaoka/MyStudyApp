#if canImport(ActivityKit)
import ActivityKit
import Foundation

// アプリを閉じた(ホーム画面に行った・画面を消した)とき、予定のタイマーが動いていなければ、
// ダイナミックアイランドとロック画面に「離脱 0:42」のように数えて出すためのデータの形。
// (名前に Anki と付いているのは、最初は Anki の画面だけで数えていたため)
// アプリ(表示を始める側)とウィジェット(表示する側)の両方で使います。
struct AnkiAwayActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// 離れた時刻。nil ならアプリに戻っている
        var awayStart: Date?
        /// 今日の離脱の合計(秒)。今回の分は入っていない
        var todayAwaySeconds: Double
        /// どこで閉じたか(「Anki・民法」「今日」など)
        var place: String? = nil
    }

    /// 表示の名前(表示中は変わらない。前は開いているデッキの名前だった)
    var deckName: String
}
#endif
