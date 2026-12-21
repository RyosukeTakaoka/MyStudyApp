import ActivityKit
import Foundation
import UIKit

// アプリから離れた時間(離脱)を数えて、ダイナミックアイランドとロック画面に出す係。
//
// 離脱とみなすとき(くわしくは AnkiAwayLog):
//   アプリを閉じた(ホーム画面に行った・画面を消した)とき、予定のタイマーが1つも動いていなければ離脱。
//   アプリに戻るまで数える(離れているあいだに予定のタイマーを始めたら、そこまで)。
//   アプリを閉じた・戻ったの見張りは MainTabView がする(prepare / left / returned を呼ぶ)。
//
// 流れ:
//   1. アプリが前に出ていて、タイマーが動いていないあいだ、ライブアクティビティを用意しておく
//      (iOS の決まりで、アプリが前に出ている間しか始められないため。前に出ているあいだは、
//       自分のアプリの表示はダイナミックアイランドに出ないので、じゃまにならない)
//   2. アプリを閉じると「離脱 0:00」から数え始める(毎回 0 から)
//   3. 戻ってきたら、離れていた時間を今日の「離脱」に足して、表示を「勉強中」に戻す
//   4. タイマーが動いているときは、表示を消す(タイマーの表示を出すため)
@MainActor
enum AnkiAwayActivityController {
    /// ほかのタイマーの表示(動いているとき 100)より大きくして、ダイナミックアイランドにはこちらを先に出す
    private static let relevance: Double = 1000
    /// 表示の名前(ActivityAttributes の deckName。表示中は変わらない)
    private static let activityName = "MyStudyApp"

    private static var log: AnkiAwayLog { AnkiAwayLog() }

    private static func todaySeconds(now: Date = Date()) -> Double {
        log.totalSeconds(on: DayKey.today(now: now))
    }

    /// 動いている(一時停止していない)予定のタイマーを始めた時刻
    static func runningTimerStarts() -> [Date] {
        TimerWidgetKind.savedTimers()
            .filter { !$0.isPaused }
            .map(\.startedAt)
    }

    /// 離れていた分を記録に入れる(離れているあいだにタイマーを始めていたら、その時刻まで)
    @discardableResult
    private static func closePending(now: Date = Date()) -> TimeInterval {
        let end = AnkiAwayLog.returnTime(now: now, since: log.pendingSince, timerStarts: runningTimerStarts())
        return log.markReturned(at: end)
    }

    /// アプリが前に出ているあいだに呼ぶ: タイマーが動いていなければ表示を用意し、動いていれば消す
    static func prepare() {
        guard runningTimerStarts().isEmpty else {
            endAll()
            return
        }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let state = AnkiAwayActivityAttributes.ContentState(awayStart: nil, todayAwaySeconds: todaySeconds())
        let activities = Activity<AnkiAwayActivityAttributes>.activities
        if let current = activities.first {
            update(current, state)
            // 2つ以上あれば、残りは消す
            for extra in activities.dropFirst() {
                Task { await extra.end(nil, dismissalPolicy: .immediate) }
            }
            return
        }
        do {
            _ = try Activity.request(
                attributes: AnkiAwayActivityAttributes(deckName: activityName),
                content: ActivityContent(state: state, staleDate: nil, relevanceScore: relevance),
                pushType: nil
            )
        } catch {
            print("離脱タイマーの表示を始められませんでした: \(error)")
        }
    }

    /// アプリを閉じたとき。タイマーが動いていなければ離脱として数え始める。
    /// place: どこで閉じたか(「Anki・民法」「今日」など。表示に出す)
    static func left(place: String?) {
        let now = Date()
        let task = UIApplication.shared.beginBackgroundTask(withName: "app-away")
        guard runningTimerStarts().isEmpty else {
            // 予定のタイマーが動いている: 離脱ではない。タイマーの表示を出すため、こちらは消す
            Task {
                for activity in Activity<AnkiAwayActivityAttributes>.activities {
                    await activity.end(nil, dismissalPolicy: .immediate)
                }
                if task != .invalid { UIApplication.shared.endBackgroundTask(task) }
            }
            return
        }
        log.markLeft(at: now)
        let state = AnkiAwayActivityAttributes.ContentState(
            awayStart: log.pendingSince ?? now,
            todayAwaySeconds: todaySeconds(now: now),
            place: place
        )
        // アプリが後ろに下がっても、表示を直し終わるまで少しだけ動かしてもらう
        Task {
            for activity in Activity<AnkiAwayActivityAttributes>.activities {
                await activity.update(ActivityContent(state: state, staleDate: nil, relevanceScore: relevance))
            }
            if task != .invalid { UIApplication.shared.endBackgroundTask(task) }
        }
    }

    /// アプリに戻ってきたとき。今回離れていた秒数を返す(数えなかったら 0)
    @discardableResult
    static func returned() -> TimeInterval {
        guard log.pendingSince != nil else { return 0 }
        let seconds = closePending()
        if seconds > 0 {
            NotificationCenter.default.post(name: .ankiAwayReturned, object: nil, userInfo: ["seconds": seconds])
        }
        return seconds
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
