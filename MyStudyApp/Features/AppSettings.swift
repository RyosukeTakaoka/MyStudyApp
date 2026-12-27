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

    /// 自動タイマーをオフに1回だけ切りかえたか(保存名は、集中モードの設定もいっしょに切りかえていたころのまま)
    private static let focusAutoMigrationKey = "settings.migrated.focusAutoInsteadOfAutoTimer"

    /// 開始時刻の通知を1回だけオンにしたか
    private static let remindersOnMigrationKey = "settings.migrated.remindersOn"

    /// 開始時刻の通知をオンにするのは、この版で最初に開いたときの1回だけ(12/27 本人の希望)。
    /// まだなら true を返す。そのあと自分でオフにしたら、オフのままにする
    static func shouldTurnOnRemindersOnce(_ defaults: UserDefaults = .standard) -> Bool {
        guard !defaults.bool(forKey: remindersOnMigrationKey) else { return false }
        defaults.set(true, forKey: remindersOnMigrationKey)
        return true
    }

    /// 自動タイマーは使わない設定へ、1回だけ切りかえる(ユーザーの希望)。
    /// 集中モード(予定の時間・タイマー中)はいつもオンで、設定は無い(12/27 本人の希望)
    static func turnOffAutoTimerOnce(_ defaults: UserDefaults = .standard) {
        guard !defaults.bool(forKey: focusAutoMigrationKey) else { return }
        defaults.set(false, forKey: autoTimerKey)
        defaults.set(true, forKey: focusAutoMigrationKey)
    }
}
