import SwiftUI
import UIKit

// メインの画面: 終わる時刻・タイマー・「今→次」・予定・やること を表示します。
// グラフ・目標・ふりかえり・この日の記録は、「ふりかえり」タブの「日」(DayReviewView)に分けてあります(iPad では右の列にも出します)。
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
    /// 「ふりかえり」のタブへ移る
    private let onOpenReview: () -> Void
    /// 「ふりかえり」のタブで、日・週・箱・月のどれを出すか
    @AppStorage(PlanBoardScreen.modeKey) private var reviewMode: PlanBoardScreen.Mode = .day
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
    /// 「Claude に送る」(見本の画面では nil)
    private let inbox: ClaudeInboxStore?
    @State private var showsInbox = false
    @State private var showsNap = false
    /// アラーム(朝起きる・TAC)の設定
    @State private var showsAlarm = false
    /// 離れたら知らせる通知の設定
    @State private var showsIdleNudge = false
    /// 表示している日の夜の睡眠(ほかの予定と同じように一覧に出す)
    @State private var daySleeps: [SleepPlan] = []
    /// 表示している日の記録(終わった予定の一言・iPad の右の列・ウィジェットに渡すのに使う)
    @State private var dayTimeline = DayTimeline.empty
    @State private var isTimelineLoading = true
    /// store: 予定のデータ。Anki タブからも記録を足す(円グラフ・完了のチェック)ので、外(MainTabView)で作って渡す
    init(auth: AuthStore, hub: TimerHub, planStore: PlanBoardStore, ankiStore: AnkiStore, inbox: ClaudeInboxStore? = nil,
         onOpenMonth: @escaping () -> Void, onOpenReview: @escaping () -> Void) {
        self.hub = hub
        self.isGuest = hub.isGuest
        self.onOpenMonth = onOpenMonth
        self.onOpenReview = onOpenReview
        self.auth = auth
        self.planStore = planStore
        self.ankiStore = ankiStore
        self.inbox = inbox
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
            .sheet(item: $leaveSkip) { window in
                LeaveSkipView(sessionId: window.id)
            }
            .sheet(isPresented: $showsNap) {
                NapAlarmView(nap: nap, today: .make(store: store))
            }
            .sheet(isPresented: $showsAlarm) {
                AlarmSettingsView()
            }
            .sheet(isPresented: $showsInbox) {
                if let inbox {
                    ClaudeSendView(inbox: inbox, items: store.savedItems(on: store.today), focusUntil: screenTime.activeUntil)
                }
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
            .sheet(isPresented: $showsSummary) { DaySummaryView(store: store, timer: timer) { openReview(.week) } }
            .sheet(isPresented: $showsDayEnd) { DayEndEditor(dayKey: store.selectedDate) }
            .sheet(isPresented: $showsFocusNow) {
                FocusNowView(screenTime: screenTime,
                             item: NowNext.compute(items: store.upcomingItems(days: 0), nowMinutes: DayKey.minutesOfDay(Date())).current)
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

    /// iPhone: 1列に、終わる時刻から予定まで。グラフ・ふりかえりなどは長くなるので、「ふりかえり」タブの「日」に分けた。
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
                            inboxSection
                            timerSection
                            nowNextSection
                            itemSections
                        }
                        .listRowBackground(Theme.card)
                    }
                    .themedList()
                    Rectangle().fill(Theme.line).frame(width: 1)
                    List {
                        DayReviewSections(store: store, timeline: dayTimeline, isLoading: isTimelineLoading, calendarEvents: calendarEvents,
                                          isReflectionFocused: $isReflectionFocused)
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
                    inboxSection
                    timerSection
                    nowNextSection
                    itemSections
                    reviewLinkSection
                }
                .listRowBackground(Theme.card)
            }
            .listSectionSpacing(14)
            .contentMargins(.top, 4, for: .scrollContent)
            .themedList()
        }
    }

    /// 予定の下の1行。押すと、「ふりかえり」タブの「日」(グラフ・目標・ふりかえり・記録)へ移る
    private var reviewLinkSection: some View {
        Section {
            Button { openReview(.day) } label: {
                HStack(spacing: 12) {
                    Image(systemName: "chart.pie.fill").font(.system(size: 20)).foregroundStyle(Color.appLink)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("この日のふりかえり").font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.text)
                        Text(reviewLinkNote).font(.system(size: 13)).foregroundStyle(Theme.secondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.dim)
                }
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    /// 開いた先にあるもの(Claude からのひとことは、朝のうちに気づけるように先に書く)
    private var reviewLinkNote: String {
        var parts: [String] = []
        if store.day?.coachNote?.isEmpty == false { parts.append("Claude より") }
        if store.day?.goal?.isEmpty == false { parts.append("目標") }
        if store.selectedDate <= store.today { parts += ["時間の使い方", "円グラフ"] }
        return (parts + ["ひとこと"]).prefix(4).joined(separator: "・")
    }

    private func openReview(_ mode: PlanBoardScreen.Mode) {
        reviewMode = mode
        onOpenReview()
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
                Button("設定(終わる時刻・通知・AI)…", systemImage: "gearshape") {
                    showsSettings = true
                }
                Menu("画面の明るさ", systemImage: "circle.lefthalf.filled") { AppearancePicker() }
                Button("月のカレンダー", systemImage: "calendar", action: onOpenMonth)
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

    /// 集中モード中のお知らせ
    @ViewBuilder
    private var focusSection: some View {
        LeaveLockSection { leaveSkip = $0 }
        // 使っていたのに許可が外れた端末では、制限が全部止まっている。気づけるように赤く出す
        if !isGuest, !DeviceKind.isMac, screenTime.hasLostAuthorization {
            Section {
                Button {
                    Task {
                        await screenTime.requestAuthorization()
                        // 許可が戻ったら、予定の時間の制限も登録しなおす
                        if screenTime.isAuthorized { hub.rescheduleFocus() }
                    }
                } label: {
                    Label("スクリーンタイムの許可が外れているので、集中モードがかかっていません。ここを押して、もう一度許可してください",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote.bold())
                        .foregroundStyle(Color.appRed)
                }
            }
        }
        // 許可したのにアプリを選んでいない端末では、何も止まらない。気づけるように出す
        if !isGuest, !DeviceKind.isMac, screenTime.isAuthorized, !screenTime.hasChosenApps {
            Section {
                Button { showsFocusSettings = true } label: {
                    Label("この端末では、集中モードがまだ動きません。使ってよいアプリを選んでください", systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(Color.appNow)
                }
            }
        }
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

    /// 「Claude に送る」の入り口(使える人の、今日の画面だけ)
    @ViewBuilder
    private var inboxSection: some View {
        if let inbox, inbox.isAvailable, store.isToday {
            ClaudeInboxRow(inbox: inbox) { showsInbox = true }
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
            let notes = closingNotes
            if !blocks.isEmpty {
                Section("予定") {
                    ForEach(Array(blocks.enumerated()), id: \.element.id) { index, item in
                        itemRow(item, entry: pace?.entries.first { $0.id == item.id }, closing: notes[item.id])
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

    /// 終わった予定の行に出す一言(「15分おくれて開始・30分短かった」)
    private var closingNotes: [UUID: String] {
        DayReview.closingNotes(plans: DayTimeline.planSegments(items: store.blocks, dayKey: store.selectedDate),
                               actuals: dayTimeline.segments,
                               skipLength: Set(store.blocks.filter { $0.actualOverride != nil }.map(\.id)))
    }

    private func itemRow(_ item: PlanItem, entry: DayPace.Entry?, closing: String? = nil) -> some View {
        let running = timer.timer(for: item.id)
        let planned = PaceMath.planned(item)
        let worked = running.map { Int($0.displaySeconds(now: Date()) / 60) } ?? 0
        let minute = DayKey.minutesOfDay(Date())
        // 「今の予定」は、どのタイマーも無いときに、時刻の上で今の予定。青くぬるのは、タイマーが動いている行だけ
        let isNow = timer.timers.isEmpty && entry.map { $0.state == .waiting && $0.plannedStart <= minute } ?? false
        let status: ItemRow.Status = running.map { $0.isPaused ? .paused : .running } ?? (isNow ? .now : .none)
        return ItemRow(
            item: item,
            side: sideText(item, entry: entry),
            onToggle: { toggle(item) },
            onLongPress: { startTimerByLongPress(item, from: $0) },
            status: status,
            progress: planned > 0 ? Double(worked) / Double(planned) : nil,
            overMinutes: running != nil && planned > 0 ? max(0, worked - planned) : (isNow ? max(0, entry?.shift ?? 0) : 0),
            ankiText: ankiText(item),
            closingNote: item.done && running == nil ? closing : nil
        )
        .listRowBackground(status == .running ? Theme.currentFill : Theme.card)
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

    /// 長押しでタイマー開始。ほかのタイマーは止めずに、いっしょに動かす。
    /// 大きなタイマーの画面を少し見せ、閉じたときには、いちばん上のタイマーのカードが見えるようにしておく
    private func startTimerByLongPress(_ item: PlanItem, from frame: CGRect?) {
        // その予定のタイマーがもうあれば、新しく始めずに、そのタイマーまで移動するだけ
        if timer.timer(for: item.id) == nil { hub.startAndOpen(item, from: frame) }
        scrollTargetItemId = item.id
        scrollToTimerRequest += 1   // 数字が変わると、上の onChange が動いてタイマーまで移動する
    }

    private func toggle(_ item: PlanItem) {
        // 睡眠はチェックしない(長押しでタイマーを使って、実際に寝た時間を測る)
        guard !item.isSleep else { return }
        // タップしたときに「コツッ」と軽く振動させる
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        store.toggle(item)
    }
}
