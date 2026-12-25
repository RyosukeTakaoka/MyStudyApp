import SwiftUI

/// サインインしないで見る画面。カレンダー・今日・週・月 を、見本のデータでさわれる(保存も通信もしない)
struct GuestTabView: View {
    let auth: AuthStore
    /// サインインの画面に戻る
    let onSignIn: () -> Void

    @State private var tab: AppTab
    @State private var showsMonth: Bool
    @State private var dayStore: DayStore
    @State private var planStore: PlanBoardStore
    @State private var ankiStore = AnkiStore()
    @State private var timer: StudyTimer
    @State private var nap = NapAlarm()

    init(auth: AuthStore, tab: AppTab = .calendar, showsMonth: Bool = false, onSignIn: @escaping () -> Void) {
        self.auth = auth
        self.onSignIn = onSignIn
        _tab = State(initialValue: tab)
        _showsMonth = State(initialValue: showsMonth)
        let data = SampleData.make()
        let api = SampleAPI(data: data)
        // 見本のタイマーは、本物とは別の場所に置く
        let defaults = UserDefaults(suiteName: "guest") ?? .standard
        defaults.removePersistentDomain(forName: "guest")
        let timer = StudyTimer(defaults: defaults, legacyDefaults: nil)
        for running in data.running { timer.start(running) }
        _timer = State(initialValue: timer)

        let local = MemoryStore()
        let month = CalendarMath.monthStart(of: DayKey.today())
        local.save(items: data.box.items(from: DayKey.adding(-7, to: month), to: DayKey.adding(45, to: month))
            .map { LocalItem(item: $0, needsSync: false) })
        let store = DayStore(userId: UUID(), local: local, api: api, sessions: SessionQueue(fileURL: nil), edits: ItemEditQueue(fileURL: nil),
                             sessionEdits: SessionEditQueue(fileURL: nil), keepsHistory: false)
        store.sampleSessions = data.sessions
        _dayStore = State(initialValue: store)
        _planStore = State(initialValue: PlanBoardStore(api: api, fileURL: nil, widgetDir: nil))
        DayGoalStore.shared.startGuest(DayGoalPrefs(dayEnd: data.dayEnd, wake: 7 * 60, dailyMinutes: 360))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("見本のデータです。変えても保存されません。")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondary)
                Spacer()
                Button("サインイン", action: onSignIn)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Color.appYellow)
                    .frame(minHeight: 36)
            }
            .padding(.horizontal, 20)
            .background(Theme.card)

            AppTabFrame(tabs: [.calendar, .day, .plans], selection: $tab) {
                HomePages(tab: tab) {
                    CalendarTab(store: dayStore, timer: timer, planStore: planStore, ankiStore: ankiStore,
                                isActive: tab == .calendar, showsMonth: $showsMonth)
                } day: {
                    DayScreen(auth: auth, userId: UUID(), store: dayStore, planStore: planStore, ankiStore: ankiStore,
                              timer: timer, nap: nap, isGuest: true) {
                        showsMonth = true
                        tab = .calendar
                    }
                }
            } others: {
                PlanBoardScreen(store: planStore, dayStore: dayStore).tag(AppTab.plans)
            }
        }
        .background(Theme.bg.ignoresSafeArea())
        .task { await planStore.sync() }
        .onDisappear { DayGoalStore.shared.endGuest() }
    }
}
