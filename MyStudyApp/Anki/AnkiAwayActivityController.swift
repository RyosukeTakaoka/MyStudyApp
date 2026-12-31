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
//      「その日」は起きる時刻から次の起きる時刻まで(寝ている時間を入れないため)。アイランドの左に今の離脱、右に今日の合計を出す
//      睡眠・生活の予定のあいだは、数字を止める(AnkiAwayPlan.counts。止めて動き出すのは1回だけ)
//   3. 戻ってきたら、離れていた時間を予定に合わせて「睡眠」「生活」「離脱」に分けて記録し、表示を「勉強中」に戻す
//   4. タイマーが動いているときは、表示を消す(タイマーの表示を出すため)。タイマーが止まったら、すぐ用意し直す
//   5. アプリを閉じたまま、ダイナミックアイランドのボタンでタイマーを終わりにした・一時停止したときも、そこから数え始める
//   ライブアクティビティは、始めてから 8 時間で iOS が終わりにする。終わった表示は直せないので、
//   アプリを開くたびに、古くなった表示は作り直す(refreshAfter)
@MainActor
enum AnkiAwayActivityController {
    /// ほかのタイマーの表示(動いているとき 100)より大きくして、ダイナミックアイランドにはこちらを先に出す
    private static let relevance: Double = 1000
    /// 表示の名前(ActivityAttributes の deckName。表示中は変わらない)
    private static let activityName = "MyStudyApp"

    private static var log: AnkiAwayLog { AnkiAwayLog() }

    /// 表示を作ってからこれだけたったら、アプリが前に出ているあいだに作り直す(8 時間の期限を、閉じたときに長く残すため)
    private static let refreshAfter: TimeInterval = 30 * 60
    /// 今の表示を作った時刻(アプリが終了しても残るように保存する)
    private static let requestedKey = "anki.away.activity.requested"

    /// サーバーから読んだ記録(全部の科目。離脱から睡眠・生活に変えた分を見分けるため)
    private static var synced: [StudySession] = []

    /// 今日の区切り(起きる時刻)
    private static func dayRange(now: Date) -> (start: Date, next: Date) {
        let today = DayKey.today(now: now)
        let days = [DayKey.adding(-1, to: today), today, DayKey.adding(1, to: today)]
        return AnkiAwayLog.dayRange(now: now, items: SwiftDataStore.shared.items(on: days).map(\.item),
                                    sleeps: SleepCache.load() ?? [],
                                    fallbackMinutes: DayGoalPrefs.load().wake ?? 7 * 60)
    }

    /// from〜to にかかりそうな、離脱に数えない予定(睡眠・生活)
    private static func plans(from: Date, to: Date) -> [AwayPlan] {
        let days = DayKey.keys(from: DayKey.adding(-1, to: DayKey.today(now: from)),
                               to: DayKey.adding(1, to: DayKey.today(now: to)))
        return AnkiAwayPlan.plans(items: SwiftDataStore.shared.items(on: days).map(\.item), sleeps: SleepCache.load() ?? [])
    }

    /// 今日の離脱の合計と数え方を入れた、表示の中身
    private static func makeState(awayStart: Date?, place: String? = nil, now: Date = Date())
        -> AnkiAwayActivityAttributes.ContentState {
        let range = dayRange(now: now)
        let today = log.totalSeconds(from: range.start, to: awayStart ?? now, synced: synced)
        var state = AnkiAwayActivityAttributes.ContentState(awayStart: awayStart, todayAwaySeconds: today, place: place)
        if let awayStart {
            let pauses = plans(from: awayStart, to: now)
            // 今回の、もうすぎた分(ふつうは 0。閉じたままタイマーのボタンを押したときなど)
            let passed = AnkiAwayPlan.awaySeconds(
                AnkiAwayPlan.split(start: max(awayStart, range.start), end: now, plans: pauses))
            let counts = AnkiAwayPlan.counts(now: now, seconds: today + passed, carried: today, resetAt: range.next, plans: pauses)
            state.first = counts.first
            state.second = counts.second
            state.switchAt = counts.switchAt
        }
        return state
    }

    /// staleDate: 予定が終わったとき・次の起きる時刻に、表示を描き直して数え方を切りかえるため
    private static func content(_ state: AnkiAwayActivityAttributes.ContentState)
        -> ActivityContent<AnkiAwayActivityAttributes.ContentState> {
        ActivityContent(state: state, staleDate: state.switchAt, relevanceScore: relevance)
    }

