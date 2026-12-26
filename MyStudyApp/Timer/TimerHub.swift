import Observation
import SwiftUI
import UIKit

/// タイマーと、そのまわりの仕事(記録・ダイナミックアイランド・集中モード・通知・ほかの端末との共有)をまとめて受け持つ係。
/// 画面から切りはなしてあるので、どのタブを見ていても同じように動く
@MainActor
@Observable
final class TimerHub {
    let store: DayStore
    let timer: StudyTimer
    let nap: NapAlarm
    let screenTime = ScreenTimeController()
    let network = NetworkMonitor()
    let targetBand = TargetBandStore()
    /// ログインしている人の id(タイマーをサーバーで共有するときに使う)
    let userId: UUID
    /// 見本の画面か(サインインしないで見る)。サーバー・通知・アラームには何もしない
    let isGuest: Bool

    /// 勉強のタイマーを止めたあとに出す「止めた理由」(選ばなくてもよい。数秒で消える)
    var pausePrompt: PausePrompt?
    /// 大きく出しているタイマーの画面(nil なら出さない)
    var openTimer: TimerLaunch?
    /// カレンダー(iPhone)の予定を読み直す合図
    var calendarVersion = 0
    /// アプリが前に出ているか
    @ObservationIgnored var isActive = true
    /// 最後にウィジェットへ渡したデータ(カレンダーの予定を足して渡し直すときに使う)
    @ObservationIgnored private var lastWidgetSnapshot: WidgetSnapshot?
    /// タイマーの共有の通信中か / 通信中にもう一度頼まれたか
    @ObservationIgnored private var isSyncingTimers = false
    @ObservationIgnored private var timerSyncAgain = false

    init(store: DayStore, timer: StudyTimer, nap: NapAlarm, userId: UUID, isGuest: Bool = false) {
        self.store = store
        self.timer = timer
        self.nap = nap
        self.userId = userId
        self.isGuest = isGuest
    }

    // MARK: - 設定(端末に保存してある。無ければ、はじめの値)

