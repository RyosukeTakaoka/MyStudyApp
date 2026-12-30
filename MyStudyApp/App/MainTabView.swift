import SwiftUI
import UIKit

// ログイン後の画面。下のタブ(Apple の標準のタブバー)で画面を切りかえます。
struct MainTabView: View {
    let auth: AuthStore
    let userId: UUID
    /// 下のタブ
    @State private var tab: AppTab = .day
    /// カレンダーで、月のほうを出しているか
    @State private var showsMonth = false
    /// タイマーとそのまわりの係(どのタブを見ていても動く)
    @State private var hub: TimerHub
    /// 予定とタイマーの記録。「今日」タブのほか、Anki タブからも記録を足す(円グラフ・完了のチェック)
    @State private var dayStore: DayStore
    /// Anki タブを開いている時間を数える係
    @State private var ankiRecorder = AnkiTimeRecorder()
    /// アプリが前に出ているか(30 秒ごとの見張りの中からも、今の値を読めるように State で持つ)
    @State private var appIsActive = true
    /// 週・月の計画。タブを開いていなくても読みこんで、「今週の計画」ウィジェットを新しく保つ
    @State private var planStore = PlanBoardStore()
    /// 「Claude に送る」(制限中でも、文と写真を送れる)
    @State private var inbox: ClaudeInboxStore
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
    /// 鳴っているアラーム(パスワードを入れるまで、画面をふさぐ)
    @State private var alarmLock: AlarmSession?
    /// その日はじめて開いたときの、前の日のまとめを出しているか
    @State private var showsMorning = false
    /// はじめての設定を出しているか
    @State private var showsOnboarding = false

    init(auth: AuthStore, userId: UUID) {
        self.auth = auth
        self.userId = userId
        let store = DayStore(userId: userId, local: SwiftDataStore.shared)
        _dayStore = State(initialValue: store)
        _inbox = State(initialValue: ClaudeInboxStore(userId: userId))
        _hub = State(initialValue: TimerHub(store: store, timer: StudyTimer(), nap: NapAlarm(), userId: userId))
    }

