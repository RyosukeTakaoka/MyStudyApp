import Foundation

/// 「前の日のまとめ」を、その日にはじめてアプリを開いたときに出すための決まり(画面は持たない)。
/// 1日の区切りは朝 4:00(夜 0 時をすぎて使っていても、まだ前の日の続きとみなす)
enum MorningSummary {
    /// 最後にまとめを出した(または、出すものが無いと決めた)日
    private static let key = "summary.morningShownDay"

    /// 今、まとめを出す日。もう今日の分を出していれば nil。
    /// lastShown が無い(この機能が入ってはじめて開いた)ときは、出さずに次の日から
    static func dayToShow(lastShown: String?, now: Date) -> String? {
        let today = AnkiDay.key(of: now)
        guard let lastShown, lastShown < today else { return nil }
        return AnkiDay.add(today, days: -1)
    }

    static func pendingDay(now: Date = Date(), defaults: UserDefaults = .standard) -> String? {
        let lastShown = defaults.string(forKey: key)
        if lastShown == nil { markShown(now: now, defaults: defaults) }
        return dayToShow(lastShown: lastShown, now: now)
    }

    static func markShown(now: Date = Date(), defaults: UserDefaults = .standard) {
        defaults.set(AnkiDay.key(of: now), forKey: key)
    }
}