    private func flag(_ key: String, _ fallback: Bool) -> Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? fallback
    }
    private var focusDuringTimer: Bool { flag(AppSettings.focusDuringTimerKey, true) }
    private var focusAutoBlocks: Bool { flag(AppSettings.focusAutoBlocksKey, true) }
    private var calendarSyncEnabled: Bool { flag(AppSettings.calendarSyncKey, false) }
    private var autoTimerEnabled: Bool { flag(AppSettings.autoTimerKey, false) }
    private var remindersEnabled: Bool { flag(AppSettings.remindersKey, false) }
    private var remindBeforeEnabled: Bool { flag(AppSettings.remindBeforeKey, false) }
    private var remindLateEnabled: Bool { flag(AppSettings.remindLateKey, false) }

    // MARK: - 画面のボタンから

    /// タイマーを始めて、大きなタイマーの画面を開く。from = 押したボタンの場所(そこから青いしずくが飛ぶ)
    func startAndOpen(_ item: PlanItem, from frame: CGRect? = nil) {
        if timer.timer(for: item.id) == nil {
            UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
            startTimer(for: item, isAuto: false)
            // 始めたところだけを見せて、自分で閉じる
            open(item.id, from: frame, closesItself: true)
        } else {
            open(item.id, from: frame)
        }
    }

    /// 動いているタイマーの画面を開く。closesItself: 少し見せたら、自分で閉じる
    func open(_ itemId: UUID, from frame: CGRect? = nil, closesItself: Bool = false) {
        // 下からせり上がる標準の動きは使わない(画面のほうで、ふわっと出す)
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { openTimer = TimerLaunch(itemId: itemId, from: frame, closesItself: closesItself) }
    }

    /// ウィジェットに渡すデータが変わったら、共有フォルダに書き出す
    func watchSnapshot() {
        store.onSnapshotChanged = { [weak self] snapshot in
            self?.lastWidgetSnapshot = snapshot
            self?.publishWidget(snapshot)
        }
    }

    /// カレンダーの予定が変わったかもしれないので、ウィジェットにも渡し直す
    func republishWidget() {
        if let lastWidgetSnapshot { publishWidget(lastWidgetSnapshot) }
    }

    // MARK: - タイマー

    /// タイマーを始める(ライブアクティビティも出す)
    func startTimer(for item: PlanItem, isAuto: Bool) {
        let plannedEnd = item.endMinutes.flatMap { DayKey.date(dayKey: item.date, minutes: $0) }
        let running = RunningTimer(
            itemId: item.id,
            title: item.title,
            subject: item.displaySubject,   // 「仮眠」が「生活」で入っていても、記録は「睡眠」にする
            startedAt: Date(),
            plannedEnd: plannedEnd,
            isAuto: isAuto,
            // この予定ですでに記録してある時間(「記録して終了」したあとにまた始めたとき、続きから表示する)
            priorSeconds: TimeInterval(currentActualMinutes(of: item) * 60),
            itemDate: item.date
        )
        timer.start(running)
        pausePrompt = nil   // また始めたら、「止めた理由」はもう聞かない
        showLiveActivity(for: running)
        updateFocusForTimers()
    }

    /// タイマー中の集中モード: 動いているタイマーが1つでもあればかけ、全部止まったら外す
    func updateFocusForTimers() {
        // 勉強のタイマーだけを見る(食事などのタイマーでは集中モードにしない)
        let active = timer.activeTimers.filter { StudyKind.isStudy(subject: $0.subject, title: $0.title) }
        if active.isEmpty {
            screenTime.endForTimer()
        } else if focusDuringTimer && screenTime.isReady {
            // いちばん遅く終わる予定に合わせる
            screenTime.startForTimer(plannedEnd: active.compactMap(\.plannedEnd).max())
        }
    }

    /// その予定の、いちばん新しい記録(分)。画面のリストを優先し、無ければ渡された値を使う
    func currentActualMinutes(of item: PlanItem) -> Int {
        let latest = store.items.first { $0.id == item.id }
            ?? store.upcomingItems(days: 0).first { $0.id == item.id }
            ?? item
        return latest.actualMinutes ?? 0
    }

    /// 一時停止 ⇄ 再開
    func togglePause(_ itemId: UUID) {
        guard let running = timer.timer(for: itemId) else { return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        if running.isPaused {
            timer.resume(itemId: itemId, now: Date())
            pausePrompt = nil
        } else {
            // 一時停止までの区間を記録に残す
            let session = timer.pause(itemId: itemId, now: Date())
            store.recordSession(session)
            askPauseReason(session)
            // 自動の集中モードは、一時停止を押したら終える(押したほうを優先)
            if StudyKind.isStudy(subject: running.subject, title: running.title) {
                screenTime.endAutoByUser()
            }
        }
        updateFocusForTimers()
        // ライブアクティビティも、止まった時間/続きの時間に出し直す
        if let updated = timer.timer(for: itemId) {
            showLiveActivity(for: updated)
        }
    }

    /// タイマーを止めて、勉強時間を記録する。
    /// reason: 記録に残す止めた理由(省略すると、完了なら done、そうでなければ stop)
    func stopTimer(_ itemId: UUID, markDone: Bool, reason: String? = nil) {
        let stopped = timer.timer(for: itemId)
        guard let result = timer.stop(itemId: itemId, now: Date(), reason: reason ?? (markDone ? "done" : "stop")) else { return }
        store.recordSession(result.session)
        // 「記録して終了」のときだけ、止めた理由を聞く(完了・自動で止まったときは聞かない)
        if !markDone, reason == nil { askPauseReason(result.session) }
        LiveActivityController.end(itemId: itemId)
        // 自分で「完了」「記録して終了」を押したら、自動の集中モードも終える(自動タイマーが止まったときは別)
        if reason != "auto", let stopped, StudyKind.isStudy(subject: stopped.subject, title: stopped.title) {
            screenTime.endAutoByUser()
        }
        updateFocusForTimers()
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        store.recordStudy(itemId: result.itemId, minutes: result.minutes, markDone: markDone)
    }

    /// 勉強のタイマーを止めたとき、止めた理由を1タップで選べるようにする(選ばなくてもよい)
    func askPauseReason(_ session: StudySession?) {
        guard let session, StudyKind.isStudy(subject: session.subject, title: session.title) else { return }
        withAnimation { pausePrompt = PausePrompt(sessionId: session.id, title: session.title) }
    }

    /// タイマーをサーバーと合わせる(通信中に頼まれたら、終わってからもう一度)
    func requestTimerSync() {
        guard !isGuest, network.isOnline else { return }
        if isSyncingTimers {
            timerSyncAgain = true
            return
        }
        isSyncingTimers = true
        Task { @MainActor in
            defer { isSyncingTimers = false }
            repeat {
                timerSyncAgain = false
                do {
                    let changes = try await TimerSync.sync(timer: timer, userId: userId, api: RemoteAPI())
                    applyTimerChanges(changes)
                } catch {
                    // 送れなかった変更は覚えてあるので、次の機会(30秒後・電波が戻ったとき)にまた送る
                    print("タイマーの共有に失敗: \(error)")
                    return
                }
            } while timerSyncAgain
        }
    }

    /// ほかの端末で始めた・変えた・止めたタイマーに合わせて、ライブアクティビティと集中モードを直す
    func applyTimerChanges(_ changes: TimerRemoteChanges) {
        guard !changes.isEmpty else { return }
        for itemId in changes.removed {
            LiveActivityController.end(itemId: itemId)
        }
        for running in changes.changed {
            LiveActivityController.update(running)
        }
        for running in changes.added {
            showLiveActivity(for: running)
        }
        updateFocusForTimers()
    }

    /// ウィジェットでのチェックを取りこむ。勉強の予定を完了にしていたら、自動の集中モードを終える
    func applyWidgetToggles() {
        let toggles = SharedStore.takePendingToggles()
        let studyIds = Set(store.items.filter(\.isStudy).map(\.id))
        if toggles.contains(where: { $0.done && studyIds.contains($0.itemId) }) {
            screenTime.endAutoByUser()
        }
        store.applyWidgetToggles(toggles)
    }

    /// ウィジェットのボタンで変わったタイマーを読み直し、止めた区間・勉強時間を記録に取りこむ
    func applyWidgetTimerEvents() {
        let events = TimerWidgetActions.takeEvents()
        timer.reload()
        for event in events {
            store.recordSession(event.session)
            switch event.action {
            case .stop:
                LiveActivityController.end(itemId: event.itemId)
                store.recordStudy(itemId: event.itemId, minutes: event.minutes ?? 0, markDone: event.markDone)
                if let session = event.session, StudyKind.isStudy(subject: session.subject, title: session.title) {
                    screenTime.endAutoByUser()
                }
            case .pause, .resume:
                if let updated = timer.timer(for: event.itemId) {
                    LiveActivityController.update(updated)
                }
            }
        }
        updateFocusForTimers()
    }

    /// 自動タイマー: 予定の時間になったら始め、終了時刻を過ぎたら止める
    func checkAutoTimer() {
        // 自動で始めたタイマーは、設定に関係なく終了時刻で止める
        for itemId in timer.itemIdsToAutoStop(now: Date()) {
            stopTimer(itemId, markDone: false, reason: "auto")
        }
        guard autoTimerEnabled, isActive else { return }
        let todayItems = store.upcomingItems(days: 0)
        if let item = timer.autoStartCandidate(
            items: todayItems,
            dayKey: store.today,
            nowMinutes: DayKey.minutesOfDay(Date())
        ) {
            timer.markAutoStarted(item, dayKey: store.today)
            startTimer(for: item, isAuto: true)
        }
    }

    /// ライブアクティビティを出す(次の予定も一緒に表示する)
    func showLiveActivity(for running: RunningTimer) {
        guard !isGuest, UserDefaults.standard.object(forKey: AppSettings.liveActivityKey) as? Bool ?? true else { return }
        let todayItems = store.upcomingItems(days: 0)
        let startedMinutes = DayKey.minutesOfDay(running.startedAt)
        let next = NowNext.compute(items: todayItems, nowMinutes: startedMinutes).next
        let nextStart = next.flatMap { item in
            item.startMinutes.flatMap { DayKey.date(dayKey: item.date, minutes: $0) }
        }
        let planned = store.anyItem(id: running.itemId).map(PaceMath.planned) ?? 0
        LiveActivityController.start(running, nextTitle: next?.title, nextStart: nextStart,
                                     plannedMinutes: planned > 0 ? planned : nil)
    }

    /// アプリを開き直したとき、タイマーが動いているのにライブアクティビティが消えていたら出し直す
    func restoreLiveActivity() {
        for running in timer.timers where !LiveActivityController.isShowing(itemId: running.itemId) {
            showLiveActivity(for: running)
        }
    }

    /// 今日から7日分の予定ブロックを「MyStudy」カレンダーに書き出す
    func exportToCalendar() {
        guard calendarSyncEnabled, !isGuest else { return }
        let today = store.today
        let items = store.upcomingItems(days: 7)
        Task {
            // 睡眠の予定も読んで、カレンダーに「睡眠」として書き出す(アプリの画面には出さない)。
            // 昨夜の分(今朝まで)もふくめる
            let sleeps = await loadSleeps(fromNight: DayKey.adding(-1, to: today), toNight: DayKey.adding(7, to: today))
            CalendarSync.export(items: items, sleeps: sleeps, from: today, to: DayKey.adding(7, to: today))
        }
    }

    /// 睡眠の予定を読む。読めなければ端末に取っておいた分、それも無ければ nil(カレンダーの「睡眠」に手をつけない)
    func loadSleeps(fromNight: String, toNight: String) async -> [SleepPlan]? {
        do {
            let sleeps = try await RemoteAPI().fetchSleeps(fromNight: fromNight, toNight: toNight)
            SleepCache.save(sleeps)
            return sleeps
        } catch {
            return SleepCache.load()?.filter { $0.night >= fromNight && $0.night <= toNight }
        }
    }

    /// ウィジェットにデータを渡す。カレンダー連携がオンなら、その日のカレンダーの予定(時間のあるもの)も足す。
    /// ウィジェットは、予定が無い時間の「今」にカレンダーの予定(例: 授業の「化学」)を出す
    func publishWidget(_ snapshot: WidgetSnapshot) {
        var snapshot = snapshot
        if calendarSyncEnabled && CalendarSync.isAuthorized {
            for key in snapshot.days.keys {
                snapshot.days[key]?.events = CalendarSync.events(on: key)
                    .filter { !$0.isAllDay }
                    .map { WidgetCalendarEvent(title: $0.title, start: $0.start, end: $0.end) }
            }
        }
        WidgetBridge.publish(snapshot)
    }

    /// 予定ブロックの自動の集中モードを登録しなおす
    func rescheduleFocus() {
        guard !isGuest else { return }
        screenTime.rescheduleBlocks(items: store.upcomingItems(days: 1), enabled: focusAutoBlocks)
    }

    /// 通知を予約し直すきっかけ(設定・動いているタイマー・チェック・予定の時刻)
    var reminderKey: String {
        let timers = timer.timers.map { "\($0.itemId)\($0.isPaused)\($0.startedAt.timeIntervalSince1970)" }.joined()
        return "\(remindBeforeEnabled)\(remindLateEnabled)\(timers)\(store.doneCount)\(store.items.map { $0.startTime ?? "" }.joined())"
    }

    /// 通知を予約しなおす(オフなら全部消す)
    func rescheduleReminders() async {
        guard !isGuest else { return }
        if remindersEnabled || remindBeforeEnabled || remindLateEnabled {
            var options = ReminderPlan.Options()
            options.atStart = remindersEnabled
            options.beforeMinutes = remindBeforeEnabled ? 5 : nil
            options.lateMinutes = remindLateEnabled ? 10 : nil
            await NotificationScheduler.reschedule(
                ReminderPlan.make(items: store.upcomingItems(days: 7), now: Date(), options: options, timers: timer.timers)
            )
        } else {
            await NotificationScheduler.removeAll()
        }
    }

    /// 仮眠アラームで寝ていた時間(始めた〜止めた)を、タイマーの記録として残す(円グラフに「睡眠」の色で出る)。
    /// その時間帯に「仮眠」「昼寝」の予定があれば、その予定の記録にする
    static func recordNap(from start: Date, to end: Date, store: DayStore) {
        let dayKey = DayKey.today(now: start)
        let startMinutes = DayKey.minutesOfDay(start)
        let match = store.upcomingItems(days: 0).first { item in
            guard item.date == dayKey, item.title.contains("仮眠") || item.title.contains("昼寝"),
                  let itemStart = item.startMinutes, let itemEnd = item.endMinutes else { return false }
            // 予定の時刻と少しずれて寝始めてもつながるように、前後 30 分までは同じ予定とみなす
            return itemStart - 30 <= startMinutes && startMinutes < itemEnd + 30
        }
        store.recordSession(StudySession(
            itemId: match?.id ?? UUID(), itemDate: match?.date ?? dayKey,
            title: match?.title ?? "仮眠", subject: StudyKind.sleepSubject,
            startedAt: start, endedAt: end, endReason: "stop"))
    }
}

/// 大きなタイマーの画面を、どのボタンから開いたか
struct TimerLaunch: Identifiable, Equatable {
    let itemId: UUID
    /// 画面の中での、押したボタンの場所(nil なら、しずくの動きは出さない)
    var from: CGRect?
    /// 始めたときに出した画面か(少し見せたら、自分で閉じる。画面をさわったら、開いたままにする)
    var closesItself = false
    var id: UUID { itemId }
}
