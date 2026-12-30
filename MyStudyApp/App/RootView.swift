import SwiftUI

// いちばん外側の画面。状態に応じて、どの画面を出すかを決めます。
struct RootView: View {
    @State private var auth = AuthStore()
    /// サインインしないで、見本を見ているか
    @State private var guest: GuestSession?
    /// アプリを新しく開いたときの、ロゴの動き(「視差効果を減らす」がオンなら出さない)
    @State private var showsLogo = !OpenMotion.shared.logoDone

    var body: some View {
        page.background { AppearanceApplier() }
    }

    @ViewBuilder
    private var page: some View {
        #if DEBUG
        if let screen = DebugScreen.requested {
            screen
        } else {
            withLogo
        }
        #else
        withLogo
        #endif
    }

    private var withLogo: some View {
        main.overlay {
            if showsLogo {
                LogoReveal {
                    showsLogo = false
                    OpenMotion.shared.finishLogo()
                }
            }
        }
    }

    @ViewBuilder
    private var main: some View {
        if let guest {
            GuestTabView(auth: auth, session: guest) { self.guest = nil }
        } else if AppConfig.isConfigured {
            content
                // 画面が出ているあいだ、ログイン状態の変化を受け取りつづける
                .task { await auth.observeAuthChanges() }
                // ログアウトしたら、端末に保存してあるデータを消す
                .onChange(of: auth.state) { _, newState in
                    if newState == .signedOut {
                        SwiftDataStore.shared.deleteEverything()
                        WidgetBridge.clear()
                        LiveActivityController.endAll()
                        AnkiAwayActivityController.endAll()
                        AnkiAwayActivityController.clearSynced()
                        AnkiAwayLog().clear()
                        StudyTimer().cancelAll()
                        ScreenTimeController.resetAll()
                        PlanBoardStore.clearSaved()
                        DayGoalStore.shared.clear()
                        ConnectorStore.signedOut()
                        UserDefaults.standard.removeObject(forKey: AppSettings.onboardedKey)
                        SleepCache.clearSaved()
                        ExamStore.clearSaved()
                        TargetBandStore.clearSaved()
                        WeekWidgetStore.write(.empty)
                        PaceWidgetStore.update { $0 = PaceWidgetSnapshot() }
                        _ = TimerWidgetActions.takeEvents()
                        SessionQueue.clearSaved()
                        PauseReasonQueue.clearSaved()
                        NotesStore.clearSaved()
                        ClaudeInboxStore.clearSaved()
                        AnkiStore.clearSaved()
                        ItemEditQueue.clearSaved()
                        SessionEditQueue.clearSaved()
                        SessionHistory.clearSaved()
                        Task { await NotificationScheduler.removeAll() }
                        // 予定が消えたので、アラームも予約し直す(予定から決めた分は消える)
                        Task { await AlarmCoordinator.shared.reschedule() }
                    }
                }
        } else {
            SetupNeededView { guest = GuestSession() }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch auth.state {
        case .loading:
            ProgressView()
        case .signedOut:
            LoginView(auth: auth) { guest = GuestSession() }
        case .signedIn(let userId):
            MainTabView(auth: auth, userId: userId)
                // ユーザーが変わったら、画面とデータを作り直す
                .id(userId)
        }
    }
}

#Preview {
    RootView()
}
