import ActivityKit
import Foundation

// ライブアクティビティ(ロック画面とダイナミックアイランドの表示)を出したり消したりする係。
// 経過時間は表示側が自動で数えるので、始めたあとに更新する必要はありません。
@MainActor
enum LiveActivityController {
    /// 表示を始める(タイマーごとに1つ。同じ予定の表示があれば、出し直す)
    static func start(_ timer: RunningTimer, nextTitle: String?, nextStart: Date?,
                      plannedMinutes: Int? = nil, dayEnd: Date? = nil, lateMinutes: Int? = nil) {
        // 設定アプリでライブアクティビティがオフになっていたら何もしない
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        end(itemId: timer.itemId)

        let attributes = StudyActivityAttributes(itemId: timer.itemId.uuidString)
        let state = StudyActivityAttributes.ContentState(
            title: timer.title,
            subject: timer.subject,
            startedAt: timer.displayStart,
            pausedElapsed: timer.isPaused ? timer.priorSeconds + timer.accumulatedSeconds : nil,
            plannedEnd: timer.plannedEnd,
            nextTitle: nextTitle,
            nextStart: nextStart,
            plannedMinutes: plannedMinutes,
            finishAt: plannedMinutes.map { finish(timer, plannedMinutes: $0) },
            dayEndAt: dayEnd,
            lateMinutes: lateMinutes
        )
        do {
            _ = try Activity.request(
                attributes: attributes,
                content: ActivityContent(state: state, staleDate: staleDate(state), relevanceScore: relevance(timer)),
                pushType: nil   // サーバーからの更新は使わない
            )
        } catch {
            print("ライブアクティビティを開始できませんでした: \(error)")
        }
    }

    /// 一時停止・再開したときに、表示中のものを直す(次の予定などはそのまま)
    static func update(_ timer: RunningTimer) {
        for activity in Activity<StudyActivityAttributes>.activities where activity.attributes.itemId == timer.itemId.uuidString {
            var state = activity.content.state
            state.startedAt = timer.displayStart
            state.asksStop = nil
            state.pausedElapsed = timer.isPaused ? timer.priorSeconds + timer.accumulatedSeconds : nil
            // 再開したら、止まっていた分だけ終わりの時刻をうしろにずらす
            if !timer.isPaused, let planned = state.plannedMinutes, let old = state.finishAt {
                let finish = finish(timer, plannedMinutes: planned)
                let delay = max(0, finish.timeIntervalSince(old))
                state.finishAt = finish
                state.dayEndAt = state.dayEndAt?.addingTimeInterval(delay)
                state.lateMinutes = state.lateMinutes.map { $0 + Int((delay / 60).rounded()) }
            }
            Task {
                await activity.update(ActivityContent(state: state, staleDate: staleDate(state), relevanceScore: relevance(timer)))
            }
        }
    }

    /// 予定の長さまで勉強すると終わる時刻。もうのびているときは、すぎた時刻のまま返す(「+3:12」と正しく出すため)
    private static func finish(_ timer: RunningTimer, plannedMinutes: Int) -> Date {
        let now = Date()
        return now.addingTimeInterval(TimeInterval(plannedMinutes * 60) - timer.displaySeconds(now: now))
    }

    /// 予定の長さが終わる時刻。この時刻がすぎると、iPhone が表示を描き直してくれるので、
    /// アプリが閉じていても「のびています」のオレンジに変えられる
    private static func staleDate(_ state: StudyActivityAttributes.ContentState) -> Date? {
        guard state.pausedElapsed == nil, let finish = state.finishAt, finish > Date() else { return nil }
        return finish
    }

    /// 表示の大事さ。タイマーが2つ以上あるとき、iPhone はこの数が大きいものをダイナミックアイランドに出す。
    /// 動いているタイマーを、一時停止中のタイマーより先に出す
    private static func relevance(_ timer: RunningTimer) -> Double {
        timer.isPaused ? 10 : 100
    }

    /// その予定の表示を消す
    static func end(itemId: UUID) {
        for activity in Activity<StudyActivityAttributes>.activities where activity.attributes.itemId == itemId.uuidString {
            Task {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
    }

    /// その予定の表示があるか
    static func isShowing(itemId: UUID) -> Bool {
        Activity<StudyActivityAttributes>.activities.contains { $0.attributes.itemId == itemId.uuidString }
    }

    /// 表示中のものを全部消す
    static func endAll() {
        for activity in Activity<StudyActivityAttributes>.activities {
            Task {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
    }

}
