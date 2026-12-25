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
    /// 鳴っているアラーム(パスワードを入れるまで、画面をふさぐ)
    @State private var alarmLock: AlarmSession?

    init(auth: AuthStore, userId: UUID) {
        self.auth = auth
        self.userId = userId
        _dayStore = State(initialValue: DayStore(userId: userId, local: SwiftDataStore.shared))
    }

    var body: some View {
        TabView(selection: $tab) {
            DayScreen(auth: auth, userId: userId, store: dayStore, planStore: planStore, ankiStore: ankiStore)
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
        // アプリを開いたとき: 前に離れたまま終わっていた分を記録に入れ、離脱タイマーの表示を用意する
        .task {
            AnkiAwayActivityController.becameActive()
            await reconcileAway()
            AnkiAwayActivityController.prepare()
        }
        // Anki タブを開いている時間を数える(タブを切りかえた・開いたデッキが変わった・アプリを閉じた で区切る)
        .onChange(of: tab) { _, newTab in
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
                // 予定のタイマーが動いていなければ、離脱として数え始める
                AnkiAwayActivityController.left(place: currentPlace)
            } else if phase == .active {
                IdleNudgeScheduler.cancelAll()
                ankiLinkedWhenLeaving = nil
                // 離脱していたら、離れていた分を記録に入れてサーバーに送る(勉強画面が「おかえりなさい」を出す)。
                // ほかの端末で閉じた離脱も、ここで終わりにする
                AnkiAwayActivityController.becameActive()
                Task { await reconcileAway() }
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
        .fullScreenCover(item: $alarmLock) { session in
            AlarmLockView(session: session) {
                alarmLock = nil
            }
        }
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
        switch tab {
        case .day: return "今日"
        case .plans: return "週・月"
        case .exams: return "答練"
        case .anki: return "Anki"
        case .notes: return "資料"
        }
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
        for item in items where !item.done && ankiStore.planProgress[item.id]?.isDone == true {
            completeByAnki(item)
        }
        let queue = ankiStore.queue(at: now)
        guard !queue.todayReviews.isEmpty else { return }
        let roots = ankiStore.snapshot.decks.filter { $0.depth == 0 }
        guard !roots.isEmpty, roots.allSatisfy({ queue.counts(for: $0).total == 0 }) else { return }
        for item in AnkiTimeRecorder.blocksToComplete(items: dayStore.savedItems(on: AnkiDay.key(of: now)), now: now) {
            completeByAnki(item)
        }
    }

    /// Anki が終わったので、予定を完了にして、勉強の画面に知らせる(自分でチェックを外した予定はそのまま)
    private func completeByAnki(_ item: PlanItem) {
        guard !AnkiTimeRecorder.wasAutoCompleted(item.id) else { return }
        AnkiTimeRecorder.markAutoCompleted(item.id)
        dayStore.recordStudy(itemId: item.id, minutes: 0, markDone: true)
        NotificationCenter.default.post(name: .ankiPlanCompleted, object: nil, userInfo: ["title": item.title])
    }

    private func updateAlarmLock() {
        let active = AlarmCoordinator.shared.activeSession()
        if active?.id != alarmLock?.id {
            alarmLock = active
        }
    }
}
