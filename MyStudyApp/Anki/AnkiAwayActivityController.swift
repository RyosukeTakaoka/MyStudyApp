import ActivityKit
import Foundation
import UIKit

// アプリから離れた時間(離脱)を数えて、ダイナミックアイランドとロック画面に出す係。
//
// 離脱とみなすとき(くわしくは AnkiAwayLog):
//   アプリを閉じた(ホーム画面に行った・画面を消した)とき、予定のタイマーが1つも動いていなければ離脱。
//   アプリに戻るまで数える(離れているあいだに予定のタイマーを始めたら、そこまで)。
//   アプリを閉じた・戻ったの見張りは MainTabView がする(prepare / left / reconcile を呼ぶ)。
//   離脱はサーバー(away_state・study_sessions)で共有する: iPhone で閉じて iPad で開いたら、iPad で終わりにする。
//   (ほかの端末で終わりにしても、閉じた端末のダイナミックアイランドは、その端末を開くまで数え続ける。
//    アプリが閉じている端末の表示は、外から直せないため)
//
// 流れ:
//   1. アプリが前に出ていて、タイマーが動いていないあいだ、ライブアクティビティを用意しておく
//      (iOS の決まりで、アプリが前に出ている間しか始められないため。前に出ているあいだは、
//       自分のアプリの表示はダイナミックアイランドに出ないので、じゃまにならない)
//   2. アプリを閉じると、その日の離脱の合計の続きから数え始める(12/30 本人の希望。前は毎回 0 から)。
//      「その日」は起きる時刻から次の起きる時刻まで(寝ている時間を入れないため)。今回の分は、長押し・ロック画面に出す
//   3. 戻ってきたら、離れていた時間を今日の「離脱」に足して、表示を「勉強中」に戻す
//   4. タイマーが動いているときは、表示を消す(タイマーの表示を出すため)
@MainActor
enum AnkiAwayActivityController {
    /// ほかのタイマーの表示(動いているとき 100)より大きくして、ダイナミックアイランドにはこちらを先に出す
    private static let relevance: Double = 1000
    /// 表示の名前(ActivityAttributes の deckName。表示中は変わらない)
    private static let activityName = "MyStudyApp"

    private static var log: AnkiAwayLog { AnkiAwayLog() }

    /// サーバーから読んだ、ほかの端末の分もふくむ離脱の記録(前の日の起きる時刻から)
    private static var synced: [StudySession] = []

    /// 今日の区切り(起きる時刻)
    private static func dayRange(now: Date) -> (start: Date, next: Date) {
        let today = DayKey.today(now: now)
        let days = [DayKey.adding(-1, to: today), today, DayKey.adding(1, to: today)]
        return AnkiAwayLog.dayRange(now: now, items: SwiftDataStore.shared.items(on: days).map(\.item),
                                    sleeps: SleepCache.load() ?? [],
                                    fallbackMinutes: DayGoalPrefs.load().wake ?? 7 * 60)
    }

    /// 今日の離脱の合計と区切りを入れた、表示の中身
    private static func makeState(awayStart: Date?, place: String? = nil, now: Date = Date())
        -> AnkiAwayActivityAttributes.ContentState {
        let range = dayRange(now: now)
        return AnkiAwayActivityAttributes.ContentState(
            awayStart: awayStart,
            todayAwaySeconds: log.totalSeconds(from: range.start, to: awayStart ?? now, synced: synced),
            place: place, resetAt: range.next)
    }

    /// staleDate: 次の起きる時刻に表示を描き直して、合計を 0 に戻すため
    private static func content(_ state: AnkiAwayActivityAttributes.ContentState)
        -> ActivityContent<AnkiAwayActivityAttributes.ContentState> {
        ActivityContent(state: state, staleDate: state.resetAt, relevanceScore: relevance)
    }

    /// ほかの端末で数えた離脱も、今日の合計に入れられるように読んでおく(読めなければ、前に読んだ分とこの端末の分だけで数える)
    static func loadSynced(now: Date = Date()) async {
        guard let sessions = try? await RemoteAPI().fetchSessions(from: dayRange(now: now).start, to: now) else { return }
        synced = sessions.filter { $0.subject == DayTimeline.awaySubject }
    }

    /// 動いている(一時停止していない)予定のタイマーを始めた時刻
    static func runningTimerStarts() -> [Date] {
        TimerWidgetKind.savedTimers()
            .filter { !$0.isPaused }
            .map(\.startedAt)
    }

    /// この端末でアプリが前に出た時刻(ほかの端末で始まった離脱を、ここで終わりにするのに使う)
    private static var activeSince: Date?

    /// 端末の名前(サーバーの away_state に書く。見分けるだけ)
    private static var deviceName: String { UIDevice.current.model }

    /// アプリが前に出たとき(MainTabView が呼ぶ)
    static func becameActive(now: Date = Date()) {
        if activeSince == nil { activeSince = now }
    }

    /// 離れていた分を記録に入れ、サーバーに送る記録を返す(離れているあいだにタイマーを始めていたら、その時刻まで)
    private static func closeLocal(end: Date) -> StudySession? {
        guard let since = log.pendingSince else { return nil }
        let endTime = AnkiAwayLog.returnTime(now: end, since: since, timerStarts: runningTimerStarts())
        let seconds = log.markReturned(at: endTime)
        guard seconds > 0 else { return nil }
        notifyReturned(seconds)
        return AnkiAwayLog.session(start: since, end: since.addingTimeInterval(seconds))
    }

