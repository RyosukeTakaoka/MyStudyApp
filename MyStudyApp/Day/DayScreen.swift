import SwiftUI
import UIKit

// メインの画面: 「今→次」・目標・進み具合・予定・やること・ふりかえり・この日の記録 を表示します。
struct DayScreen: View {
    let auth: AuthStore
    @State private var store: DayStore
    /// タイマーとそのまわりの係(どのタブを見ていても動く)
    private let hub: TimerHub
    @State private var showsSignOutConfirm = false
    /// ふりかえりの入力欄にカーソルがあるか(キーボードを閉じるのに使う)
    @FocusState private var isReflectionFocused: Bool
    /// 月のカレンダーを開く(カレンダーのタブへ移る)
    private let onOpenMonth: () -> Void
    /// 今週のふりかえりを開く(ふりかえりのタブへ移る)
    private let onOpenWeek: () -> Void
    /// 開いたときの動き(false のあいだは、動きが始まる前の形)
    @State private var shown = !OpenMotion.shared.willPlay(.day)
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
    private var timer: StudyTimer { hub.timer }
    private var nap: NapAlarm { hub.nap }
    /// 集中モード(スクリーンタイム)
    private var screenTime: ScreenTimeController { hub.screenTime }
    @State private var showsFocusSettings = false
    /// 出発ロックの「今日は出かけない」の画面
    @State private var leaveSkip: LeaveLockWindow?
    @AppStorage(AppSettings.focusAutoBlocksKey) private var focusAutoBlocks = true
    /// iPhone のカレンダー連携
    @AppStorage(AppSettings.calendarSyncKey) private var calendarSyncEnabled = false
    /// 表示中の日の、ほかのカレンダーの予定
    @State private var calendarEvents: [CalendarEventInfo] = []
    /// 設定(端末に保存される)
    @AppStorage(AppSettings.remindersKey) private var remindersEnabled = false
    /// アプリが前面にあるか・裏に回ったか
    @Environment(\.scenePhase) private var scenePhase
    /// 画面の横幅の種類(iPad の広い画面だと .regular、iPhone の縦向きだと .compact)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    /// 「ふりかえり」タブのやること(予定とつなぐときの選択肢)
    private let planStore: PlanBoardStore
    /// Anki(予定の行に、答えた枚数を出す・予定にデッキを選ぶ)
    private let ankiStore: AnkiStore
    @State private var showsNap = false
    /// アラーム(朝起きる・TAC)の設定
    @State private var showsAlarm = false
    /// 離れたら知らせる通知の設定
    @State private var showsIdleNudge = false
    /// 大きな円グラフの画面(リストの外から開く。リストの中から開くと、1回目で閉じてしまうことがあるため)
    @State private var chartDetail: DayChartDetail?
    /// 表示している日の夜の睡眠(ほかの予定と同じように一覧に出す)
    @State private var daySleeps: [SleepPlan] = []
    /// 表示している日の記録(円グラフと、いちばん下の一覧で使う。DayChartSection が読みこむ)
    @State private var dayTimeline = DayTimeline.empty
    @State private var isTimelineLoading = true
    /// store: 予定のデータ。Anki タブからも記録を足す(円グラフ・完了のチェック)ので、外(MainTabView)で作って渡す
    init(auth: AuthStore, hub: TimerHub, planStore: PlanBoardStore, ankiStore: AnkiStore,
         onOpenMonth: @escaping () -> Void, onOpenWeek: @escaping () -> Void) {
        self.hub = hub
        self.isGuest = hub.isGuest
        self.onOpenMonth = onOpenMonth
        self.onOpenWeek = onOpenWeek
        self.auth = auth
        self.planStore = planStore
        self.ankiStore = ankiStore
        // @State の最初の値を、引数を使って作る書き方
        _store = State(initialValue: hub.store)
    }

