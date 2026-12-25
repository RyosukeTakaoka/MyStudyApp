#if DEBUG
import SwiftUI

/// 開発用: 起動の引数 `-screen 名前` で、見本のデータの画面を直接開く(シミュレーターで見た目を確かめるため)。
/// 配信するアプリには入らない
struct DebugScreen: View {
    let name: String
    @State private var auth = AuthStore()
    @State private var store = DebugScreen.sampleStore()
    @State private var nap = NapAlarm()
    private static let data = SampleData.make()

    static var requested: DebugScreen? {
        UserDefaults.standard.string(forKey: "screen").map(DebugScreen.init(name:))
    }

    var body: some View {
        switch name {
        case "login": LoginView(auth: auth) {}
        case "calendar": GuestTabView(auth: auth) {}
        case "month": GuestTabView(auth: auth, showsMonth: true) {}
        case "day": GuestTabView(auth: auth, tab: .day) {}
        case "plans": GuestTabView(auth: auth, tab: .plans) {}
        case "summary": DaySummaryView(store: store, timer: timer)
        case "timers": TimersScreen(store: store, timer: timer, onTogglePause: { _ in }, onStop: { _, _ in }, onStart: { _ in })
        case "tomorrow": DayEndEditor(dayKey: DayKey.adding(1, to: DayKey.today()))
        case "settings": AppSettingsView()
        case "connector": NavigationStack { ConnectorSettingsView() }
        case "focus": FocusSettingsView(screenTime: ScreenTimeController(), items: store.items)
        case "focusnow": FocusNowView(screenTime: ScreenTimeController(), item: store.items.first) {}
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

    private var timer: StudyTimer {
        let defaults = UserDefaults(suiteName: "debug") ?? .standard
        let timer = StudyTimer(defaults: defaults, legacyDefaults: nil)
        timer.cancelAll()
        for running in Self.data.running { timer.start(running) }
        return timer
    }

    private static func sampleStore() -> DayStore {
        let local = MemoryStore()
        local.save(items: data.box.items(from: "2000-01-01", to: "2100-01-01").map { LocalItem(item: $0, needsSync: false) })
        let store = DayStore(userId: UUID(), local: local, api: SampleAPI(data: data), sessions: SessionQueue(fileURL: nil),
                             edits: ItemEditQueue(fileURL: nil), sessionEdits: SessionEditQueue(fileURL: nil), keepsHistory: false)
        store.sampleSessions = data.sessions
        return store
    }
}
#endif