    var body: some View {
        TabView(selection: $tab) {
            DayScreen(auth: auth, hub: hub, planStore: planStore, ankiStore: ankiStore, inbox: inbox,
                      onOpenMonth: openMonth, onOpenReview: { tab = .plans })
                .appTab(.day)
            CalendarTab(hub: hub, planStore: planStore, ankiStore: ankiStore, isActive: tab == .calendar, showsMonth: $showsMonth)
                .appTab(.calendar)
            PlanBoardScreen(store: planStore, dayStore: dayStore).appTab(.plans)
            AnkiDecksScreen(store: ankiStore).appTab(.anki)
            ShelfScreen(examStore: examStore).appTab(.shelf)
        }
        .tint(Color.appDone)
        .modifier(DayWatch(hub: hub))
        .task { await planStore.sync() }
        // アプリを開いたとき: 前に離れたまま終わっていた分を記録に入れ、離脱タイマーの表示を用意する
        .task {
            AnkiAwayActivityController.becameActive()
            await reconcileAway()
            AnkiAwayActivityController.prepare()
            await AnkiAwayActivityController.loadSynced()
        }
        // Anki タブを開いている時間を数える(タブを切りかえた・開いたデッキが変わった・アプリを閉じた で区切る)
        .onChange(of: tab) { _, newTab in
            OpenMotion.shared.currentTab = newTab
            updateAnkiRecording(tab: newTab)
            updateAnkiPlans()
        }
        .onChange(of: ankiStore.openDeckId) { _, _ in updateAnkiRecording() }
        // カードに答えるたびに、Anki の予定の枚数を進めて、終わったか確かめる
        .onChange(of: ankiStore.snapshot.todayReviews.count) { _, _ in updateAnkiPlans() }
        // 予定やカードを読み直したとき(開いたときもふくむ)も、進み具合を合わせる
        .onChange(of: dayStore.items) { _, _ in updateAnkiPlans() }
        .onChange(of: ankiStore.lastSyncedAt, initial: true) { _, _ in updateAnkiPlans() }
        // 30 秒ごとに、Anki の記録を今の予定に合わせて区切る・カードが終わったか確かめる
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                updateAnkiRecording()
                if tab == .anki { updateAnkiPlans() }
                // タイマーを始めた・止めたら、離脱タイマーの表示を消す・用意する。
                // ほかの端末で閉じた離脱があれば、ここで終わりにする
                if appIsActive {
                    AnkiAwayActivityController.prepare()
                    await reconcileAway()
                }
            }
        }
        // タイマーを始めた・止めたら、すぐ離脱タイマーの表示を消す・用意する
        // (30秒ごとの確かめを待つと、止めてすぐ閉じたときに、ダイナミックアイランドに離脱が出ない)
        .onChange(of: hub.timer.timers) { _, _ in
            if appIsActive { AnkiAwayActivityController.prepare() }
        }
        // アプリを閉じたまま、ダイナミックアイランドのボタンでタイマーを再開したら、離脱をそこで終わりにする
        // (止めたときに数え始めるのは MyStudyAppApp。画面が開いていないときでも動くように)
        .onReceive(NotificationCenter.default.publisher(for: .studyTimerChangedFromWidget)) { _ in
            guard scenePhase == .background else { return }
            AnkiAwayActivityController.timerResumedWhileClosed { session in
                dayStore.recordSession(session)
            }
        }
        .onChange(of: scenePhase) { _, phase in
            appIsActive = phase == .active
            updateAnkiRecording()
            // 離れたら知らせる通知: 裏に回ったら予約し、前に戻ったら取り消す
            if phase == .background {
                scheduleIdleNudges()
                // 予定のタイマーが動いていなければ、離脱として数え始める
                AnkiAwayActivityController.left(place: currentPlace)
            } else if phase == .active {
                IdleNudgeScheduler.cancelAll()
                // 離脱していたら、離れていた分を記録に入れてサーバーに送る(勉強画面が「おかえりなさい」を出す)。
                // ほかの端末で閉じた離脱も、ここで終わりにする
                AnkiAwayActivityController.becameActive()
                Task {
                    await reconcileAway()
                    // 今日の離脱の合計に、ほかの端末の分も入れるため
                    await AnkiAwayActivityController.loadSynced()
                }
                // 次に閉じたときのために、離脱タイマーの表示を用意しておく
                AnkiAwayActivityController.prepare()
            }
            if phase == .active {
                Task { await planStore.sync() }
                // 電波がないあいだに答えた Anki の記録を送る
                Task { await ankiStore.sync() }
                // アラームの予約を確かめ直し、鳴っていればパスワードの画面を出す
                Task {
                    await AlarmCoordinator.shared.reschedule()
                    updateAlarmLock()
                    // 出発ロックがかかったまま開いたら、もう外にいないか確かめる(家を出た知らせが遅れたときの保険)
                    LeaveLockController.shared.refresh()
                    if LeaveLockController.shared.activeWindow != nil {
                        _ = await HomeMonitor.shared.checkIfOutside()
                        updateAlarmLock()
                    }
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
        // その日はじめて開いたら、前の日のまとめを出す
        .modifier(MorningSummarySheet(store: dayStore, timer: hub.timer, isPresented: $showsMorning) { tab = .plans })
        // Claude からの返事を待っているあいだは、10秒ごとに読み直す(アプリが前に出ているあいだだけ)
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            inbox.onReplied = showReplies
            await inbox.refresh()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                if !Task.isCancelled, inbox.isWaiting() { await inbox.refresh() }
            }
        }
        // 「今週の予定と実際」のウィジェットに、今週の分を渡す
        .task(id: "\(dayStore.lastSyncSucceededAt?.timeIntervalSince1970 ?? 0)|\(dayStore.today)") {
            guard dayStore.lastSyncSucceededAt != nil else { return }
            let monday = DayKey.mondayOfWeek(dayStore.today)
            let items = await dayStore.items(from: monday, to: DayKey.adding(6, to: monday))
            PaceWidgetStore.update { $0.week = WeekPace.build(items: items, weekStart: monday, now: Date()) }
        }
        // はじめての人には、設定の画面を出す(前から使っている人には出さない)
        .task { showsOnboarding = await OnboardingGate.isNeeded(hasLocalData: !dayStore.items.isEmpty) }
        .fullScreenCover(isPresented: $showsOnboarding) {
            OnboardingView(store: dayStore) { showsOnboarding = false }
        }
        .fullScreenCover(item: $alarmLock) { session in
            AlarmLockView(session: session, today: AlarmToday.make(store: dayStore), nap: hub.nap) {
                alarmLock = nil
            }
        }
    }

    /// Claude から返事が届いたことを知らせて、動いた予定を読み直す(通知・集中モードも、新しい予定に合う)
    private func showReplies(_ replied: [ClaudeMessage]) {
        guard let first = replied.first else { return }
        PlanBannerPresenter.shared.show(PlanNotice(kind: .completed, heading: "Claude から返事が届きました",
                                                   title: first.reply ?? "", detail: nil))
        dayStore.requestSync()   // Claude が予定を変えていたら、予定と集中モードの時間もすぐ合わせる
    }

    private func openMonth() {
        showsMonth = true
        tab = .calendar
    }

    // MARK: - Anki タブ → 円グラフ・予定の完了

    /// 離脱を終わりにして、記録をサーバーに送る(ほかの端末とも共有する)
    private func reconcileAway() async {
        await AnkiAwayActivityController.reconcile { session in
            dayStore.recordSession(session)
        }
    }

    /// どこでアプリを閉じたか(離脱タイマーの表示に出す)
    private var currentPlace: String {
        if let id = ankiStore.openDeckId, let deck = ankiStore.deck(id: id) { return "Anki・\(deck.shortName)" }
        return tab.title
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
    private func updateAnkiRecording(tab newTab: AppTab? = nil, now: Date = Date()) {
        let isOpen = (newTab ?? tab) == .anki && appIsActive
        // 今日・ウィジェット・ほかの端末で動かしているタイマーも、保存してある場所から読む
        let timerStart = AnkiTimeRecorder.studyTimerStart(TimerWidgetKind.savedTimers())
        guard isOpen, timerStart == nil else {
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

    /// Anki の予定の進み具合を新しくして、終わった予定を完了にする。
    /// ・種類と枚数のある予定(「論点Anki 30枚」など): その枚数に答え終わったら(数え方は AnkiPlanProgress)
    /// ・題名に Anki がある、時間つきの予定: 今日のカード(新規・学習中・復習)が全部 0 になったら
    /// 今日 1 枚も答えていない日は何もしない。一度完了にした予定は、自分でチェックを外したらそのままにする
    private func updateAnkiPlans(now: Date = Date()) {
        guard ankiStore.hasData else { return }
        dayStore.refreshToday()
        // 「今日」は Anki の日(4:00 区切り)。夜 0 時をすぎて勉強していても、前の日の予定が進む
        let items = dayStore.savedItems(on: AnkiDay.key(of: now))
        ankiStore.updatePlanProgress(items: items, at: now)
        var completed = items.filter { !$0.done && ankiStore.planProgress[$0.id]?.isDone == true && completeByAnki($0) }
        defer {
            // まとめて終わったら、知らせも1つにまとめる
            PlanBannerPresenter.shared.show(
                PlanNotice.completed(completed, items: dayStore.savedItems(on: DayKey.today(now: now)), now: now))
        }
        let queue = ankiStore.queue(at: now)
        guard !queue.todayReviews.isEmpty else { return }
        let roots = ankiStore.snapshot.decks.filter { $0.depth == 0 }
        guard !roots.isEmpty, roots.allSatisfy({ queue.counts(for: $0).total == 0 }) else { return }
        completed += AnkiTimeRecorder.blocksToComplete(items: dayStore.savedItems(on: AnkiDay.key(of: now)), now: now)
            .filter { completeByAnki($0) }
    }

    /// Anki が終わったので、予定を完了にする。完了にしたら true(自分でチェックを外した予定はそのままで false)
    private func completeByAnki(_ item: PlanItem) -> Bool {
        guard !AnkiTimeRecorder.wasAutoCompleted(item.id) else { return false }
        AnkiTimeRecorder.markAutoCompleted(item.id)
        dayStore.recordStudy(itemId: item.id, minutes: 0, markDone: true)
        return true
    }

    private func updateAlarmLock() {
        let active = AlarmCoordinator.shared.activeSession()
        // 画面は2つ重ねられないので、まとめを先に閉じる(次に確かめたとき、アラームの画面を出す)
        if active != nil, showsMorning {
            showsMorning = false
            return
        }
        if active?.id != alarmLock?.id {
            alarmLock = active
        }
    }
}
