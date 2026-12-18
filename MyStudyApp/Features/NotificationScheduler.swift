import Foundation
import UserNotifications

// 予定の開始時刻に通知を出すための予約係。
@MainActor
enum NotificationScheduler {
    /// 通知の許可を求める(初回だけ iPhone の確認画面が出る)。許可されたら true
    static func requestPermission() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    /// このアプリが予約した通知を全部入れかえる
    static func reschedule(_ reminders: [Reminder]) async {
        let center = UNUserNotificationCenter.current()
        await removeAll()
        let calendar = DayKey.gregorian()
        for reminder in reminders {
            let content = UNMutableNotificationContent()
            content.title = "\(reminder.title) の時間です"
            content.body = reminder.body
            content.sound = .default
            let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: reminder.fireDate)
            let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
            try? await center.add(UNNotificationRequest(identifier: reminder.id, content: content, trigger: trigger))
        }
    }

    /// このアプリが予約した通知を全部消す
    static func removeAll() async {
        let center = UNUserNotificationCenter.current()
        let ids = await center.pendingNotificationRequests()
            .map(\.identifier)
            .filter { $0.hasPrefix(ReminderPlan.idPrefix) }
        center.removePendingNotificationRequests(withIdentifiers: ids)
    }
}

// 「離れたら知らせる」通知の予約係。
// アプリが裏に回ったときに「3分後・8分後」の通知を予約し、前に戻ったら取り消す(常に動かしておく処理は無い)。
// いつ・何と出すかは IdleNudge(計算だけのファイル)で決める。
@MainActor
enum IdleNudgeScheduler {
    private static var ids: [String] { (0..<2).map { "\(IdleNudge.idPrefix)\($0)" } }

    /// 裏に回ったときに呼ぶ。今の予定・タイマー・設定から通知を決めて予約し直す
    /// - ankiStudyOpen: Anki の勉強の画面(カード)を開いたままか
    static func scheduleForBackground(ankiStudyOpen: Bool, now: Date = Date()) async {
        let today = DayKey.today(now: now)
        let items = SwiftDataStore.shared.items(on: [today, DayKey.adding(1, to: today)]).map(\.item)
        let nudges = IdleNudge.plan(now: now, items: items, sleeps: SleepCache.load() ?? [],
                                    timers: TimerWidgetKind.savedTimers(), ankiStudyOpen: ankiStudyOpen,
                                    minutes: AppSettings.idleNudgeMinutes())
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ids)
        for nudge in nudges {
            let content = UNMutableNotificationContent()
            content.title = nudge.title
            content.body = nudge.body
            content.sound = .default   // 音とバイブ
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, nudge.fire.timeIntervalSince(now)), repeats: false)
            try? await center.add(UNNotificationRequest(identifier: nudge.id, content: content, trigger: trigger))
        }
    }

    /// 前に戻ったとき・勉強のタイマーを再開したときに呼ぶ。予約と、出したままの通知を消す
    static func cancelAll() {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ids)
        center.removeDeliveredNotifications(withIdentifiers: ids)
    }

    /// 通知の許可の状態
    static func authorizationStatus() async -> UNAuthorizationStatus {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }
}
