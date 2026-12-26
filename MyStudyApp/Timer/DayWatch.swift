import SwiftUI

/// タイマー・同期・通知・集中モードの見張り。タブ全体(MainTabView)に1つだけ付ける。
/// 前は「今日」の画面の中にあったが、画面の外に出したので、どのタブを見ていても止まらない
struct DayWatch: ViewModifier {
    @Bindable var hub: TimerHub
    @AppStorage(AppSettings.focusAutoBlocksKey) private var focusAutoBlocks = true
    @AppStorage(AppSettings.calendarSyncKey) private var calendarSyncEnabled = false
    @AppStorage(AppSettings.autoTimerKey) private var autoTimerEnabled = false
    @AppStorage(AppSettings.remindersKey) private var remindersEnabled = false
    @AppStorage(AppSettings.remindBeforeKey) private var remindBeforeEnabled = false
    @AppStorage(AppSettings.remindLateKey) private var remindLateEnabled = false
    @Environment(\.scenePhase) private var scenePhase

    private var store: DayStore { hub.store }
    private var timer: StudyTimer { hub.timer }
    private var isGuest: Bool { hub.isGuest }

    func body(content: Content) -> some View {
        settings(timers(content))
            // 大きなタイマーの画面
            .fullScreenCover(item: $hub.openTimer) { launch in
                TimerFocusView(hub: hub, launch: launch)
            }
            // ログアウトしたら、同期を止める
            .onAppear { store.setActive(true) }
            .onDisappear { store.setActive(false) }
    }

