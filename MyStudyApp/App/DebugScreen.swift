#if DEBUG
import SwiftUI

/// 開発用: 起動の引数 `-screen 名前` で、見本のデータの画面を直接開く(シミュレーターで見た目を確かめるため)。
/// 配信するアプリには入らない
struct DebugScreen: View {
    let name: String
    @State private var auth = AuthStore()
    @State private var timeline = DayTimeline.empty
    @State private var isLoading = true
    private static let guest = GuestSession()
    /// 見本のデッキ(通信はしない。開く・閉じるを確かめるため)
    private static let sampleAnki: AnkiStore = {
        var cache = AnkiCache()
        for name in ["会計", "会計::01_企業会計の2つの機能", "会計::02_一般原則", "経済", "経済::ミクロ", "経済::ミクロ::01_需要と供給"] {
            let deck = AnkiDeck(id: UUID(), name: name, presetId: nil, newLimit: nil, reviewLimit: nil)
            let note = AnkiNote(id: UUID(), noteType: "Basic", fields: ["Front": name, "Back": "答え"], tags: [])
            cache.snapshot.decks.append(deck)
            cache.snapshot.notes.append(note)
            cache.snapshot.cards.append(AnkiCard(id: UUID(), noteId: note.id, deckId: deck.id, state: AnkiCardState(stage: .new)))
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("anki-sample.json")
        try? JSONEncoder().encode(cache).write(to: url)
        return AnkiStore(fileURL: url)
    }()
    /// くせ直しの見本(-habit.case show = 正しい言葉を見せる番 / hidden = 見せない番 / 無し = ふつうのカード)
    private static let sampleHabit: (store: AnkiStore, deckId: UUID) = {
        let deck = AnkiDeck(id: UUID(), name: "会計::02_一般原則", presetId: nil, newLimit: nil, reviewLimit: nil)
        let note = AnkiNote(id: UUID(), noteType: "Basic", fields: [
            "Front": "保守主義の原則とは?",
            "Back": "企業の財政に不利な影響を及ぼす可能性がある場合には、これに備えて適当に健全な会計処理をしなければならない。",
        ], tags: [])
        let round = UserDefaults.standard.string(forKey: "habit.case").flatMap(AnkiHabitDrill.Round.init(rawValue:))
        var state = AnkiCardState(stage: round == nil ? .new : .relearning)
        if round != nil { state.dueAt = Date() }
        let card = AnkiCard(id: UUID(), noteId: note.id, deckId: deck.id, state: state)
        var cache = AnkiCache()
        cache.snapshot.decks = [deck]
        cache.snapshot.notes = [note]
        cache.snapshot.cards = [card]
        cache.snapshot.mistakes = [
            AnkiMistake(id: UUID(), cardId: card.id, kind: "wrong", text: "不利益な影響", aliases: [], correct: "不利な影響",
                        note: nil, sortOrder: 10),
            AnkiMistake(id: UUID(), cardId: card.id, kind: "missing", text: "これに備えて", aliases: [], correct: nil,
                        note: nil, sortOrder: 20),
        ]
        if let round {
            cache.snapshot.todayReviews = [AnkiTodayReview(
                id: UUID(), cardId: card.id, deckId: deck.id, kind: "review", rating: 1, reviewedAt: Date(), msTotal: nil,
                beforeStage: .review, undoesReviewId: nil,
                note: AnkiHabitDrill(round: round, words: ["不利な影響", "これに備えて"]).note)]
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("anki-habit-sample.json")
        try? JSONEncoder().encode(cache).write(to: url)
        return (AnkiStore(fileURL: url), deck.id)
    }()
    private var store: DayStore { Self.guest.dayStore }
    private var timer: StudyTimer { Self.guest.timer }
    private var nap: NapAlarm { Self.guest.nap }

    static var requested: DebugScreen? {
        UserDefaults.standard.string(forKey: "screen").map(DebugScreen.init(name:))
    }

    var body: some View {
        page.onAppear { OpenMotion.shared.finishLogo() }
    }

    @ViewBuilder
    private var page: some View {
        switch name {
        case "login": LoginView(auth: auth) {}
        case "calendar": GuestTabView(auth: auth, session: Self.guest) {}
        case "month": GuestTabView(auth: auth, session: Self.guest, showsMonth: true) {}
        case "day": GuestTabView(auth: auth, session: Self.guest, tab: .day) {}
        case "plans": GuestTabView(auth: auth, session: Self.guest, tab: .plans) {}
        case "planbanner":
            // 予定の知らせ(始まり → 休み時間の始まり → 完了 の順に出る)
            GuestTabView(auth: auth, session: Self.guest, tab: .day) {}
                .onAppear {
                    PlanBannerPresenter.shared.show(PlanNotice(kind: .start, heading: "10:00 次の予定です",
                                                               title: "TAC:基準Anki 回答 約30枚(もう一度は最後)", detail: "11:15まで"))
                    PlanBannerPresenter.shared.show(PlanNotice(kind: .restStart, heading: "11:15 休み時間です",
                                                               title: "昼ごはん(TACの近く)", detail: "11:55まで"))
                    PlanBannerPresenter.shared.show(PlanNotice(kind: .completed, heading: "予定が完了しました",
                                                               title: "TAC:論点Anki ① 30枚", detail: "つぎ 11:20〜 昼ごはん"))
                }
        case "logo": LogoReveal {}
        case "focustimer": TimerFocusView(hub: Self.guest.hub, launch: TimerLaunch(itemId: timer.timers.first?.itemId ?? UUID(),
                                                                                  from: CGRect(x: 16, y: 520, width: 361, height: 50)))
        case "live": DebugLiveActivity()
        case "summary": DaySummaryView(store: store, timer: timer) {}
        case "timers": TimersScreen(store: store, timer: timer, onTogglePause: { _ in }, onStop: { _, _ in }, onStart: { _ in })
        case "tomorrow": DayEndEditor(dayKey: DayKey.adding(1, to: DayKey.today()))
        case "ring":
            List {
                DayStatsSection(dayKey: store.today, timeline: timeline, plans: store.blocks)
                DayChartSection(dayKey: store.today, timeline: timeline, isLoading: isLoading, plans: store.blocks)
                DayRecordSection(timeline: timeline)
            }
            .themedList()
            .modifier(DayTimelineLoader(dayKey: store.today, sampleSessions: store.sampleSessions, timeline: $timeline, isLoading: $isLoading))
        case "ankidecks": AnkiDecksScreen(store: Self.sampleAnki)
        case "ankihabit":
            NavigationStack { AnkiStudyView(store: Self.sampleHabit.store, deckId: Self.sampleHabit.deckId) }
        case "settings": AppSettingsView()
        case "connector": NavigationStack { ConnectorSettingsView() }
        case "focus": FocusSettingsView(screenTime: ScreenTimeController(), items: store.items)
        case "focusnow": FocusNowView(screenTime: ScreenTimeController(), item: store.items.first)
        case "alarm":
            AlarmLockView(session: AlarmSession(kind: .wake, day: DayKey.today(), fireDates: [Date()]),
                          today: .make(store: store), nap: nap) {}
        case "nap": NapAlarmView(nap: nap, today: .make(store: store))
        default:
            if name.hasPrefix("step"), let number = Int(name.dropFirst(4)), let step = OnboardingView.Step(rawValue: number) {
                OnboardingView(store: store, step: step) {}
            } else {
                Text("知らない画面: \(name)")
            }
        }
    }
}

/// 開発用: ライブアクティビティを、見本のタイマーで出す(-live.case normal / long / over / soon / paused / open / away)
private struct DebugLiveActivity: View {
    @State private var message = "準備中"

    var body: some View {
        Text(message).task {
            LiveActivityController.endAll()
            AnkiAwayActivityController.endAll()
            try? await Task.sleep(for: .seconds(1))
            let kind = UserDefaults.standard.string(forKey: "live.case") ?? "normal"
            // 予定の長さ(分)と、もう勉強した秒数
            let (planned, worked): (Int?, Double) = switch kind {
            case "long": (120, 600)
            case "over": (60, 3792)
            case "soon": (60, 3585)
            case "open": (nil, 754)
            default: (60, 754)
            }
            var timer = RunningTimer(itemId: UUID(), title: "経済ミクロ 演習", subject: "経済", startedAt: Date().addingTimeInterval(-worked),
                                     plannedEnd: nil, isAuto: false)
            if kind == "paused" {
                timer.accumulatedSeconds = worked
                timer.pausedAt = Date()
            }
            if kind != "away" {
                LiveActivityController.start(timer, nextTitle: "会計 計算", nextStart: Date().addingTimeInterval(7200), plannedMinutes: planned)
            }
            if kind == "away" {
                AnkiAwayActivityController.prepare()
                try? await Task.sleep(for: .seconds(1))
                AnkiAwayActivityController.left(place: "Anki")
            }
            message = kind
        }
    }
}
#endif
