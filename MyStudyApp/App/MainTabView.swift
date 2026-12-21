import SwiftUI
import UIKit

// ログイン後の画面。下のタブで「今日」と「週・月」を切りかえます。
struct MainTabView: View {
    let auth: AuthStore
    let userId: UUID
    /// 下のタブ
    enum Tab: Hashable { case day, plans, exams, anki, notes }
    @State private var tab: Tab = .day
    /// 予定とタイマーの記録。「今日」タブのほか、Anki タブからも記録を足す(円グラフ・完了のチェック)
    @State private var dayStore: DayStore
    /// Anki タブを開いている時間を数える係
    @State private var ankiRecorder = AnkiTimeRecorder()
    /// アプリが前に出ているか(30 秒ごとの見張りの中からも、今の値を読めるように State で持つ)
    @State private var appIsActive = true
    /// 週・月の計画。タブを開いていなくても読みこんで、「今週の計画」ウィジェットを新しく保つ
    @State private var planStore = PlanBoardStore()
    /// 答練の成績
    @State private var examStore = ExamStore()
    /// Anki(カードと答えの記録)
    @State private var ankiStore: AnkiStore = {
        let store = AnkiStore()
        store.deviceName = UIDevice.current.model
        let info = Bundle.main.infoDictionary
        store.appVersion = "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
        return store
    }()
    @Environment(\.scenePhase) private var scenePhase
    /// アプリが前から下がったときに、Anki の予定の時間の記録をしていたら、その予定(閉じたら集中モードを終えるため)
    @State private var ankiLinkedWhenLeaving: UUID?
    /// 最後に Anki(タブか勉強画面)から離れた時刻(アプリを閉じたとき、離脱とみなすかを決めるのに使う)
    @State private var ankiLastSeen: Date?
    /// 鳴っているアラーム(パスワードを入れるまで、画面をふさぐ)
    @State private var alarmLock: AlarmSession?

    init(auth: AuthStore, userId: UUID) {
        self.auth = auth
        self.userId = userId
        _dayStore = State(initialValue: DayStore(userId: userId, local: SwiftDataStore.shared))
    }

