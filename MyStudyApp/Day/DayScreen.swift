import SwiftUI
import UIKit

// メインの画面: 「今→次」・目標・進み具合・予定・やること・ふりかえり・この日の記録 を表示します。
struct DayScreen: View {
    let auth: AuthStore
    @State private var store: DayStore
    @State private var showsSignOutConfirm = false
    /// ふりかえりの入力欄にカーソルがあるか(キーボードを閉じるのに使う)
    @FocusState private var isReflectionFocused: Bool
    /// 電波がつながっているかの見張り
    @State private var network = NetworkMonitor()
    /// 勉強時間のタイマー(カレンダーのタブでも使うので、外(MainTabView)で作って渡す)
    private let timer: StudyTimer
    /// 月のカレンダーを開く(カレンダーのタブへ移る)
    private let onOpenMonth: () -> Void
    /// 見本の画面か(サインインしないで見る)。サーバー・通知・アラームには何もしない
    private let isGuest: Bool
    /// 「動いているタイマー」の画面・1日のまとめ・終わる時刻・設定
    @State private var showsTimers = false
    @State private var showsSummary = false
    @State private var showsDayEnd = false
    @State private var showsSettings = false
    /// 「集中モード中」の画面
    @State private var showsFocusNow = false
    /// タイマーまでスクロールする合図(数字が増えるたびに移動する)
    @State private var scrollToTimerRequest = 0
    /// どのタイマーまで移動するか
    @State private var scrollTargetItemId: UUID?
    /// 予定を足す画面を出しているか
    @State private var showsAddItem = false
    /// 直している予定(nil なら画面を出さない)
    @State private var editingItem: PlanItem?
    /// 集中モード(スクリーンタイム)
    @State private var screenTime = ScreenTimeController()
    @State private var showsFocusSettings = false
    /// 出発ロックの「今日は出かけない」の画面
    @State private var leaveSkip: LeaveLockWindow?
    @AppStorage(AppSettings.focusDuringTimerKey) private var focusDuringTimer = true
    @AppStorage(AppSettings.focusAutoBlocksKey) private var focusAutoBlocks = true
    /// iPhone のカレンダー連携
    @AppStorage(AppSettings.calendarSyncKey) private var calendarSyncEnabled = false
    /// 表示中の日の、ほかのカレンダーの予定
    @State private var calendarEvents: [CalendarEventInfo] = []
    /// 最後にウィジェットへ渡したデータ(カレンダーの予定を足して渡し直すときに使う)
    @State private var lastWidgetSnapshot: WidgetSnapshot?
    /// 設定(端末に保存される)
    @AppStorage(AppSettings.autoTimerKey) private var autoTimerEnabled = false
    @AppStorage(AppSettings.remindersKey) private var remindersEnabled = false
    @AppStorage(AppSettings.remindBeforeKey) private var remindBeforeEnabled = false
    @AppStorage(AppSettings.remindLateKey) private var remindLateEnabled = false
    /// アプリが前面にあるか・裏に回ったか
    @Environment(\.scenePhase) private var scenePhase
    /// 画面の横幅の種類(iPad の広い画面だと .regular、iPhone の縦向きだと .compact)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    /// ログインしている人の id(タイマーをサーバーで共有するときに使う)
    private let userId: UUID
    /// 「週・月」タブのやること(予定とつなぐときの選択肢)
    private let planStore: PlanBoardStore
    /// Anki(予定の行に、答えた枚数を出す・予定にデッキを選ぶ)
    private let ankiStore: AnkiStore
    /// 仮眠アラーム(イヤホンだけで鳴らす)
    private let nap: NapAlarm
    @State private var showsNap = false
    /// アラーム(朝起きる・TAC)の設定
    @State private var showsAlarm = false
    /// 離れたら知らせる通知の設定
    @State private var showsIdleNudge = false
    /// 大きな円グラフの画面(リストの外から開く。リストの中から開くと、1回目で閉じてしまうことがあるため)
    @State private var chartDetail: DayChartDetail?
    /// 勉強のタイマーを止めたあとに出す「止めた理由」(選ばなくてもよい。数秒で消える)
    @State private var pausePrompt: PausePrompt?
    /// 表示している日の夜の睡眠(ほかの予定と同じように一覧に出す)
    @State private var daySleeps: [SleepPlan] = []
    /// 表示している日の記録(円グラフと、いちばん下の一覧で使う。DayChartSection が読みこむ)
    @State private var dayTimeline = DayTimeline.empty
    /// 上の帯(試験まで○日・次の答練・累計時間)
    @State private var targetBand = TargetBandStore()
    /// タイマーの共有の通信中か / 通信中にもう一度頼まれたか
    @State private var isSyncingTimers = false
    @State private var timerSyncAgain = false