    /// 開いたとき・決まった時間ごと・同期のあとにすること
    private func timers(_ content: some View) -> some View {
        content
            // 開いたときに同期する(Claude が書きこんだ新しい予定がすぐ出るように)
            .task {
                guard !isGuest else { return }
                hub.network.start()
                hub.watchSnapshot()
                hub.applyWidgetToggles()
                hub.applyWidgetTimerEvents()
                // 仮眠アラームで寝ていた時間を、円グラフに残す(勉強時間には入れない)
                let dayStore = store
                hub.nap.onNapEnded = { start, end in
                    TimerHub.recordNap(from: start, to: end, store: dayStore)
                }
                store.setOnline(hub.network.isOnline)
                store.requestSync()
                hub.restoreLiveActivity()
                hub.screenTime.refresh()
                hub.checkAutoTimer()
                hub.requestTimerSync()
                // 常時ブロックの Invidious の一覧を新しくする(1週間に1回まで)
                await hub.screenTime.updateInvidiousList()
            }
            // 30秒ごとに自動タイマーの開始・終了を確かめる
            .task {
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(30))
                    guard !Task.isCancelled else { return }
                    hub.checkAutoTimer()
                    hub.screenTime.refresh()
                    // ほかの端末(iPhone / iPad)で始めた・止めたタイマーを取りこむ
                    hub.requestTimerSync()
                }
            }
            // 同期が終わるたびに、通知を予約しなおす(Claude が予定を変えても通知が合うように)
            .task(id: store.lastSyncSucceededAt) {
                guard !isGuest else { return }
                await DayGoalStore.shared.sync()
                await hub.targetBand.refresh(today: store.today)
                await hub.rescheduleReminders()
                hub.rescheduleFocus()
                hub.exportToCalendar()
                hub.checkAutoTimer()
                // 起きる・家を出るアラームを、新しい予定に合わせる
                await AlarmCoordinator.shared.refreshSleeps()
                await AlarmCoordinator.shared.reschedule()
            }
            // 夜の 0:00 をまたいだら、「今日」を新しい日付に進める
            // (id: に今日の日付を渡しているので、日付が変わるたびに次の 0:00 を待ち直す)
            .task(id: store.today) {
                let seconds = DayKey.secondsUntilNextDay()
                try? await Task.sleep(for: .seconds(seconds + 1))
                if !Task.isCancelled { store.refreshToday() }
            }
            // 「止めた理由」は、何も選ばなければ8秒で消す(選ばなくてよい)
            .task(id: hub.pausePrompt?.sessionId) {
                guard hub.pausePrompt != nil else { return }
                try? await Task.sleep(for: .seconds(8))
                guard !Task.isCancelled else { return }
                withAnimation { hub.pausePrompt = nil }
            }
    }

    /// 設定・タイマー・電波・アプリの前後が変わったとき
    private func settings(_ content: some View) -> some View {
        content
            .onChange(of: calendarSyncEnabled) { _, enabled in
                Task {
                    guard !isGuest else { return }
                    if enabled, !(await CalendarSync.requestAccess()) {
                        calendarSyncEnabled = false   // 許可されなかったらオフに戻す
                        return
                    }
                    hub.exportToCalendar()
                    hub.calendarVersion += 1
                }
            }
            .onChange(of: focusAutoBlocks) { _, _ in hub.rescheduleFocus() }
            // 予定をチェックしたら、その予定の自動の集中モードを外す
            .onChange(of: store.doneCount) { _, _ in
                hub.rescheduleFocus()
                hub.exportToCalendar()   // チェックを付けたら、カレンダーの題名にも ✓ を付ける
            }
            // 予定・タイマー・通知の設定が変わったら、通知を予約し直す
            .onChange(of: "\(hub.reminderKey)\(remindBeforeEnabled)\(remindLateEnabled)") { _, _ in
                Task { await hub.rescheduleReminders() }
            }
            .onChange(of: remindersEnabled) { _, enabled in
                Task {
                    guard !isGuest else { return }
                    if enabled, !(await NotificationScheduler.requestPermission()) {
                        remindersEnabled = false   // 許可されなかったらオフに戻す
                    }
                    await hub.rescheduleReminders()
                }
            }
            .onChange(of: autoTimerEnabled) { _, _ in hub.checkAutoTimer() }
            // アプリが前面に戻った/裏に回ったとき
            .onChange(of: scenePhase) { _, phase in
                hub.isActive = phase == .active
                switch phase {
                case .active:
                    OpenMotion.shared.returned()
                    guard !isGuest else { return }
                    // 開き直したら、ウィジェットでのチェックを取りこみ、日付の変化を確認して同期する
                    hub.applyWidgetToggles()
                    hub.applyWidgetTimerEvents()
                    hub.requestTimerSync()
                    store.refreshToday()
                    store.requestSync()
                    hub.screenTime.refresh()
                    hub.checkAutoTimer()
                case .inactive:
                    store.saveReflectionIfNeeded()
                case .background:
                    OpenMotion.shared.left()
                    // 閉じる前に、書きかけのふりかえりを保存する
                    store.saveReflectionIfNeeded()
                @unknown default:
                    break
                }
            }
            // ウィジェットのボタンでタイマーが一時停止・終了されたとき
            .onReceive(NotificationCenter.default.publisher(for: .studyTimerChangedFromWidget)) { _ in
                hub.applyWidgetTimerEvents()
            }
            // Anki の予定の時間に Anki タブで勉強していて、アプリを閉じたとき:
            // 勉強のタイマーが動いていなければ、自動の集中モードを終える(ほかのアプリを開けるように)
            .onReceive(NotificationCenter.default.publisher(for: .ankiStudyLeftApp)) { _ in
                let studying = timer.activeTimers.contains { StudyKind.isStudy(subject: $0.subject, title: $0.title) }
                guard !studying else { return }
                hub.screenTime.refresh()
                hub.screenTime.endAutoByUser()
            }
            // 電波がつながった/切れたとき(つながった瞬間に、たまっていた変更を送る)
            .onChange(of: hub.network.isOnline) { _, online in
                store.setOnline(online)
                if online { hub.requestTimerSync() }
            }
            // この端末でタイマーを変えたら(始めた・一時停止・再開・終了)、すぐサーバーへ送る
            .onChange(of: timer.timers) { _, _ in
                if !timer.dirtyItemIds.isEmpty { hub.requestTimerSync() }
            }
    }
}