    private static func notifyReturned(_ seconds: TimeInterval) {
        NotificationCenter.default.post(name: .ankiAwayReturned, object: nil, userInfo: ["seconds": seconds])
    }

    /// アプリが前に出ているあいだに呼ぶ: タイマーが動いていなければ表示を用意し、動いていれば消す
    static func prepare() {
        guard runningTimerStarts().isEmpty else {
            endAll()
            return
        }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let state = makeState(awayStart: nil)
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
                content: content(state),
                pushType: nil
            )
        } catch {
            print("離脱タイマーの表示を始められませんでした: \(error)")
        }
    }

    /// アプリを閉じたとき。タイマーが動いていなければ離脱として数え始め、サーバーにも書く(ほかの端末で終わりにできるように)。
    /// place: どこで閉じたか(「Anki・民法」「今日」など。表示に出す)
    static func left(place: String?) {
        let now = Date()
        activeSince = nil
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
        let since = log.pendingSince ?? now
        let state = makeState(awayStart: since, place: place, now: now)
        let device = deviceName
        // アプリが後ろに下がっても、表示を直し終わる・サーバーに書き終わるまで少しだけ動かしてもらう
        Task {
            for activity in Activity<AnkiAwayActivityAttributes>.activities {
                await activity.update(content(state))
            }
            try? await RemoteAPI().startAwayState(since: since, device: device)
            if task != .invalid { UIApplication.shared.endBackgroundTask(task) }
        }
    }

    /// アプリが前に出たとき・出ているあいだ(30秒ごと)に呼ぶ。離脱を終わりにして、記録をサーバーに送る。
    /// ・この端末で閉じた離脱: 戻った時刻まで
    /// ・ほかの端末で閉じた離脱: この端末を開いた時刻まで(この端末をその前から開いていたなら、離脱ではないので記録しない)
    /// ・ほかの端末がもう終わりにした離脱: この端末では書かない
    /// record: 記録をサーバーに送る(DayStore.recordSession)
    static func reconcile(record: @escaping (StudySession) -> Void) async {
        let now = Date()
        let back = activeSince ?? now
        let localSince = log.pendingSince
        let server: AwayStateRow?
        do {
            server = try await RemoteAPI().fetchAwayState()
        } catch {
            // サーバーに届かない: この端末の分だけ終わりにする
            if let session = closeLocal(end: back) { record(session) }
            return
        }
        // 待っているあいだに、ほかの呼び出しが終わりにしていたら何もしない
        guard log.pendingSince == localSince else { return }

        if let server, let serverSince = server.sinceDate {
            let isMine = localSince.map { abs($0.timeIntervalSince(serverSince)) < 0.01 } ?? false
            if isMine {
                if let endedRaw = server.endedAt, let ended = try? StudySession.parseDate(endedRaw) {
                    // ほかの端末で、もう終わりにしてある: この端末では書かない(表示用に、この端末の記録にだけ足す)
                    log.discardPending()
                    log.append(start: serverSince, end: ended)
                    return
                }
                if let session = closeLocal(end: back) {
                    record(session)
                    try? await RemoteAPI().endAwayState(sinceRaw: server.since, endedAt: session.endedAt)
                } else {
                    try? await RemoteAPI().endAwayState(sinceRaw: server.since, endedAt: back)
                }
                return
            }
            if server.endedAt == nil {
                // ほかの端末で閉じた離脱を、この端末で終わりにする
                if back > serverSince {
                    let end = AnkiAwayLog.returnTime(now: back, since: serverSince, timerStarts: runningTimerStarts())
                    let seconds = log.append(start: serverSince, end: end)
                    if seconds > 0 {
                        record(AnkiAwayLog.session(start: serverSince, end: end))
                        notifyReturned(seconds)
                    }
                    try? await RemoteAPI().endAwayState(sinceRaw: server.since, endedAt: end)
                } else {
                    // この端末をその前から開いていた: 離脱ではない
                    try? await RemoteAPI().endAwayState(sinceRaw: server.since, endedAt: serverSince)
                }
            }
            if let localSince {
                if serverSince > localSince {
                    // この端末の離脱のあとに、ほかの端末で閉じている: この端末の離脱は、ほかの端末が終わりにしてある
                    log.discardPending()
                } else if let session = closeLocal(end: back) {
                    record(session)
                }
            }
            return
        }
        // サーバーに行が無い(送れていなかった): この端末の分だけ終わりにする
        if let session = closeLocal(end: back) { record(session) }
    }

    /// 表示を全部消す(ログアウトのときも使う)
    static func endAll() {
        for activity in Activity<AnkiAwayActivityAttributes>.activities {
            Task { await activity.end(nil, dismissalPolicy: .immediate) }
        }
    }

    /// ログアウトしたとき: 読んでおいた記録を忘れる
    static func clearSynced() { synced = [] }

    private static func update(_ activity: Activity<AnkiAwayActivityAttributes>, _ state: AnkiAwayActivityAttributes.ContentState) {
        Task {
            await activity.update(content(state))
        }
    }
}

extension Notification.Name {
    /// 離脱から戻ったとき(userInfo["seconds"] に離れていた秒数)。勉強画面が「おかえりなさい」を出す
    static let ankiAwayReturned = Notification.Name("ankiAwayReturned")
}
