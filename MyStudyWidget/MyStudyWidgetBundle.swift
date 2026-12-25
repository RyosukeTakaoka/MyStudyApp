import SwiftUI
import WidgetKit

// ウィジェット拡張の入口。ここに並べたものが「ウィジェットを追加」の一覧に出ます。
@main
struct MyStudyWidgetBundle: WidgetBundle {
    var body: some Widget {
        DayEndWidget()       // 今日の終わり(このままなら何時に終わるか)
        NowWidget()          // いまの予定と、のこりの時間
        WeekPaceWidget()     // 今週の予定と実際の棒グラフ
        TodayWidget()        // ホーム画面・ロック画面のウィジェット
        TimerWidget()        // 勉強タイマー(一時停止・完了・終了のボタンつき)
        WeekWidget()         // 今週の計画(箱の進み具合)
        StudyLiveActivity()  // ライブアクティビティ(タイマー中の表示)
        AnkiAwayLiveActivity()  // 離脱タイマー(Anki の画面から離れている時間)
    }
}
