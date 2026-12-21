import ActivityKit
import Foundation
import UIKit

// Anki から離れた時間(離脱)を数えて、ダイナミックアイランドに出す係。
//
// 離脱とみなすとき(くわしくは AnkiAwayLog):
//   アプリを閉じる直前 2分以内に Anki のタブ(デッキ一覧・勉強画面など)を開いていて、
//   そのあとほかの予定のタイマーを始めていないとき。次の予定が始まったら、そこで離脱は終わり。
//   アプリを閉じた・戻ったの見張りは MainTabView がする(left / returned を呼ぶ)。
//
// 流れ:
//   1. Anki の勉強画面を開いたら、ライブアクティビティを用意する(アプリが前に出ている間しか始められないため)
//   2. アプリを閉じると「離脱 0:00」から数え始める(毎回 0 から)。勉強画面を開いていなければ、表示は出さずに記録だけする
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

    /// 動いている(一時停止していない)、Anki 以外の予定のタイマーを始めた時刻
    static func otherTimerStarts() -> [Date] {
        TimerWidgetKind.savedTimers()
            .filter { !$0.isPaused && !AnkiTimeRecorder.isAnki($0.title) }
            .map(\.startedAt)
    }

    /// now より後に始まる、いちばん近い予定(Anki・完了ずみ以外の、時刻のある予定)の開始時刻
    static func nextPlanStart(items: [PlanItem], now: Date) -> Date? {
        items
            .filter { $0.isBlock && !$0.done && !AnkiTimeRecorder.isAnki($0.title) }
            .compactMap { item -> Date? in
                guard let minutes = item.startMinutes else { return nil }
                return DayKey.date(dayKey: item.date, minutes: minutes)
            }
            .filter { $0 > now }
            .min()
    }

    /// 離れていた分を記録に入れる(ほかの予定のタイマーを始めていたら、その時刻まで)
    @discardableResult
    private static func closePending(now: Date = Date()) -> TimeInterval {
        let end = AnkiAwayLog.returnTime(now: now, since: log.pendingSince, timerStarts: otherTimerStarts())
        return log.markReturned(at: end)
    }

    /// 勉強画面を開いたとき
    static func screenOpened(deckName: String) {
        // 前に離れたまま終わっていた分があれば、ここで今日の記録に入れる
        closePending()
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

    /// アプリを閉じたとき(離脱とみなすときだけ MainTabView が呼ぶ)。until: 次の予定の開始時刻
    static func left(until: Date?) {
        let now = Date()
        log.markLeft(at: now, until: until)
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
        guard log.pendingSince != nil else { return 0 }
        let seconds = closePending()
        if seconds > 0 {
            NotificationCenter.default.post(name: .ankiAwayReturned, object: nil, userInfo: ["seconds": seconds])
        }
        let state = AnkiAwayActivityAttributes.ContentState(awayStart: nil, todayAwaySeconds: todaySeconds())
        for activity in Activity<AnkiAwayActivityAttributes>.activities {
            update(activity, state)
        }
        return seconds
    }

    /// 勉強画面を閉じたとき(戻る・ほかのタブへ)
    static func screenClosed() {
        closePending()
        endAll()
    }

    /// アプリが前に出たとき、勉強画面が開いていなければ、残っている表示を消す
    /// (離れている間にアプリが終了して、表示だけ残っていたとき用)
    static func cleanUpIfStudyClosed(isStudyOpen: Bool) {
        guard !isStudyOpen else { return }
        closePending()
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

extension Notification.Name {
    /// 離脱から戻ったとき(userInfo["seconds"] に離れていた秒数)。勉強画面が「おかえりなさい」を出す
    static let ankiAwayReturned = Notification.Name("ankiAwayReturned")
}
