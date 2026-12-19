#if canImport(ActivityKit)
import ActivityKit
import Foundation

// Anki の勉強画面から離れた(ホーム画面に行った・画面を閉じた)ときに、
// ダイナミックアイランドとロック画面に「離脱 0:42」のように数えて出すためのデータの形。
// アプリ(表示を始める側)とウィジェット(表示する側)の両方で使います。
struct AnkiAwayActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// 離れた時刻。nil なら Anki の画面に戻っている(勉強中)
        var awayStart: Date?
        /// 今日の離脱の合計(秒)。今回の分は入っていない
        var todayAwaySeconds: Double
    }

    /// 開いているデッキの名前(表示中は変わらない)
    var deckName: String
}
#endif
