import Foundation

/// 「何時に1日を終えたいか」などの、自分で決めた時刻。
/// アプリとウィジェットの共有の場所に保存する(サーバーにも送り、ほかの端末・Claude と同じ値にする → StudyPrefsSync)
struct DayGoalPrefs: Codable, Equatable, Sendable {
    /// 毎日、1日を終えたい時刻(0時からの分数。22:00 = 1320)。nil = 決めていない(その日の予定の終わりを目標にする)
    var dayEnd: Int?
    /// 起きる時刻
    var wake: Int?
    /// 1日に使いたい時間(分)。nil = 決めていない(平日4時間・土日8時間)
    var dailyMinutes: Int?
    /// この日だけの終わりの時刻(日付 → 分)。「明日の終わる時刻を決める」で入る
    var dayEnds: [String: Int] = [:]
    /// 最後に変えた時刻(ほかの端末とどちらが新しいかを比べる)
    var updatedAt: Date = .distantPast

    enum CodingKeys: String, CodingKey {
        case dayEnd = "day_end_minutes"
        case wake = "wake_minutes"
        case dailyMinutes = "daily_minutes"
        case dayEnds = "day_ends"
        case updatedAt = "updated_at"
    }

    /// 決めていない値は null として送る(消したことが、サーバーにも伝わるように)
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(dayEnd, forKey: .dayEnd)
        try c.encode(wake, forKey: .wake)
        try c.encode(dailyMinutes, forKey: .dailyMinutes)
        try c.encode(dayEnds, forKey: .dayEnds)
        try c.encode(updatedAt, forKey: .updatedAt)
    }

    /// その日の終わりの目標(その日だけの時刻が先)
    func targetEnd(on dayKey: String) -> Int? { dayEnds[dayKey] ?? dayEnd }

    // MARK: 保存

    private static let key = "dayGoalPrefs"

    static func load(defaults: UserDefaults = AppGroup.defaults) -> DayGoalPrefs {
        guard let data = defaults.data(forKey: key),
              let prefs = try? JSONDecoder().decode(DayGoalPrefs.self, from: data) else { return DayGoalPrefs() }
        return prefs
    }

    func save(defaults: UserDefaults = AppGroup.defaults) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.key)
    }

    static func clearSaved(defaults: UserDefaults = AppGroup.defaults) { defaults.removeObject(forKey: key) }

    /// 古い「この日だけ」の時刻を捨てる(月のカレンダーで使うので、100日は残す)
    mutating func dropOldDays(today: String) {
        let limit = DayKey.adding(-100, to: today)
        dayEnds = dayEnds.filter { $0.key >= limit }
    }
}

enum ClockText {
    /// 0時からの分数 → "22:05"。夜0時をすぎたら "24:20" のように出す
    static func text(_ minutes: Int) -> String {
        String(format: "%d:%02d", minutes / 60, ((minutes % 60) + 60) % 60)
    }

    /// 分数 → "3:42"(時間:分)
    static func hours(_ minutes: Int) -> String { text(max(0, minutes)) }

    /// "+5分" / "ぴったり" / "-10分"
    static func difference(_ minutes: Int) -> String {
        minutes == 0 ? "ぴったり" : (minutes > 0 ? "+\(minutes)分" : "-\(-minutes)分")
    }

    /// 目標とのちがい: "目標より5分おそい" / "目標どおり" / "目標より10分はやい"
    static func lateText(_ minutes: Int) -> String {
        if minutes == 0 { return "目標どおり" }
        return "目標より\(NowNext.durationText(abs(minutes)))\(minutes > 0 ? "おそい" : "はやい")"
    }
}