    /// store: 予定のデータ。Anki タブからも記録を足す(円グラフ・完了のチェック)ので、外(MainTabView)で作って渡す
    init(auth: AuthStore, userId: UUID, store: DayStore, planStore: PlanBoardStore, ankiStore: AnkiStore,
         timer: StudyTimer, nap: NapAlarm, isGuest: Bool = false, onOpenMonth: @escaping () -> Void) {
        self.timer = timer
        self.nap = nap
        self.isGuest = isGuest
        self.onOpenMonth = onOpenMonth
        self.auth = auth
        self.userId = userId
        self.planStore = planStore
        self.ankiStore = ankiStore
        // @State の最初の値を、引数を使って作る書き方
        _store = State(initialValue: store)
    }

    var body: some View {
        NavigationStack {
            // ScrollViewReader: 「この行まで移動して」とスクロールを命令できるようにする入れ物
            ScrollViewReader { proxy in
            dayLists
            .toolbarBackground(Theme.bg, for: .navigationBar)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbarContent }
            .confirmationDialog("ログアウトしますか?", isPresented: $showsSignOutConfirm, titleVisibility: .visible) {
                Button("ログアウト", role: .destructive) {
                    Task { await auth.signOut() }
                }
            } message: {
                if store.pendingCount > 0 {
                    Text("まだサーバーに送れていない変更が \(store.pendingCount) 件あります。ログアウトすると、その変更は消えます。")
                }
            }
            // スクロールするとキーボードが閉じる
            .scrollDismissesKeyboard(.interactively)
            // 下に引っぱって更新(プル・トゥ・リフレッシュ)
            .refreshable { await store.sync() }
            // ※ 画面全体の「左右スワイプで日付を変える」は、予定の行のスワイプ(編集・明日へ・削除)と
            //   ぶつかって勝手に翌日へ進んでしまうのでやめた。日付は上の矢印・日付・📅 で変える
            // 画面が出たときに同期する(Claude が書きこんだ新しい予定がすぐ出るように)
            .task {
                guard !isGuest else { return }
                network.start()
                // ウィジェット用のデータが変わったら、共有フォルダに書き出す
                store.onSnapshotChanged = { snapshot in
                    lastWidgetSnapshot = snapshot
                    publishWidget(snapshot)
                }
                applyWidgetToggles()
                applyWidgetTimerEvents()
                // 仮眠アラームで寝ていた時間を、円グラフに残す(勉強時間には入れない)
                let dayStore = store
                nap.onNapEnded = { start, end in
                    Self.recordNap(from: start, to: end, store: dayStore)
                }
                store.setOnline(network.isOnline)
                store.requestSync()
                restoreLiveActivity()
                screenTime.refresh()
                checkAutoTimer()
                requestTimerSync()
                // 常時ブロックの Invidious の一覧を新しくする(1週間に1回まで)
                await screenTime.updateInvidiousList()
            }
            // 画面が出ているあいだ、30秒ごとに自動タイマーの開始・終了を確かめる
            .task {
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(30))
                    checkAutoTimer()
                    screenTime.refresh()
                    // ほかの端末(iPhone / iPad)で始めた・止めたタイマーを取りこむ
                    requestTimerSync()
                }
            }
            // 同期が終わるたびに、通知を予約しなおす(Claude が予定を変えても通知が合うように)
            .task(id: store.lastSyncSucceededAt) {
                guard !isGuest else { return }
                await DayGoalStore.shared.sync()
                if !isGuest { await targetBand.refresh(today: store.today) }
                await rescheduleReminders()
                rescheduleFocus()
                exportToCalendar()
                checkAutoTimer()
                // 起きる・家を出るアラームを、新しい予定に合わせる
                await AlarmCoordinator.shared.refreshSleeps()
                await AlarmCoordinator.shared.reschedule()
            }
            // 表示する日が変わったら、その日のカレンダーの予定を読む
            .task(id: "\(store.selectedDate)|\(calendarSyncEnabled)") {
                loadCalendarEvents()
            }
            // 表示する日の睡眠を読む(日が変わったとき・同期が終わったとき)
            .task(id: "\(store.selectedDate)|\(store.lastSyncSucceededAt?.timeIntervalSince1970 ?? 0)") {
                await loadDaySleeps()
            }
            .onChange(of: calendarSyncEnabled) { _, enabled in
                Task {
                    guard !isGuest else { return }
                    if enabled, !(await CalendarSync.requestAccess()) {
                        calendarSyncEnabled = false   // 許可されなかったらオフに戻す
                        return
                    }
                    exportToCalendar()
                    loadCalendarEvents()
                }
            }
            .onChange(of: focusAutoBlocks) { _, enabled in
                rescheduleFocus()
                // オンにしたのに、スクリーンタイムの許可や使ってよいアプリの選択がまだなら、設定画面を開く
                if enabled && !screenTime.isReady {
                    showsFocusSettings = true
                }
            }
            // 予定をチェックしたら、その予定の自動の集中モードを外す
            .onChange(of: store.doneCount) { _, _ in
                rescheduleFocus()
                exportToCalendar()   // チェックを付けたら、カレンダーの題名にも ✓ を付ける
            }
            .sheet(item: $leaveSkip) { window in
                LeaveSkipView(sessionId: window.id)
            }
            .sheet(isPresented: $showsNap) {
                NapAlarmView(nap: nap, today: .make(store: store))
            }
            .sheet(isPresented: $showsAlarm) {
                AlarmSettingsView()
            }
            .sheet(item: $chartDetail) { detail in
                DayChartDetailView(dayKey: detail.dayKey, timeline: detail.timeline)
            }
            .sheet(isPresented: $showsIdleNudge) {
                IdleNudgeSettingsView()
            }
            // 勉強のタイマーを止めたら、下に「止めた理由」を小さく出す
            .overlay(alignment: .bottom) {
                if let pausePrompt {
                    PauseReasonBar(title: pausePrompt.title) { reason in
                        store.setPauseReason(sessionId: pausePrompt.sessionId, reason: reason)
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        withAnimation { self.pausePrompt = nil }
                    } onSkip: {
                        withAnimation { self.pausePrompt = nil }
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            // 何も選ばなければ、8秒で消す(選ばなくてよい)
            .task(id: pausePrompt?.sessionId) {
                guard pausePrompt != nil else { return }
                try? await Task.sleep(for: .seconds(8))
                guard !Task.isCancelled else { return }
                withAnimation { pausePrompt = nil }
            }
            .sheet(isPresented: $showsFocusSettings, onDismiss: rescheduleFocus) {
                if DeviceKind.isMac {
                    FocusMacView()   // Mac では Apple のスクリーンタイムの部品が使えないので、説明だけの画面
                } else {
                    FocusSettingsView(screenTime: screenTime, items: store.savedItems(on: store.today))
                }
            }
            // 予定を足す画面
            .sheet(isPresented: $showsAddItem) {
                PlanItemEditor(store: store, planStore: planStore, ankiStore: ankiStore, item: nil)
            }
            // 予定を直す画面
            .sheet(item: $editingItem) { item in
                PlanItemEditor(store: store, planStore: planStore, ankiStore: ankiStore, item: item)
            }
            .sheet(isPresented: $showsTimers) {
                TimersScreen(store: store, timer: timer,
                             onTogglePause: { togglePause($0) },
                             onStop: { stopTimer($0, markDone: $1) },
                             onStart: { startTimer(for: $0, isAuto: false) })
            }
            .sheet(isPresented: $showsSummary) { DaySummaryView(store: store, timer: timer) }
            .sheet(isPresented: $showsDayEnd) { DayEndEditor(dayKey: store.selectedDate) }
            .sheet(isPresented: $showsFocusNow) {
                FocusNowView(screenTime: screenTime,
                             item: NowNext.compute(items: store.upcomingItems(days: 0), nowMinutes: DayKey.minutesOfDay(Date())).current) {
                    screenTime.endNow()
                }
            }
            .sheet(isPresented: $showsSettings) { AppSettingsView(isGuest: isGuest) }
            // 「今日の終わり」のウィジェットの帯に、今日の記録を渡す
            .onChange(of: dayTimeline) { _, timeline in
                guard !isGuest, store.isToday else { return }
                PaceWidgetStore.update { snapshot in
                    snapshot.dayKey = store.today
                    snapshot.records = timeline.segments
                        .filter { $0.subject != DayTimeline.awaySubject && $0.subject != StudyKind.sleepSubject }
                        .map { .init(start: Int($0.startMinute), end: Int($0.endMinute), subject: $0.subject) }
                }
            }
            // 予定・タイマーが変わったら、「10分ずれたら知らせる」通知を予約し直す
            .onChange(of: reminderKey) { _, _ in Task { await rescheduleReminders() } }
            .onChange(of: remindersEnabled) { _, enabled in
                Task {
                    guard !isGuest else { return }
                    if enabled, !(await NotificationScheduler.requestPermission()) {
                        remindersEnabled = false   // 許可されなかったらオフに戻す
                    }
                    await rescheduleReminders()
                }
            }
            .onChange(of: autoTimerEnabled) { _, _ in
                checkAutoTimer()
            }
            // 夜の 0:00 をまたいだら、「今日」を新しい日付に進める
            // (id: に今日の日付を渡しているので、日付が変わるたびに次の 0:00 を待ち直す)
            .task(id: store.today) {
                let seconds = DayKey.secondsUntilNextDay()
                try? await Task.sleep(for: .seconds(seconds + 1))
                if !Task.isCancelled {
                    store.refreshToday()
                }
            }
            // アプリが前面に戻った/裏に回ったとき
            .onChange(of: scenePhase) { _, phase in
                switch phase {
                case .active:
                    // 開き直したら、ウィジェットでのチェックを取りこみ、日付の変化を確認して同期する
                    applyWidgetToggles()
                    applyWidgetTimerEvents()
                    requestTimerSync()
                    store.refreshToday()
                    store.requestSync()
                    screenTime.refresh()
                    loadCalendarEvents()
                    checkAutoTimer()
                case .inactive, .background:
                    // 閉じる前に、書きかけのふりかえりを保存する
                    store.saveReflectionIfNeeded()
                @unknown default:
                    break
                }
            }
            // ウィジェットのボタンでタイマーが一時停止・終了されたとき
            .onReceive(NotificationCenter.default.publisher(for: .studyTimerChangedFromWidget)) { _ in
                applyWidgetTimerEvents()
            }
            // Anki の予定の時間に Anki タブで勉強していて、アプリを閉じたとき:
            // 勉強のタイマーが動いていなければ、自動の集中モードを終える(ほかのアプリを開けるように)
            .onReceive(NotificationCenter.default.publisher(for: .ankiStudyLeftApp)) { _ in
                let studying = timer.activeTimers.contains { StudyKind.isStudy(subject: $0.subject, title: $0.title) }
                guard !studying else { return }
                screenTime.refresh()
                screenTime.endAutoByUser()
            }
            // 電波がつながった/切れたとき(つながった瞬間に、たまっていた変更を送る)
            .onChange(of: network.isOnline) { _, online in
                store.setOnline(online)
                if online { requestTimerSync() }
            }
            // この端末でタイマーを変えたら(始めた・一時停止・再開・終了)、すぐサーバーへ送る
            .onChange(of: timer.timers) { _, _ in
                if !timer.dirtyItemIds.isEmpty { requestTimerSync() }
            }
            // 長押しでタイマーを始めたら、いちばん上のタイマーまで移動する
            .onChange(of: scrollToTimerRequest) { _, _ in
                Task { @MainActor in
                    // タイマーの欄が画面に作られるのを少し待ってから移動する
                    try? await Task.sleep(for: .milliseconds(80))
                    withAnimation(.easeInOut) {
                        if let itemId = scrollTargetItemId {
                            proxy.scrollTo(Self.timerRowID(itemId), anchor: .top)
                        }
                    }
                }
            }
            }
        }
        // この画面が閉じられたら(ログアウト)、同期を止める
        .onAppear { store.setActive(true) }
        .onDisappear { store.setActive(false) }
    }

