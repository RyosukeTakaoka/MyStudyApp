import Foundation

// アプリの設定の保存名(@AppStorage で使う)
enum AppSettings {
    /// 予定の時間になったら自動でタイマーを始めるか
    static let autoTimerKey = "settings.autoTimer"
    /// 予定の開始時刻に通知するか
    static let remindersKey = "settings.reminders"
    /// 予定が始まる5分前に通知するか
    static let remindBeforeKey = "settings.remindBefore5"
    /// 予定から10分ずれたら通知するか
    static let remindLateKey = "settings.remindLate10"
    /// タイマーをロック画面・ダイナミックアイランドに出すか(保存が無ければ、出す)
    static let liveActivityKey = "settings.liveActivity"
    /// はじめての設定(7つの画面)を終えたか
    static let onboardedKey = "settings.onboarded"
    /// タイマー中は集中モード(スクリーンタイム)にするか
    static let focusDuringTimerKey = "settings.focusDuringTimer"
    /// 予定ブロックの時間は自動で集中モードにするか
    static let focusAutoBlocksKey = "settings.focusAutoBlocks"
    /// iPhone のカレンダーと連携するか
    static let calendarSyncKey = "settings.calendarSync"
    /// 「ふりかえり」タブの箱に、番号の代わりに曜日(名前)を出すか
    static let boxWeekdaysKey = "settings.boxWeekdays"

    /// 離れたら知らせる通知の「何分で知らせるか」(0 = 知らせない。保存が無ければ 3分 = 初めからオン)
    static let idleNudgeMinutesKey = "settings.idleNudgeMinutes"

    /// 離れたら知らせる通知の分(0 = 知らせない)
    static func idleNudgeMinutes(_ defaults: UserDefaults = .standard) -> Int {
        defaults.object(forKey: idleNudgeMinutesKey) as? Int ?? IdleNudge.defaultMinutes
    }

    /// 「自動タイマーはオフ・予定の時間は自動で集中モード」に1回だけ切りかえたか
    private static let focusAutoMigrationKey = "settings.migrated.focusAutoInsteadOfAutoTimer"

    /// 自動タイマーは使わず、予定の時間に自動で集中モード(スクリーンタイム)にする設定へ、1回だけ切りかえる。
    /// (ユーザーの希望。切りかえたあとは、メニューや集中モードの設定で自由に戻せる)
    static func applyFocusAutoDefaultsOnce(_ defaults: UserDefaults = .standard) {
        guard !defaults.bool(forKey: focusAutoMigrationKey) else { return }
        defaults.set(false, forKey: autoTimerKey)
        defaults.set(true, forKey: focusAutoBlocksKey)
        defaults.set(true, forKey: focusAutoMigrationKey)
    }
}
