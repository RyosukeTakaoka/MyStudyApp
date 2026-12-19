import ActivityKit
import Foundation
import UIKit

// Anki の勉強画面から離れた時間(離脱)を数えて、ダイナミックアイランドに出す係。
//
// 流れ:
//   1. Anki の勉強画面を開いたら、ライブアクティビティを用意する(アプリが前に出ている間しか始められないため)
//   2. ホーム画面に行く・画面を閉じると「離脱 0:00」から数え始める(毎回 0 から)
//   3. 戻ってきたら、離れていた時間を今日の「離脱」に足して、表示を「Anki 中」に戻す
//   4. 勉強画面を閉じたら、表示を消す
@MainActor
enum AnkiAwayActivityController {
    /// ほかのタイマーの表示(動いているとき 100)より大きくして、ダイナミックアイランドにはこちらを先に出す
    private static let relevance: Double = 1000

    private static var log: AnkiAwayLog { AnkiAwayLog() }

    private static func todaySeconds(now: Date = Date()) -> Double {
        log.totalSeconds(on: DayKey.today(now: now))
    }

    /// 勉強画面を開いたとき
    static func screenOpened(deckName: String) {
        // 前に離れたまま終わっていた分があれば、ここで今日の記録に入れる
        log.markReturned(at: Date())
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let state = AnkiAwayActivityAttributes.ContentState(awayStart: nil, todayAwaySeconds: todaySeconds())
        if let current = Activity<AnkiAwayActivityAttributes>.activities.first,
           current.attributes.deckName == deckName {
            update(current, state)
            // 同じデッキの表示が2つ以上あれば、残りは消す
            for extra in Activity<AnkiAwayActivityAttributes>.activities.dropFirst() {
                Task { await extra.end(nil, dismissalPolicy: .immediate) }
            }
            return
        }
        endAll()
        do {
            _ = try Activity.request(
                attributes: AnkiAwayActivityAttributes(deckName: deckName),
                content: ActivityContent(state: state, staleDate: nil, relevanceScore: relevance),
                pushType: nil
            )
        } catch {
            print("離脱タイマーの表示を始められませんでした: \(error)")
        }
    }

    /// 勉強画面を開いたまま、ホーム画面に行った・画面を閉じたとき
    static func left() {
        let now = Date()
        log.markLeft(at: now)
        let state = AnkiAwayActivityAttributes.ContentState(
            awayStart: log.pendingSince ?? now,
            todayAwaySeconds: todaySeconds(now: now)
        )
        // アプリが後ろに下がっても、表示を直し終わるまで少しだけ動かしてもらう
        let task = UIApplication.shared.beginBackgroundTask(withName: "anki-away")
        Task {
            for activity in Activity<AnkiAwayActivityAttributes>.activities {
                await activity.update(ActivityContent(state: state, staleDate: nil, relevanceScore: relevance))
            }
            if task != .invalid { UIApplication.shared.endBackgroundTask(task) }
        }
    }

    /// 勉強画面に戻ってきたとき。今回離れていた秒数を返す(数えなかったら 0)
    @discardableResult
    static func returned() -> TimeInterval {
        let seconds = log.markReturned(at: Date())
        let state = AnkiAwayActivityAttributes.ContentState(awayStart: nil, todayAwaySeconds: todaySeconds())
        for activity in Activity<AnkiAwayActivityAttributes>.activities {
            update(activity, state)
        }
        return seconds
    }

    /// 勉強画面を閉じたとき(戻る・ほかのタブへ)
    static func screenClosed() {
        log.markReturned(at: Date())
        endAll()
    }

    /// アプリが前に出たとき、勉強画面が開いていなければ、残っている表示を消す
    /// (離れている間にアプリが終了して、表示だけ残っていたとき用)
    static func cleanUpIfStudyClosed(isStudyOpen: Bool) {
        guard !isStudyOpen else { return }
        log.markReturned(at: Date())
        endAll()
    }

    /// 表示を全部消す(ログアウトのときも使う)
    static func endAll() {
        for activity in Activity<AnkiAwayActivityAttributes>.activities {
            Task { await activity.end(nil, dismissalPolicy: .immediate) }
        }
    }

    private static func update(_ activity: Activity<AnkiAwayActivityAttributes>, _ state: AnkiAwayActivityAttributes.ContentState) {
        Task {
            await activity.update(ActivityContent(state: state, staleDate: nil, relevanceScore: relevance))
        }
    }
}
