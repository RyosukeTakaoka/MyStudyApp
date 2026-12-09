import SwiftUI
import UIKit

// ログイン後の画面。下のタブで「今日」と「週・月」を切りかえます。
struct MainTabView: View {
    let auth: AuthStore
    let userId: UUID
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
    /// 鳴っているアラーム(パスワードを入れるまで、画面をふさぐ)
    @State private var alarmLock: AlarmSession?

    var body: some View {
        TabView {
            DayScreen(auth: auth, userId: userId, local: SwiftDataStore.shared)
                .tabItem { Label("今日", systemImage: "checklist") }

            PlanBoardScreen(store: planStore)
                .tabItem { Label("週・月", systemImage: "rectangle.stack") }

            ExamsScreen(store: examStore)
                .tabItem { Label("答練", systemImage: "chart.line.uptrend.xyaxis") }

            AnkiDecksScreen(store: ankiStore)
                .tabItem { Label("Anki", systemImage: "rectangle.on.rectangle.angled") }

            NotesScreen()
                .tabItem { Label("資料", systemImage: "doc.text") }
        }
        .task { await planStore.sync() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await planStore.sync() }
                // 電波がないあいだに答えた Anki の記録を送る
                Task { await ankiStore.sync() }
                // アラームの予約を確かめ直し、鳴っていればパスワードの画面を出す
                Task {
                    await AlarmCoordinator.shared.reschedule()
                    updateAlarmLock()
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

    private func updateAlarmLock() {
        let active = AlarmCoordinator.shared.activeSession()
        if active?.id != alarmLock?.id {
            alarmLock = active
        }
    }
}