    // MARK: - 仮眠の記録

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

    // MARK: - 画面の並べ方(iPhone は1列、iPad は2列)

    /// iPhone: 1列に全部ならべる。
    /// iPad(横幅が広いとき): 左に「終わる時刻・タイマー・今→次・予定」、右に「グラフ・目標・進み具合・カレンダー・ふりかえり・この日の記録」。
    @ViewBuilder
    private var dayLists: some View {
        if horizontalSizeClass == .regular {
            // GeometryReader: 画面の幅を読みとる入れ物(右の列の幅を決めるのに使う)
            GeometryReader { geometry in
                HStack(spacing: 0) {
                    List {
                        Group {
                            heroSection
                            targetBandSection
                            NapStatusRows(nap: nap)
                            syncStatusSection
                            focusSection
                            timerSection
                            nowNextSection
                            itemSections
                        }
                        .listRowBackground(Theme.card)
                    }
                    .themedList()
                    Rectangle().fill(Theme.line).frame(width: 1)
                    List {
                        Group {
                            chartSection
                            progressSection
                            goalSection
                            calendarEventsSection
                            reflectionSection
                            recordSection
                        }
                        .listRowBackground(Theme.card)
                    }
                    .themedList()
                    // 右の列は画面の4割くらい(広すぎず狭すぎず)
                    .frame(width: min(460, max(320, geometry.size.width * 0.42)))
                }
            }
            .background(Theme.bg)
        } else {
            List {
                Group {
                    heroSection
                    targetBandSection
                    NapStatusRows(nap: nap)
                    syncStatusSection
                    focusSection
                    timerSection
                    nowNextSection
                    chartSection
                    itemSections
                    progressSection
                    goalSection
                    calendarEventsSection
                    reflectionSection
                    recordSection
                }
                .listRowBackground(Theme.card)
            }
            .listSectionSpacing(14)
            .themedList()
        }
    }