    var body: some View {
        TabView(selection: $tab) {
            DayScreen(auth: auth, userId: userId, store: dayStore, planStore: planStore)
                .tabItem { Label("今日", systemImage: "checklist") }
                .tag(Tab.day)

            PlanBoardScreen(store: planStore)
                .tabItem { Label("週・月", systemImage: "rectangle.stack") }
                .tag(Tab.plans)

            ExamsScreen(store: examStore)
                .tabItem { Label("答練", systemImage: "chart.line.uptrend.xyaxis") }
                .tag(Tab.exams)

            AnkiDecksScreen(store: ankiStore)
                .tabItem { Label("Anki", systemImage: "rectangle.on.rectangle.angled") }
                .tag(Tab.anki)

            NotesScreen()
                .tabItem { Label("資料", systemImage: "doc.text") }
                .tag(Tab.notes)
        }
        .task { await planStore.sync() }
        // アプリを開き直したとき、前に残っていた離脱タイマーの表示を片づける
        .task { AnkiAwayActivityController.cleanUpIfStudyClosed(isStudyOpen: ankiStore.openDeckId != nil) }
        // Anki タブを開いている時間を数える(タブを切りかえた・開いたデッキが変わった・アプリを閉じた で区切る)
        .onChange(of: tab) { oldTab, newTab in
            if oldTab == .anki { ankiLastSeen = Date() }
            updateAnkiRecording(tab: newTab)
            completeAnkiBlocksIfFinished()
        }
        .onChange(of: ankiStore.openDeckId) { oldId, _ in
            if oldId != nil { ankiLastSeen = Date() }
            updateAnkiRecording()
        }
        // カードに答えるたびに、今日のカードが全部終わったか確かめる
        .onChange(of: ankiStore.snapshot.todayReviews.count) { _, _ in completeAnkiBlocksIfFinished() }
        // 30 秒ごとに、Anki の記録を今の予定に合わせて区切る・カードが終わったか確かめる
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                updateAnkiRecording()
                if tab == .anki { completeAnkiBlocksIfFinished() }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            appIsActive = phase == .active
            updateAnkiRecording()
            // 離れたら知らせる通知: 裏に回ったら予約し、前に戻ったら取り消す
            if phase == .background {
                // (通知センターを下ろしただけ(inactive)では終えない。本当に閉じたときだけ)
                if ankiLinkedWhenLeaving != nil {
                    NotificationCenter.default.post(name: .ankiStudyLeftApp, object: nil)
                }
                ankiLinkedWhenLeaving = nil
                scheduleIdleNudges()
                startAnkiAwayIfNeeded()
            } else if phase == .active {
                IdleNudgeScheduler.cancelAll()
                ankiLinkedWhenLeaving = nil
                // 離脱していたら、離れていた分を記録に入れる(勉強画面が「おかえりなさい」を出す)
                AnkiAwayActivityController.returned()
                // Anki の勉強画面が開いていないのに離脱タイマーが残っていたら消す
                AnkiAwayActivityController.cleanUpIfStudyClosed(isStudyOpen: ankiStore.openDeckId != nil)
            }
            if phase == .active {
                Task { await planStore.sync() }
                // 電波がないあいだに答えた Anki の記録を送る
                Task { await ankiStore.sync() }
                // アラームの予約を確かめ直し、鳴っていればパスワードの画面を出す
                Task {
                    await AlarmCoordinator.shared.reschedule()
                    updateAlarmLock()
                }
            }
        }
        // 5秒ごとに、アラームが鳴り始めたか確かめる
        .task {
            while !Task.isCancelled {
                updateAlarmLock()
                try? await Task.sleep(for: .seconds(5))
            }
        }
        .fullScreenCover(item: $alarmLock) { session in
            AlarmLockView(session: session) {
                alarmLock = nil
            }
        }
    }

    // MARK: - Anki タブ → 円グラフ・予定の完了

    /// アプリを閉じたとき、離脱として数え始めるか決める:
    /// 閉じる直前 2分以内に Anki のタブか勉強画面を開いていて、そのあとほかの予定のタイマーを始めていなければ離脱。
    /// 次の予定(Anki 以外)の開始時刻で、離脱は終わりにする
    private func startAnkiAwayIfNeeded(now: Date = Date()) {
        let inAnki = tab == .anki || ankiStore.openDeckId != nil
        guard AnkiAwayLog.shouldStart(now: now, inAnkiNow: inAnki, ankiLastSeen: ankiLastSeen,
                                      timerStarts: AnkiAwayActivityController.otherTimerStarts()) else { return }
        dayStore.refreshToday()
        let until = AnkiAwayActivityController.nextPlanStart(items: dayStore.upcomingItems(days: 1), now: now)
        AnkiAwayActivityController.left(until: until)
    }

    /// 裏に回ったときに「離れたら知らせる」通知を予約する
    /// (予約が終わるまでの数秒だけ、iOS に裏での実行を延ばしてもらう)
    private func scheduleIdleNudges() {
        let ankiOpen = ankiStore.openDeckId != nil
        let task = UIApplication.shared.beginBackgroundTask(withName: "idle-nudge")
        Task {
            await IdleNudgeScheduler.scheduleForBackground(ankiStudyOpen: ankiOpen)
            if task != .invalid { UIApplication.shared.endBackgroundTask(task) }
        }
    }

    /// Anki タブを開いていて、アプリが前に出ているあいだだけ数える。やめたら記録を残す。
    /// 勉強の予定のタイマーが動いているあいだは数えない(タイマーの記録と同じ時間を、二重に数えないため)
    private func updateAnkiRecording(tab newTab: Tab? = nil, now: Date = Date()) {
        let isOpen = (newTab ?? tab) == .anki && appIsActive
        // 今日・ウィジェット・ほかの端末で動かしているタイマーも、保存してある場所から読む
        let timerStart = AnkiTimeRecorder.studyTimerStart(TimerWidgetKind.savedTimers())
        guard isOpen, timerStart == nil else {
            // Anki の予定の時間に Anki タブで勉強していて、アプリを閉じたとき:
            // タイマーを使っていないので「完了・一時停止」を押す場面がなく、自動の集中モードが夜まで続いてしまう。
            // アプリを閉じたら勉強をやめたとみて、自動の集中モードを終える(次の勉強の予定でまた入る)
            if !appIsActive, timerStart == nil, let linked = ankiRecorder.linkedItemId {
                ankiLinkedWhenLeaving = linked
            }
            // タイマーが途中で始まっていたら、そこまでを記録にする(重なる分は残さない)
            let end = timerStart.map { min($0, now) } ?? now
            if let session = ankiRecorder.finish(at: end) { dayStore.recordSession(session) }
            return
        }
        dayStore.refreshToday()
        let deckName = ankiStore.openDeckId.flatMap { ankiStore.deck(id: $0)?.name }
        let target = AnkiTimeRecorder.target(items: dayStore.upcomingItems(days: 0), now: now, deckName: deckName)
        if ankiRecorder.isRunning {
            if let session = ankiRecorder.update(at: now, target: target) { dayStore.recordSession(session) }
        } else {
            ankiRecorder.start(at: now, target: target)
        }
    }

    /// 今日の Anki のカード(新規・学習中・復習)が全部 0 になったら、今日の Anki の予定を完了にする。
    /// 今日 1 枚も答えていない日は何もしない。一度完了にした予定は、自分でチェックを外したらそのままにする
    private func completeAnkiBlocksIfFinished(now: Date = Date()) {
        guard ankiStore.hasData else { return }
        let queue = ankiStore.queue(at: now)
        guard !queue.todayReviews.isEmpty else { return }
        let roots = ankiStore.snapshot.decks.filter { $0.depth == 0 }
        guard !roots.isEmpty, roots.allSatisfy({ queue.counts(for: $0).total == 0 }) else { return }
        dayStore.refreshToday()
        for item in AnkiTimeRecorder.blocksToComplete(items: dayStore.upcomingItems(days: 0), now: now)
        where !AnkiTimeRecorder.wasAutoCompleted(item.id) {
            dayStore.recordStudy(itemId: item.id, minutes: 0, markDone: true)
            AnkiTimeRecorder.markAutoCompleted(item.id)
        }
    }

    private func updateAlarmLock() {
        let active = AlarmCoordinator.shared.activeSession()
        if active?.id != alarmLock?.id {
            alarmLock = active
        }
    }
}
