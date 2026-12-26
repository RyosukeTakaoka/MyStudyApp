#if canImport(AppIntents) && canImport(ActivityKit)
import ActivityKit
import AppIntents
import Foundation

// タイマーのウィジェットのボタンを押したときに動く処理。
// LiveActivityIntent にすると、ウィジェットではなく「アプリ」の中で動きます
// (アプリが閉じていても、裏で起こして動かしてくれる)。
// そのため、ライブアクティビティ(ロック画面の経過時間)もいっしょに直せます。

/// 一時停止 ⇄ 再開
struct ToggleTimerPauseIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "タイマーを一時停止・再開"
    static var isDiscoverable: Bool = false

    @Parameter(title: "予定のID")
    var itemId: String

    init() {}

    init(itemId: UUID) {
        self.itemId = itemId.uuidString
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let id = UUID(uuidString: itemId) else { return .result() }
        let timer = StudyTimer()   // 共有の場所に保存してあるタイマーを読む
        TimerWidgetActions.handle(TimerWidgetActions.togglePause(itemId: id, timer: timer, now: Date()))
        // 再開してタイマーが動き出したら、離脱タイマーの表示は消す(タイマーの表示を出すため。
        // 離脱の時間は、アプリに戻ったときに再開した時刻までで数える)
        if TimerWidgetKind.savedTimers().contains(where: { !$0.isPaused }) {
            for activity in Activity<AnkiAwayActivityAttributes>.activities {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
        return .result()
    }
}

/// ダイナミックアイランドの「おわる」と「キャンセル」: 「完了 / 記録だけ / キャンセル」を出す・しまう
struct AskStopTimerIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "タイマーの終わり方を選ぶ"
    static var isDiscoverable: Bool = false

    @Parameter(title: "予定のID")
    var itemId: String

    @Parameter(title: "選ぶところを出す")
    var asks: Bool

    init() {}

    init(itemId: UUID, asks: Bool) {
        self.itemId = itemId.uuidString
        self.asks = asks
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        for activity in Activity<StudyActivityAttributes>.activities where activity.attributes.itemId == itemId {
            var state = activity.content.state
            state.asksStop = asks
            await activity.update(ActivityContent(state: state, staleDate: activity.content.staleDate,
                                                  relevanceScore: activity.content.relevanceScore))
        }
        return .result()
    }
}

/// 終了(記録して終了)・完了(記録してチェック)
struct StopTimerIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "タイマーを終了"
    static var isDiscoverable: Bool = false

    @Parameter(title: "予定のID")
    var itemId: String

    @Parameter(title: "完了にする")
    var markDone: Bool

    init() {}

    init(itemId: UUID, markDone: Bool) {
        self.itemId = itemId.uuidString
        self.markDone = markDone
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let id = UUID(uuidString: itemId) else { return .result() }
        let timer = StudyTimer()
        TimerWidgetActions.handle(TimerWidgetActions.stop(itemId: id, markDone: markDone, timer: timer, now: Date()))
        return .result()
    }
}
#endif