    var body: some View {
        NavigationStack {
            // ScrollViewReader: 「この行まで移動して」とスクロールを命令できるようにする入れ物
            ScrollViewReader { proxy in
            dayLists
            .toolbarBackground(Theme.bg, for: .navigationBar)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbarContent }
            .alert("ログアウトしますか?", isPresented: $showsSignOutConfirm) {
                Button("ログアウト", role: .destructive) {
                    Task { await auth.signOut() }
                }
                Button("キャンセル", role: .cancel) {}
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
            // その日の記録を読む。今日の分は、タイマーを止めて同期するたびに読み直す
            .modifier(DayTimelineLoader(dayKey: store.selectedDate, refreshKey: store.lastSyncSucceededAt, sampleSessions: store.sampleSessions,
                                        timeline: $dayTimeline, isLoading: $isTimelineLoading))
            // 表示する日が変わったら、その日のカレンダーの予定を読む
            .task(id: "\(store.selectedDate)|\(calendarSyncEnabled)|\(hub.calendarVersion)") {
                loadCalendarEvents()
            }
            // 表示する日の睡眠を読む(日が変わったとき・同期が終わったとき)
            .task(id: "\(store.selectedDate)|\(store.lastSyncSucceededAt?.timeIntervalSince1970 ?? 0)") {
                await loadDaySleeps()
            }
            .onChange(of: focusAutoBlocks) { _, enabled in
                // オンにしたのに、スクリーンタイムの許可や使ってよいアプリの選択がまだなら、設定画面を開く
                if enabled && !screenTime.isReady {
                    showsFocusSettings = true
                }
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
            .sheet(isPresented: $showsFocusSettings, onDismiss: hub.rescheduleFocus) {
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
                             onTogglePause: { hub.togglePause($0) },
                             onStop: { hub.stopTimer($0, markDone: $1) },
                             onStart: { hub.startTimer(for: $0, isAuto: false) })
            }
            .sheet(isPresented: $showsSummary) { DaySummaryView(store: store, timer: timer, onOpenWeek: onOpenWeek) }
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
            // アプリが前に戻ったら、iPhone のカレンダーの予定を読み直す
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { loadCalendarEvents() }
            }
            .playsOpenMotion(.day, shown: $shown)
            .overlay(alignment: .bottom) { PauseReasonOverlay(hub: hub) }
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
                            statsSection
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
                    itemSections
                    statsSection
                    chartSection
                    progressSection
                    goalSection
                    calendarEventsSection
                    reflectionSection
                    recordSection
                }
                .listRowBackground(Theme.card)
            }
            .listSectionSpacing(14)
            .contentMargins(.top, 4, for: .scrollContent)
            .themedList()
        }
    }

    /// いちばん上: 今日が終わる時刻(ほかの日は、その日のまとめを開くボタン)
    @ViewBuilder
    private var heroSection: some View {
        Section {
            if store.isToday {
                DayHero(store: store, timer: timer, shown: shown, onOpenSummary: { showsSummary = true }, onOpenGoal: { showsDayEnd = true })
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
        if store.isToday, let data = hub.targetBand.data {
            TargetBandSection(data: data, today: store.today)
        }
    }

    /// 「今 → 次」は、今日を表示しているときだけ出す
    @ViewBuilder
    private var nowNextSection: some View {
        // タイマーが動いているあいだは、上のタイマーのカードと、下の青い行が「今」を出しているので、くり返さない
        if store.isToday && !store.blocks.isEmpty && timer.activeTimers.isEmpty {
            Section {
                NowNextCard(
                    items: store.items + sleepItems,
                    calendarEvents: store.selectedDate == store.today ? calendarEvents : [],
                    runningItemIds: Set(timer.timers.map(\.itemId)),
                    onStartTimer: { hub.startAndOpen($0, from: $1) }
                )
            }
        }
    }

    /// 終わった日(昨日より前)だけ、勉強した時間帯の円グラフを出す(その日が終わるまでは出さない)
    @ViewBuilder
    private var chartSection: some View {
        if store.selectedDate <= store.today {
            DayChartSection(dayKey: store.selectedDate, timeline: dayTimeline, isLoading: isTimelineLoading, plans: store.blocks,
                            onOpenDetail: { chartDetail = $0 })
        }
    }

    /// 勉強した時間・離れていた時間・科目ごとの時間(大きな数字のカード)
    @ViewBuilder
    private var statsSection: some View {
        if store.selectedDate <= store.today {
            DayStatsSection(dayKey: store.selectedDate, timeline: dayTimeline, plans: store.blocks)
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
        if let sleeps = await hub.loadSleeps(fromNight: night, toNight: night) {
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
                Menu("画面の明るさ", systemImage: "circle.lefthalf.filled") { AppearancePicker() }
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
                          onTogglePause: { hub.togglePause(running.itemId) },
                          onStop: { hub.stopTimer(running.itemId, markDone: $0) },
                          onOpen: { hub.open(running.itemId) })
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

    // MARK: - カレンダー連携

    private func loadCalendarEvents() {
        guard !isGuest else { return }
        calendarEvents = calendarSyncEnabled ? CalendarSync.events(on: store.selectedDate) : []
        hub.republishWidget()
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
                            .foregroundStyle(Color.appNow)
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
            .listRowBackground(Theme.currentFill)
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
                                .foregroundStyle(.appDone)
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
            let pace = store.isToday ? store.pace(timer: timer, now: Date()) : nil
            if !blocks.isEmpty {
                Section("予定") {
                    ForEach(Array(blocks.enumerated()), id: \.element.id) { index, item in
                        itemRow(item, entry: pace?.entries.first { $0.id == item.id })
                            .dropIn(shown, index: index)
                    }
                }
            }
            if !store.tasks.isEmpty {
                Section("やること") {
                    ForEach(store.tasks) { item in
                        itemRow(item, entry: nil)
                    }
                }
            }
        }
    }

    private func itemRow(_ item: PlanItem, entry: DayPace.Entry?) -> some View {
        let running = timer.timer(for: item.id)
        let planned = PaceMath.planned(item)
        let worked = running.map { Int($0.displaySeconds(now: Date()) / 60) } ?? 0
        let minute = DayKey.minutesOfDay(Date())
        // いまの予定: タイマーが動いているもの。無ければ、いまの時刻の予定
        let isCurrent = running != nil || (timer.timers.isEmpty && entry.map { $0.state == .waiting && $0.plannedStart <= minute } ?? false)
        return ItemRow(
            item: item,
            side: sideText(item, entry: entry),
            onToggle: { toggle(item) },
            onLongPress: { startTimerByLongPress(item) },
            isTimerRunning: running != nil,
            isCurrent: isCurrent,
            progress: planned > 0 ? Double(worked) / Double(planned) : nil,
            overMinutes: running != nil && planned > 0 ? max(0, worked - planned) : (isCurrent ? max(0, entry?.shift ?? 0) : 0),
            ankiText: ankiText(item)
        )
        .listRowBackground(isCurrent ? Theme.currentFill : Theme.card)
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
            .tint(.appNow)
            Button("編集", systemImage: "pencil") {
                editingItem = item
            }
            .tint(.appBlue)
            }
        }
    }

    /// 行の右に出す文字。勉強したら「42分 / 90分」、まだなら「11:05から 90分」(おくれていれば、このままなら始まる時刻)
    private func sideText(_ item: PlanItem, entry: DayPace.Entry?) -> String? {
        let planned = PaceMath.planned(item)
        guard planned > 0 else { return nil }
        if let running = timer.timer(for: item.id) {
            return "\(Int(running.displaySeconds(now: Date()) / 60))分 / \(planned)分"
        }
        if let actual = item.actualMinutes, actual > 0 { return "\(actual)分 / \(planned)分" }
        guard store.isToday, !item.done,
              let entry,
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
            hub.startTimer(for: item, isAuto: false)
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