    /// いちばん上: 今日が終わる時刻(ほかの日は、その日のまとめを開くボタン)
    @ViewBuilder
    private var heroSection: some View {
        Section {
            if store.isToday {
                DayHero(store: store, timer: timer, onOpenSummary: { showsSummary = true }, onOpenGoal: { showsDayEnd = true })
            } else if store.selectedDate < store.today {
                Button("この日のまとめを見る") { showsSummary = true }
                    .buttonStyle(OutlineButtonStyle(height: 44))
                    .padding(.horizontal, 6)
            }
        }
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))
        .listRowSeparator(.hidden)
    }

    /// いちばん上の帯(今日を表示しているときだけ)
    @ViewBuilder
    private var targetBandSection: some View {
        if store.isToday, let data = targetBand.data {
            TargetBandSection(data: data, today: store.today)
        }
    }

    /// 「今 → 次」は、今日を表示しているときだけ出す
    @ViewBuilder
    private var nowNextSection: some View {
        if store.isToday && !store.blocks.isEmpty {
            Section {
                NowNextCard(
                    items: store.items + sleepItems,
                    calendarEvents: store.selectedDate == store.today ? calendarEvents : [],
                    runningItemIds: Set(timer.timers.map(\.itemId)),
                    onStartTimer: { startTimer(for: $0, isAuto: false) }
                )
            }
        }
    }

    /// 終わった日(昨日より前)だけ、勉強した時間帯の円グラフを出す(その日が終わるまでは出さない)
    @ViewBuilder
    private var chartSection: some View {
        if store.selectedDate <= store.today {
            // 今日の分は、タイマーを止めて同期するたびに描き直す
            DayChartSection(dayKey: store.selectedDate, timeline: $dayTimeline, plans: store.blocks, refreshKey: store.lastSyncSucceededAt,
                            sampleSessions: store.sampleSessions,
                            onOpenDetail: { chartDetail = $0 })
        }
    }

    /// 何時から何時まで何をしたかの一覧(行が多いので、いちばん下に出す)
    @ViewBuilder
    private var recordSection: some View {
        if store.selectedDate <= store.today {
            DayRecordSection(timeline: dayTimeline)
        }
    }

    /// 表示している日の夜の睡眠を、予定の1行の形にしたもの
    private var sleepItems: [PlanItem] {
        daySleeps.filter { $0.night == store.selectedDate }.map { $0.asPlanItem() }
    }

    /// 予定(時間つき)に睡眠を混ぜて、時刻順に並べたもの
    private var blocksWithSleep: [PlanItem] {
        (store.blocks + sleepItems).sorted {
            ($0.startMinutes ?? 0, $0.sortOrder) < ($1.startMinutes ?? 0, $1.sortOrder)
        }
    }

    /// 表示している日の睡眠を読む(読めなければ、端末に取っておいた分)
    private func loadDaySleeps() async {
        guard !isGuest else { return }
        let night = store.selectedDate
        if let sleeps = await loadSleeps(fromNight: night, toNight: night) {
            daySleeps = sleeps
        }
    }

    // MARK: - 上のバー(日付の切り替えとメニュー)

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button {
                store.goToPreviousDay()
            } label: {
                Image(systemName: "chevron.left")
            }
            .accessibilityLabel("前の日")
        }

        // まん中: 日付。タップすると今日に戻る
        ToolbarItem(placement: .principal) {
            Button {
                store.goToToday()
            } label: {
                VStack(spacing: 0) {
                    Text(DayKey.displayText(store.selectedDate))
                        .font(.headline)
                        .fixedSize()
                    if let label = DayKey.relativeLabel(store.selectedDate, today: store.today) {
                        Text(label)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityHint("タップすると今日に戻ります")
        }

        ToolbarItemGroup(placement: .topBarTrailing) {
            Button {
                store.goToNextDay()
            } label: {
                Image(systemName: "chevron.right")
            }
            .accessibilityLabel("次の日")

            Button {
                showsAddItem = true
            } label: {
                Image(systemName: "plus")
            }
            .accessibilityLabel("予定を足す")

            Menu {
                // 自動タイマーは使わないので、メニューには「予定の時間に自動で集中モード」を出す
                // (自動タイマーの設定はオフのまま残る)
                Button("設定(終わる時刻・通知・AI)…", systemImage: "gearshape") {
                    showsSettings = true
                }
                Button("月のカレンダー", systemImage: "calendar", action: onOpenMonth)
                Toggle(isOn: $focusAutoBlocks) {
                    Label("予定の時間に自動で集中モード", systemImage: "lock.fill")
                }
                Toggle(isOn: $remindersEnabled) {
                    Label("開始時刻に通知", systemImage: "bell")
                }
                Toggle(isOn: $calendarSyncEnabled) {
                    Label("カレンダーと連携", systemImage: "calendar.badge.clock")
                }
                Button("アラーム(起きる・TAC)…", systemImage: "alarm") {
                    showsAlarm = true
                }
                Button("仮眠アラーム(イヤホン)…", systemImage: "bed.double") {
                    showsNap = true
                }
                Button("集中モード(スクリーンタイム)…", systemImage: "lock.shield") {
                    showsFocusSettings = true
                }
                Button("離れたら知らせる…", systemImage: "bell.and.waves.left.and.right") {
                    showsIdleNudge = true
                }
                if store.selectedDate <= store.today {
                    Button("1日のまとめ…", systemImage: "text.badge.checkmark") { showsSummary = true }
                }
                Divider()
                if !store.isToday {
                    Button("今日に戻る", systemImage: "calendar") {
                        store.goToToday()
                    }
                }
                if !isGuest {
                    Button("ログアウト", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                        showsSignOutConfirm = true
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .accessibilityLabel("メニュー")
        }

        // キーボードの上に「完了」ボタンを出す
        ToolbarItemGroup(placement: .keyboard) {
            Spacer()
            Button("完了") { isReflectionFocused = false }
        }
    }

    // MARK: - タイマー

    /// タイマーのカードの目印(スクロールで移動するときに使う)
    private static func timerRowID(_ itemId: UUID) -> String { "timer-\(itemId.uuidString)" }

    /// 動いているタイマーのカード(いくつでも並ぶ)
    @ViewBuilder
    private var timerSection: some View {
        ForEach(timer.timers, id: \.itemId) { running in
            Section {
                TimerCard(running: running, item: store.anyItem(id: running.itemId),
                          onTogglePause: { togglePause(running.itemId) },
                          onStop: { stopTimer(running.itemId, markDone: $0) })
                    .padding(.vertical, 6)
                    .id(Self.timerRowID(running.itemId))
            }
        }
        if !timer.timers.isEmpty {
            Section {
                Button("動いているタイマー \(timer.timers.count)つを見る・足す") { showsTimers = true }
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Theme.text)
                    .frame(maxWidth: .infinity)
            }
            .listRowBackground(Theme.card)
        }
    }

    /// タイマーを始める(ライブアクティビティも出す)
    private func startTimer(for item: PlanItem, isAuto: Bool) {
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
        showLiveActivity(for: running)
        updateFocusForTimers()
    }

    /// タイマー中の集中モード: 動いているタイマーが1つでもあればかけ、全部止まったら外す
    private func updateFocusForTimers() {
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
    private func currentActualMinutes(of item: PlanItem) -> Int {
        let latest = store.items.first { $0.id == item.id }
            ?? store.upcomingItems(days: 0).first { $0.id == item.id }
            ?? item
        return latest.actualMinutes ?? 0
    }

    /// 一時停止 ⇄ 再開
    private func togglePause(_ itemId: UUID) {
        guard let running = timer.timer(for: itemId) else { return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        if running.isPaused {
            timer.resume(itemId: itemId, now: Date())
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
    private func stopTimer(_ itemId: UUID, markDone: Bool, reason: String? = nil) {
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
    private func askPauseReason(_ session: StudySession?) {
        guard let session, StudyKind.isStudy(subject: session.subject, title: session.title) else { return }
        withAnimation { pausePrompt = PausePrompt(sessionId: session.id, title: session.title) }
    }

    // MARK: - タイマーの共有(iPhone と iPad)

    /// タイマーをサーバーと合わせる(通信中に頼まれたら、終わってからもう一度)
    private func requestTimerSync() {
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
    private func applyTimerChanges(_ changes: TimerRemoteChanges) {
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
    private func applyWidgetToggles() {
        let toggles = SharedStore.takePendingToggles()
        let studyIds = Set(store.items.filter(\.isStudy).map(\.id))
        if toggles.contains(where: { $0.done && studyIds.contains($0.itemId) }) {
            screenTime.endAutoByUser()
        }
        store.applyWidgetToggles(toggles)
    }

    /// ウィジェットのボタンで変わったタイマーを読み直し、止めた区間・勉強時間を記録に取りこむ
    private func applyWidgetTimerEvents() {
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
    private func checkAutoTimer() {
        // 自動で始めたタイマーは、設定に関係なく終了時刻で止める
        for itemId in timer.itemIdsToAutoStop(now: Date()) {
            stopTimer(itemId, markDone: false, reason: "auto")
        }
        guard autoTimerEnabled, scenePhase == .active else { return }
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
    private func showLiveActivity(for running: RunningTimer) {
        guard !isGuest, UserDefaults.standard.object(forKey: AppSettings.liveActivityKey) as? Bool ?? true else { return }
        let todayItems = store.upcomingItems(days: 0)
        let startedMinutes = DayKey.minutesOfDay(running.startedAt)
        let next = NowNext.compute(items: todayItems, nowMinutes: startedMinutes).next
        let nextStart = next.flatMap { item in
            item.startMinutes.flatMap { DayKey.date(dayKey: item.date, minutes: $0) }
        }
        let planned = store.anyItem(id: running.itemId).map(PaceMath.planned) ?? 0
        let dayEnd = store.pace(timer: timer, now: Date(), dayKey: store.today)
        LiveActivityController.start(running, nextTitle: next?.title, nextStart: nextStart,
                                     plannedMinutes: planned > 0 ? planned : nil,
                                     dayEnd: dayEnd.projectedEnd.flatMap { DayKey.date(dayKey: store.today, minutes: $0) },
                                     lateMinutes: dayEnd.lateMinutes)
    }

    /// アプリを開き直したとき、タイマーが動いているのにライブアクティビティが消えていたら出し直す
    private func restoreLiveActivity() {
        for running in timer.timers where !LiveActivityController.isShowing(itemId: running.itemId) {
            showLiveActivity(for: running)
        }
    }

    // MARK: - カレンダー連携

    /// 今日から7日分の予定ブロックを「MyStudy」カレンダーに書き出す
    private func exportToCalendar() {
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
    private func loadSleeps(fromNight: String, toNight: String) async -> [SleepPlan]? {
        do {
            let sleeps = try await RemoteAPI().fetchSleeps(fromNight: fromNight, toNight: toNight)
            SleepCache.save(sleeps)
            return sleeps
        } catch {
            return SleepCache.load()?.filter { $0.night >= fromNight && $0.night <= toNight }
        }
    }

    private func loadCalendarEvents() {
        guard !isGuest else { return }
        calendarEvents = calendarSyncEnabled ? CalendarSync.events(on: store.selectedDate) : []
        // カレンダーの予定が変わったかもしれないので、ウィジェットにも渡し直す
        if let lastWidgetSnapshot {
            publishWidget(lastWidgetSnapshot)
        }
    }

    /// ウィジェットにデータを渡す。カレンダー連携がオンなら、その日のカレンダーの予定(時間のあるもの)も足す。
    /// ウィジェットは、予定が無い時間の「今」にカレンダーの予定(例: 授業の「化学」)を出す
    private func publishWidget(_ snapshot: WidgetSnapshot) {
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

    /// ほかのカレンダー(学校・Google など)の予定
    @ViewBuilder
    private var calendarEventsSection: some View {
        if !calendarEvents.isEmpty {
            Section("カレンダーの予定") {
                ForEach(calendarEvents) { event in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(event.isAllDay
                             ? "終日"
                             : "\(TimeOfDay.text(DayKey.minutesOfDay(event.start)))〜\(TimeOfDay.text(DayKey.minutesOfDay(event.end)))")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(event.title)
                            Text(event.calendarTitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    /// 予定ブロックの自動の集中モードを登録しなおす
    private func rescheduleFocus() {
        guard !isGuest else { return }
        screenTime.rescheduleBlocks(items: store.upcomingItems(days: 1), enabled: focusAutoBlocks)
    }

    /// 集中モード中のお知らせ
    @ViewBuilder
    private var focusSection: some View {
        LeaveLockSection { leaveSkip = $0 }
        if let until = screenTime.activeUntil {
            Section {
                Button { showsFocusNow = true } label: {
                    HStack {
                        Label("集中モード中", systemImage: "lock.fill")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(Color.appYellow)
                        Spacer()
                        Text("\(ClockText.text(DayKey.minutesOfDay(until))) まで")
                            .font(.system(size: 13).monospacedDigit())
                            .foregroundStyle(Theme.secondary)
                        Image(systemName: "chevron.right").font(.caption2).foregroundStyle(Theme.dim)
                    }
                }
            }
        }
    }

    /// 通知を予約し直すきっかけ(設定・動いているタイマー・チェック・予定の時刻)
    private var reminderKey: String {
        let timers = timer.timers.map { "\($0.itemId)\($0.isPaused)\($0.startedAt.timeIntervalSince1970)" }.joined()
        return "\(remindBeforeEnabled)\(remindLateEnabled)\(timers)\(store.doneCount)\(store.items.map { $0.startTime ?? "" }.joined())"
    }

    /// 通知を予約しなおす(オフなら全部消す)
    private func rescheduleReminders() async {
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

    // MARK: - 同期の状態(オフラインやエラーのお知らせ)

    @ViewBuilder
    private var syncStatusSection: some View {
        switch store.syncProblem {
        case .offline:
            Section {
                Label {
                    Text(store.pendingCount > 0
                         ? "オフラインです。\(store.pendingCount) 件の変更は端末に保存してあり、つながったら自動で送ります。"
                         : "オフラインです。端末に保存してある予定を表示しています。")
                } icon: {
                    Image(systemName: "wifi.slash")
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
        case .failed(let message):
            Section {
                Label("同期できませんでした。変更は端末に保存してあります。\n\(message)", systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.appRed)
            }
        case nil:
            EmptyView()
        }
    }

    // MARK: - 1日の目標

    @ViewBuilder
    private var goalSection: some View {
        if let goal = store.day?.goal, !goal.isEmpty {
            Section("目標") {
                Text(goal)
                    .font(.headline)
            }
        }
        // Claude からのひとこと(前日の反省への返事・その日の注意点など)
        if let note = store.day?.coachNote, !note.isEmpty {
            Section {
                Text(note)
                    .font(.subheadline)
                    .textSelection(.enabled)
            } header: {
                Label("Claude より", systemImage: "bubble.left.and.text.bubble.right")
            }
            .listRowBackground(Theme.yellowFill)
        }
    }

    // MARK: - 進み具合(例: 4/9 完了)

    @ViewBuilder
    private var progressSection: some View {
        if store.totalCount > 0 {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("\(store.doneCount)/\(store.totalCount) 完了")
                            .font(.headline.monospacedDigit())
                        Spacer()
                        if store.doneCount == store.totalCount {
                            Label("全部おわり!", systemImage: "party.popper")
                                .font(.subheadline)
                                .foregroundStyle(.appGreen)
                        }
                    }
                    ProgressView(value: Double(store.doneCount), total: Double(store.totalCount))
                }
                .padding(.vertical, 4)
            }
        }
    }

    // MARK: - 予定とやること

    @ViewBuilder
    private var itemSections: some View {
        if store.isWaitingForFirstLoad {
            Section {
                HStack {
                    Spacer()
                    ProgressView("読み込み中…")
                    Spacer()
                }
            }
        } else if store.items.isEmpty && sleepItems.isEmpty && !store.hasPulledSelectedDate {
            // 端末にデータが無く、サーバーからも読めていない(オフラインなど)
            Section {
                ContentUnavailableView(
                    "まだ読みこめていません",
                    systemImage: "icloud.slash",
                    description: Text("電波がつながると、この日の予定を読みこみます。")
                )
            }
        } else if store.items.isEmpty && sleepItems.isEmpty {
            Section {
                ContentUnavailableView(
                    "予定がありません",
                    systemImage: "calendar.badge.plus",
                    description: Text("Claude に予定を作ってもらうと、ここに表示されます。")
                )
            }
        } else {
            let blocks = blocksWithSleep
            if !blocks.isEmpty {
                Section("予定") {
                    ForEach(blocks) { item in
                        itemRow(item)
                    }
                }
            }
            if !store.tasks.isEmpty {
                Section("やること") {
                    ForEach(store.tasks) { item in
                        itemRow(item)
                    }
                }
            }
        }
    }

    private func itemRow(_ item: PlanItem) -> some View {
        ItemRow(
            item: item,
            side: sideText(item),
            onToggle: { toggle(item) },
            onLongPress: { startTimerByLongPress(item) },
            isTimerRunning: timer.timer(for: item.id) != nil,
            ankiText: ankiText(item)
        )
        // 左へスワイプすると出るボタン
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            // 睡眠の行は、ここでは直せない(Claude が sleep_plans で決める)
            if !item.isSleep {
            if store.canDelete(item) {
                Button("削除", systemImage: "trash", role: .destructive) {
                    store.deleteItem(item)
                }
            }
            Button("明日へ", systemImage: "arrow.turn.down.right") {
                store.moveToTomorrow(item)
            }
            .tint(.appYellow)
            Button("編集", systemImage: "pencil") {
                editingItem = item
            }
            .tint(.appBlue)
            }
        }
    }

    /// 行の右に出す文字。勉強したら「42分 / 90分」、まだなら「11:05から 90分」(おくれていれば、このままなら始まる時刻)
    private func sideText(_ item: PlanItem) -> String? {
        let planned = PaceMath.planned(item)
        guard planned > 0 else { return nil }
        if let running = timer.timer(for: item.id) {
            return "\(Int(running.displaySeconds(now: Date()) / 60))分 / \(planned)分"
        }
        if let actual = item.actualMinutes, actual > 0 { return "\(actual)分 / \(planned)分" }
        guard store.isToday, !item.done,
              let entry = store.pace(timer: timer, now: Date()).entries.first(where: { $0.id == item.id }),
              entry.state == .waiting, entry.shift > 0 else { return "\(planned)分" }
        return "\(ClockText.text(entry.start))から \(planned)分"
    }

    /// Anki の予定の行に出す「論点 12/30枚」(今日でない予定は「論点 30枚」だけ)。枚数の決まっていない予定は nil
    private func ankiText(_ item: PlanItem) -> String? {
        guard let targets = item.ankiTargets, !targets.isEmpty else { return nil }
        if let progress = ankiStore.planProgress[item.id] { return progress.text }
        return targets.map(\.text).joined(separator: "・")
    }

    /// 長押しでタイマー開始。ほかのタイマーは止めずに、いっしょに動かす
    private func startTimerByLongPress(_ item: PlanItem) {
        // その予定のタイマーがもうあれば、新しく始めずに、そのタイマーまで移動するだけ
        if timer.timer(for: item.id) == nil {
            UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
            startTimer(for: item, isAuto: false)
        }
        scrollTargetItemId = item.id
        scrollToTimerRequest += 1   // 数字が変わると、上の onChange が動いてタイマーまで移動する
    }

    private func toggle(_ item: PlanItem) {
        // 睡眠はチェックしない(長押しでタイマーを使って、実際に寝た時間を測る)
        guard !item.isSleep else { return }
        // 勉強の予定を「完了」にしたら、自動の集中モードを終える(押したほうを優先。次の予定の時間にまた入る)
        if !item.done && item.isStudy {
            screenTime.endAutoByUser()
        }
        // タップしたときに「コツッ」と軽く振動させる
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        store.toggle(item)
    }

    // MARK: - ふりかえり

    @ViewBuilder
    private var reflectionSection: some View {
        Section("ふりかえり") {
            // axis: .vertical で、文字が増えると下に伸びる入力欄になる
            TextField("今日はどうだった?", text: $store.reflectionDraft, axis: .vertical)
                .lineLimit(3...12)
                .focused($isReflectionFocused)

            if store.isReflectionDirty {
                Button("保存") {
                    isReflectionFocused = false
                    store.saveReflection()
                }
            } else if !store.savedReflection.isEmpty {
                Label("保存済み", systemImage: "checkmark")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
