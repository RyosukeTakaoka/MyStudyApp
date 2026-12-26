import SwiftUI

/// 見本を見ているあいだのデータ(画面が作り直されても、同じものを使う)
@MainActor
final class GuestSession {
    let dayStore: DayStore
    let planStore: PlanBoardStore
    let timer: StudyTimer
    let ankiStore = AnkiStore()
    let hub: TimerHub
    var nap: NapAlarm { hub.nap }

    init() {
        let data = SampleData.make()
        let api = SampleAPI(data: data)
        // 見本のタイマーは、本物とは別の場所に置く
        let defaults = UserDefaults(suiteName: "guest") ?? .standard
        defaults.removePersistentDomain(forName: "guest")
        timer = StudyTimer(defaults: defaults, legacyDefaults: nil)
        for running in data.running { timer.start(running) }

        let local = MemoryStore()
        let month = CalendarMath.monthStart(of: DayKey.today())
        local.save(items: data.box.items(from: DayKey.adding(-7, to: month), to: DayKey.adding(45, to: month))
            .map { LocalItem(item: $0, needsSync: false) })
        dayStore = DayStore(userId: UUID(), local: local, api: api, sessions: SessionQueue(fileURL: nil), edits: ItemEditQueue(fileURL: nil),
                            sessionEdits: SessionEditQueue(fileURL: nil), keepsHistory: false)
        dayStore.sampleSessions = data.sessions
        hub = TimerHub(store: dayStore, timer: timer, nap: NapAlarm(), userId: UUID(), isGuest: true)
        planStore = PlanBoardStore(api: api, fileURL: nil, widgetDir: nil)
        // 目標は毎日 22:00。今日だけは、見本の予定の終わりに合わせる
        var prefs = DayGoalPrefs(dayEnd: 22 * 60, wake: 7 * 60, dailyMinutes: 360)
        prefs.dayEnds[DayKey.today()] = data.dayEnd
        DayGoalStore.shared.startGuest(prefs)
    }
}

/// サインインしないで見る画面。カレンダー・今日・週・月 を、見本のデータでさわれる(保存も通信もしない)
struct GuestTabView: View {
    let auth: AuthStore
    let session: GuestSession
    @State var tab: AppTab = .calendar
    @State var showsMonth = false
    #if DEBUG
    @State private var showsMorning = false
    #endif
    /// サインインの画面に戻る
    let onSignIn: () -> Void

    private var dayStore: DayStore { session.dayStore }
    private var planStore: PlanBoardStore { session.planStore }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("見本のデータです。変えても保存されません。")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondary)
                Spacer()
                Button("サインイン", action: onSignIn)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Color.appDone)
                    .frame(minHeight: 36)
            }
            .padding(.horizontal, 16)
            .background(Theme.card)

            TabView(selection: $tab) {
                DayScreen(auth: auth, hub: session.hub, planStore: planStore, ankiStore: session.ankiStore) {
                    showsMonth = true
                    tab = .calendar
                } onOpenReview: {
                    tab = .plans
                }
                .appTab(.day)
                CalendarTab(hub: session.hub, planStore: planStore, ankiStore: session.ankiStore,
                            isActive: tab == .calendar, showsMonth: $showsMonth)
                    .appTab(.calendar)
                PlanBoardScreen(store: planStore, dayStore: dayStore).appTab(.plans)
                #if DEBUG
                // 開発用: 本物と同じ5つのタブのならびを確かめる(起動の引数 -guest.allTabs YES)
                if UserDefaults.standard.bool(forKey: "guest.allTabs") {
                    AnkiDecksScreen(store: session.ankiStore).appTab(.anki)
                    ShelfScreen(examStore: ExamStore()).appTab(.shelf)
                }
                #endif
            }
            .tint(Color.appDone)
            .modifier(DayWatch(hub: session.hub))
            #if DEBUG
            // 開発用: 前の日のまとめが自動で出るところを確かめる(起動の引数 -summary.morningShownDay 2000-01-01)
            .modifier(MorningSummarySheet(store: dayStore, timer: session.timer, isPresented: $showsMorning) { tab = .plans })
            #endif
            .onChange(of: tab) { _, newTab in OpenMotion.shared.currentTab = newTab }
        }
        .background(Theme.bg.ignoresSafeArea())
        .task { await planStore.sync() }
        // 見本を開いたときも、開いたタブを1回だけ動かす
        .onAppear { OpenMotion.shared.opened(on: tab) }
        .onDisappear { DayGoalStore.shared.endGuest() }
    }
}
