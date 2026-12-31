import Foundation

// アプリから離れた(離脱した)時間の記録。
// 離脱とみなすとき: アプリを閉じた(ホーム画面に行った・画面を消した)とき、予定のタイマーが1つも動いていないとき
// (どの画面で閉じても。12/21 夜から。前は Anki の画面だけだった)。
// 離脱の終わり: アプリに戻った時刻。ただし、離れているあいだに予定のタイマーを始めたら、その時刻で終わりにする。
// ・1回ごとに「離れた時刻〜戻った時刻」を残し、日ごとの合計を出す(円グラフの下の「離脱」)
// ・この端末の中だけに保存する(14日分)
// ・1回の長さに上限はない(12/21 夜から。前は 60分まで)。寝ているあいだも離脱になる
struct AnkiAwayLog {
    struct Entry: Codable, Equatable {
        var start: Date
        var end: Date
    }

    /// これより短い離脱は数えない(通知を見て、すぐ戻ったときなど)
    static let minSeconds: TimeInterval = 5
    static let keepDays = 14
    static let entriesKey = "anki.away.entries"
    /// 今離れている最中なら、離れた時刻(アプリが終了しても残るように保存する)
    static let pendingKey = "anki.away.since"
    /// 今離れている最中なら、そこで離脱を終わりにする時刻(次の予定の開始時刻)
    static let untilKey = "anki.away.until"
    /// 戻ったときの、離脱の終わりの時刻(離れているあいだに始めた予定のタイマーがあれば、その時刻)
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
        let end = min(date, until)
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

    /// from〜to のあいだの離脱の合計(秒)。今離れている最中の分は入れない。
    /// synced: サーバーから読んだ記録(全部の科目)。離脱だけを数え、重なっている分は1回だけ数える。
    /// 同じ id の記録がサーバーにあれば、サーバーのほうを使う(あとから睡眠・生活に変えた分を、離脱に数えないため)
    func totalSeconds(from: Date, to: Date, synced: [StudySession] = []) -> TimeInterval {
        let syncedIds = Set(synced.map(\.id))
        let local = entries.filter { !syncedIds.contains(Self.sessionId(start: $0.start)) }
        let remote = synced.filter { $0.subject == DayTimeline.awaySubject }
            .map { Entry(start: $0.startedAt, end: $0.endedAt) }
        let pieces = (local + remote)
            .map { (start: max($0.start, from), end: min($0.end, to)) }
            .filter { $0.end > $0.start }
            .sorted { $0.start < $1.start }
        var total: TimeInterval = 0
        var counted = from   // ここまでは数え終わった
        for piece in pieces {
            total += max(0, piece.end.timeIntervalSince(max(piece.start, counted)))
            counted = max(counted, piece.end)
        }
        return total
    }

    /// ダイナミックアイランドに出す「今日の離脱」を数え始める時刻と、次に 0 に戻す時刻。
    /// 区切りは 0時ではなく、その日の起きる時刻にする(寝ている時間が入ると、朝から何時間もの離脱になるため)。
    /// 起きる時刻の決め方はアラームと同じ(予定の「起きる」→ 前の夜の睡眠の予定 → 設定の起きる時刻)
    static func dayRange(now: Date, items: [PlanItem], sleeps: [SleepPlan], fallbackMinutes: Int,
                         calendar: Calendar = DayKey.gregorian()) -> (start: Date, next: Date) {
        let today = DayKey.today(now: now, calendar: calendar)
        func wake(_ offset: Int) -> Date {
            let day = DayKey.adding(offset, to: today, calendar: calendar)
            return AlarmPlanner.wakeTime(day: day, items: items, sleeps: sleeps,
                                         fallbackMinutes: fallbackMinutes, calendar: calendar)
                ?? calendar.startOfDay(for: now.addingTimeInterval(Double(offset) * 24 * 3600))
        }
        // 今日の起きる時刻より前(夜中)は、まだ前の日の続き
        let wakeToday = wake(0)
        return now < wakeToday ? (wake(-1), wakeToday) : (wakeToday, wake(1))
    }

    /// その日の離脱の回数(その日に始まった回)
    func count(on dayKey: String, calendar: Calendar = DayKey.gregorian()) -> Int {
        entries.filter { DayKey.string(from: $0.start, calendar: calendar) == dayKey }.count
    }

    /// 離れている最中の記録を、数えずに捨てる(ほかの端末で、もう終わりにして記録したとき)
    func discardPending() {
        defaults.removeObject(forKey: Self.pendingKey)
        defaults.removeObject(forKey: Self.untilKey)
    }

    /// ほかの端末で閉じた離脱を、この端末で終わりにしたときに足す(同じ始まりの記録がもうあれば足さない)
    @discardableResult
    func append(start: Date, end: Date) -> TimeInterval {
        let seconds = end.timeIntervalSince(start)
        guard seconds >= Self.minSeconds else { return 0 }
        var list = entries
        guard !list.contains(where: { abs($0.start.timeIntervalSince(start)) < 0.001 }) else { return 0 }
        list.append(Entry(start: start, end: end))
        let border = end.addingTimeInterval(-Double(Self.keepDays) * 24 * 3600)
        list.removeAll { $0.end < border }
        if let data = try? JSONEncoder().encode(list) { defaults.set(data, forKey: Self.entriesKey) }
        return seconds
    }

    /// 円グラフ・サーバーに送る形(題名・科目「離脱」。id は始まりの時刻から決めるので、どの端末で作っても同じ)
    static func session(start: Date, end: Date) -> StudySession {
        StudySession(id: sessionId(start: start), itemId: awayItemId, itemDate: DayKey.string(from: start),
                     title: DayTimeline.awaySubject, subject: DayTimeline.awaySubject,
                     startedAt: start, endedAt: end, endReason: "stop")
    }

    /// その日にかかっている離脱を、円グラフに描くための記録の形にする(この端末で数えた分)
    func sessions(on dayKey: String, calendar: Calendar = DayKey.gregorian()) -> [StudySession] {
        guard let noon = DayKey.date(from: dayKey, calendar: calendar) else { return [] }
        let dayStart = calendar.startOfDay(for: noon)
        guard let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) else { return [] }
        return entries
            .filter { $0.end > dayStart && $0.start < dayEnd }
            .map { Self.session(start: $0.start, end: $0.end) }
    }

    /// 離脱の記録につける予定の id(どの予定にもつながらない、決まった id)
    static let awayItemId = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))

    /// 離脱 1 回ごとの id(始まった時刻から決める。読みこみ直しても同じ id になる)
    static func sessionId(start: Date) -> UUID {
        var ms = UInt64(max(0, start.timeIntervalSince1970 * 1000))
        var bytes = [UInt8](repeating: 0, count: 16)
        bytes[0] = 0xA1; bytes[1] = 0x7A
        for i in (8..<16).reversed() { bytes[i] = UInt8(ms & 0xFF); ms >>= 8 }
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }

    /// ログアウトしたとき
    func clear() {
        defaults.removeObject(forKey: Self.entriesKey)
        defaults.removeObject(forKey: Self.pendingKey)
        defaults.removeObject(forKey: Self.untilKey)
    }
}