    /// ほかの端末で数えた離脱も、今日の合計に入れられるように読んでおく(読めなければ、前に読んだ分とこの端末の分だけで数える)
    static func loadSynced(now: Date = Date()) async {
        // 起きる時刻をまたいだ記録も見分けられるように、1日前から読む
        let from = dayRange(now: now).start.addingTimeInterval(-24 * 3600)
        guard let sessions = try? await RemoteAPI().fetchSessions(from: from, to: now) else { return }
        synced = sessions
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
    /// 睡眠・生活の予定と重なる時間は、その科目の記録に分ける
    private static func closeLocal(end: Date) -> [StudySession] {
        guard let since = log.pendingSince else { return [] }
        let endTime = AnkiAwayLog.returnTime(now: end, since: since, timerStarts: runningTimerStarts())
        let sessions = log.markReturned(at: endTime, plans: plans(from: since, to: endTime))
        notifyReturned(sessions)
        return sessions
    }

    private static func notifyReturned(_ sessions: [StudySession]) {
        let seconds = AnkiAwayPlan.awaySeconds(sessions)
        guard seconds > 0 else { return }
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
        let requested = UserDefaults.standard.object(forKey: requestedKey) as? Date
        let isFresh = requested.map { abs(Date().timeIntervalSince($0)) < refreshAfter } ?? false
        let current = isFresh ? liveActivity : nil
        // 使わない表示(終わったもの・古いもの・2つ目から)は消す
        for extra in Activity<AnkiAwayActivityAttributes>.activities where extra.id != current?.id {
            Task { await extra.end(nil, dismissalPolicy: .immediate) }
        }
        if let current {
            update(current, state)
        } else {
            request(state)
        }
    }

    /// まだ動いている表示(8 時間で終わったもの・ロック画面で払ったものは、直しても出ないので使わない)
    private static var liveActivity: Activity<AnkiAwayActivityAttributes>? {
        Activity<AnkiAwayActivityAttributes>.activities.first {
            $0.activityState == .active || $0.activityState == .stale
        }
    }

    /// 新しい表示を始める(アプリが前に出ているあいだか、ダイナミックアイランドのボタンの処理の中でだけ始められる)
    private static func request(_ state: AnkiAwayActivityAttributes.ContentState) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        do {
            _ = try Activity.request(
                attributes: AnkiAwayActivityAttributes(deckName: activityName),
                content: content(state),
                pushType: nil
            )
            UserDefaults.standard.set(Date(), forKey: requestedKey)
        } catch {
            print("離脱タイマーの表示を始められませんでした: \(error)")
        }
    }

    /// アプリを閉じたまま、ダイナミックアイランド・ウィジェットのボタンでタイマーを止めたとき(MyStudyAppApp が呼ぶ)。
    /// 動いているタイマーがなくなったら、そこから離脱として数え始める
    static func timerStoppedWhileClosed() {
        guard runningTimerStarts().isEmpty else { return }
        left(place: nil)
    }

    /// アプリを閉じたまま、ボタンでタイマーを再開したとき(MainTabView が呼ぶ)。離脱をそこで終わりにする
    static func timerResumedWhileClosed(record: @escaping (StudySession) -> Void) {
        guard !runningTimerStarts().isEmpty, log.pendingSince != nil else { return }
        let task = UIApplication.shared.beginBackgroundTask(withName: "app-away-resume")
        Task {
            await reconcile(record: record)
            if task != .invalid { UIApplication.shared.endBackgroundTask(task) }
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
        let current = liveActivity
        // 用意してある表示がなければ、ここで始めてみる(ボタンの処理の中なら始められる)
        if current == nil { request(state) }
        // アプリが後ろに下がっても、表示を直し終わる・サーバーに書き終わるまで少しだけ動かしてもらう
        Task {
            await current?.update(content(state))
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
            closeLocal(end: back).forEach(record)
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
                    log.append(start: serverSince, end: ended, plans: plans(from: serverSince, to: ended))
                    return
                }
                let sessions = closeLocal(end: back)
                sessions.forEach(record)
                try? await RemoteAPI().endAwayState(sinceRaw: server.since, endedAt: sessions.last?.endedAt ?? back)
                return
            }
            if server.endedAt == nil {
                // ほかの端末で閉じた離脱を、この端末で終わりにする
                if back > serverSince {
                    let end = AnkiAwayLog.returnTime(now: back, since: serverSince, timerStarts: runningTimerStarts())
                    let sessions = log.append(start: serverSince, end: end, plans: plans(from: serverSince, to: end))
                    sessions.forEach(record)
                    notifyReturned(sessions)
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
                } else {
                    closeLocal(end: back).forEach(record)
                }
            }
            return
        }
        // サーバーに行が無い(送れていなかった): この端末の分だけ終わりにする
        closeLocal(end: back).forEach(record)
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
    /// 離脱から戻ったとき(userInfo["seconds"] に、離脱として数えた秒数。睡眠・生活の予定の分は入らない)。勉強画面が「おかえりなさい」を出す
    static let ankiAwayReturned = Notification.Name("ankiAwayReturned")
}
