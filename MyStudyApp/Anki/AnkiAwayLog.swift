import Foundation

// Anki から離れた(離脱した)時間の記録。
// 離脱とみなすとき: アプリを閉じる(ホーム画面に行く・画面を消す)直前 2分以内に、Anki のタブ(デッキ一覧・
// 勉強画面など)を開いていて、そのあと(アプリを閉じるまでに)ほかの予定のタイマーを始めていないとき。
// 離脱の終わり: アプリに戻った時刻。ただし、そのあいだにほかの予定が始まったら(予定の開始時刻・
// ほかの予定のタイマーを始めた時刻)、そこで終わりにする。
// ・1回ごとに「離れた時刻〜戻った時刻」を残し、日ごとの合計を出す(円グラフの下の「離脱」)
// ・この端末の中だけに保存する(14日分)
// ・1回は長くても 60分まで数える(Anki の画面のまま寝てしまったときなどに、何時間にもならないように)
struct AnkiAwayLog {
    struct Entry: Codable, Equatable {
        var start: Date
        var end: Date
    }

    /// 1回の離脱として数えるいちばん長い時間(秒)
    static let maxSeconds: TimeInterval = 60 * 60
    /// これより短い離脱は数えない(通知を見て、すぐ戻ったときなど)
    static let minSeconds: TimeInterval = 5
    static let keepDays = 14
    static let entriesKey = "anki.away.entries"
    /// 今離れている最中なら、離れた時刻(アプリが終了しても残るように保存する)
    static let pendingKey = "anki.away.since"
    /// 今離れている最中なら、そこで離脱を終わりにする時刻(次の予定の開始時刻)
    static let untilKey = "anki.away.until"
    /// アプリを閉じる直前、この秒数のうちに Anki を開いていたら離脱とみなす
    static let recentWindow: TimeInterval = 2 * 60

    /// アプリを閉じたとき、離脱として数え始めるか。
    /// inAnkiNow: 今 Anki のタブ(か勉強画面)を開いている。ankiLastSeen: 最後に Anki から離れた時刻。
    /// timerStarts: 動いている、Anki 以外の予定のタイマーを始めた時刻
    static func shouldStart(now: Date, inAnkiNow: Bool, ankiLastSeen: Date?, timerStarts: [Date]) -> Bool {
        guard let lastAnki = inAnkiNow ? now : ankiLastSeen,
              now.timeIntervalSince(lastAnki) <= recentWindow else { return false }
        // Anki を見たあとで、ほかの予定のタイマーを始めていたら、その予定に移ったとみる
        return !timerStarts.contains { $0 > lastAnki }
    }

    /// 戻ったときの、離脱の終わりの時刻(離れているあいだに始めたほかの予定のタイマーがあれば、その時刻)
    static func returnTime(now: Date, since: Date?, timerStarts: [Date]) -> Date {
        guard let since else { return now }
        return ([now] + timerStarts.filter { $0 > since }).min() ?? now
    }

    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var entries: [Entry] {
        guard let data = defaults.data(forKey: Self.entriesKey),
              let list = try? JSONDecoder().decode([Entry].self, from: data) else { return [] }
        return list
    }

    /// 今離れている最中なら、離れた時刻
    var pendingSince: Date? {
        defaults.object(forKey: Self.pendingKey) as? Date
    }

    /// 離れたときに決めた、離脱を終わりにする時刻
    var pendingUntil: Date? {
        defaults.object(forKey: Self.untilKey) as? Date
    }

    /// 離れた(ホーム画面に行った・画面を閉じた)。until: 次の予定の開始時刻(そこで離脱を終わりにする)
    func markLeft(at date: Date, until: Date? = nil) {
        // 前の回が閉じていなければ、そのまま(いちばん最初に離れた時刻から数える)
        guard pendingSince == nil else { return }
        defaults.set(date, forKey: Self.pendingKey)
        if let until { defaults.set(until, forKey: Self.untilKey) } else { defaults.removeObject(forKey: Self.untilKey) }
    }

    /// 戻った。記録に足した秒数を返す(離れていなかった・短すぎたら 0)
    @discardableResult
    func markReturned(at date: Date) -> TimeInterval {
        guard let since = pendingSince else { return 0 }
        let until = pendingUntil ?? .distantFuture
        defaults.removeObject(forKey: Self.pendingKey)
        defaults.removeObject(forKey: Self.untilKey)
        let end = min(date, until, since.addingTimeInterval(Self.maxSeconds))
        let seconds = end.timeIntervalSince(since)
        guard seconds >= Self.minSeconds else { return 0 }
        var list = entries
        list.append(Entry(start: since, end: end))
        // 古い記録は消す
        let border = date.addingTimeInterval(-Double(Self.keepDays) * 24 * 3600)
        list.removeAll { $0.end < border }
        if let data = try? JSONEncoder().encode(list) { defaults.set(data, forKey: Self.entriesKey) }
        return seconds
    }

    /// その日(0時〜24時)の離脱の合計(秒)。日をまたいだ回は、その日の分だけ数える。
    /// 今離れている最中の分は入れない(戻ったときに足す)
    func totalSeconds(on dayKey: String, calendar: Calendar = DayKey.gregorian()) -> TimeInterval {
        // DayKey.date は「その日の正午」を返すので、0時にそろえる
        guard let noon = DayKey.date(from: dayKey, calendar: calendar) else { return 0 }
        let dayStart = calendar.startOfDay(for: noon)
        guard let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) else { return 0 }
        return entries.reduce(0) { sum, entry in
            let start = max(entry.start, dayStart)
            let end = min(entry.end, dayEnd)
            return sum + max(0, end.timeIntervalSince(start))
        }
    }

    /// その日の離脱の回数(その日に始まった回)
    func count(on dayKey: String, calendar: Calendar = DayKey.gregorian()) -> Int {
        entries.filter { DayKey.string(from: $0.start, calendar: calendar) == dayKey }.count
    }

    /// ログアウトしたとき
    func clear() {
        defaults.removeObject(forKey: Self.entriesKey)
        defaults.removeObject(forKey: Self.pendingKey)
        defaults.removeObject(forKey: Self.untilKey)
    }
}
