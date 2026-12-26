import SwiftUI
import UIKit

/// その日はじめてアプリを開いたら、前の日のまとめを出す(ロゴの動きが終わってから)。
/// 表示する日を前の日に変えて出し、閉じたら今日に戻す
struct MorningSummarySheet: ViewModifier {
    let store: DayStore
    let timer: StudyTimer
    /// 出しているか(アラームが鳴ったら、親の画面が false にして先に閉じる)
    @Binding var isPresented: Bool
    /// 「今週のふりかえりを見る」
    let onOpenWeek: () -> Void
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .onChange(of: scenePhase, initial: true) { _, _ in showIfNeeded() }
            .onChange(of: OpenMotion.shared.logoDone) { _, _ in showIfNeeded() }
            // ほかの画面が出ていて待っていたときのために、5秒ごとに確かめ直す
            .task {
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(5))
                    showIfNeeded()
                }
            }
            .sheet(isPresented: $isPresented, onDismiss: { store.goToToday() }) {
                DaySummaryView(store: store, timer: timer, isMorning: true) {
                    UserDefaults.standard.set(PlanBoardScreen.Mode.week.rawValue, forKey: PlanBoardScreen.modeKey)
                    onOpenWeek()
                }
            }
    }

    /// ほかの画面(アラームのパスワード・タイマー・設定など)が出ているあいだは待つ
    private func showIfNeeded() {
        guard !isPresented, scenePhase == .active, OpenMotion.shared.logoDone, let day = MorningSummary.pendingDay(),
              AlarmCoordinator.shared.activeSession() == nil, !Self.isShowingSheet else { return }
        // 時間つきの予定が無かった日は、出すものが無い(まだサーバーから読めていないときは、読めるまで待つ)
        guard !DayPace.timed(store.savedItems(on: day)).isEmpty else {
            if store.lastSyncSucceededAt != nil { MorningSummary.markShown() }
            return
        }
        MorningSummary.markShown()
        store.refreshToday()
        store.select(day)
        isPresented = true
    }

    /// 何かの画面が、上に重なって出ているか
    private static var isShowingSheet: Bool {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
            .contains { $0.rootViewController?.presentedViewController != nil }
    }
}
