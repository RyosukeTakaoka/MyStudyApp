import Foundation

// アラーム(① 朝起きる ② 遅れても TAC に行く)の「いつ鳴らすか」を決める計算だけのファイル。
// iPhone の機能(AlarmKit・位置情報)には触らないので、Linux のテストでも確かめられます。

/// アラームの種類
enum AlarmKind: String, Codable, Sendable {
    /// 朝起きる(予定の「起きる」の時刻)
    case wake
    /// 家を出る(予定の「家→TAC」の時刻)。家の円の中にいるときだけ鳴らす
    case leave
}

/// 家の円の中にいるか(iPhone が見張った結果。サーバーには送らない)
enum HomePresence: String, Codable, Sendable {
    case inside
    case outside
    case unknown
}

/// その日の1回分のアラーム(何度か鳴らす1まとまり)。パスワードを入れると、まとめて止まる
struct AlarmSession: Equatable, Sendable, Identifiable {
    var kind: AlarmKind
    /// その日の日付("2026-12-10")
    var day: String
    /// 鳴らす時刻(1回目・2回目…)。止めずにいたときの、はじめの予定
    var fireDates: [Date]
    /// 「止める」を押したあと、次に鳴らす時刻(スヌーズ)。nil = まだ一度も止めていない
    var resumeAt: Date? = nil

    var id: String { Self.makeId(kind: kind, day: day) }
    var start: Date { fireDates.first ?? .distantPast }
    var end: Date { fireDates.last ?? .distantPast }

    /// これから実際に鳴らす時刻。
    /// 止めたことがあれば「止めた時刻 + 間隔」から同じ間隔で、最後の回(end)まで。
    /// まだ止めていなければ、はじめの予定のまま
    var pendingFires: [Date] {
        guard let resumeAt else { return fireDates }
        let interval = AlarmPlanner.interval(for: kind)
        var result: [Date] = []
        var fire = resumeAt
        while fire <= end {
            result.append(fire)
            fire = fire.addingTimeInterval(interval)
        }
        return result
    }

    static func makeId(kind: AlarmKind, day: String) -> String { "\(kind.rawValue)|\(day)" }
}

/// iPhone に予約するアラーム1回分
struct PlannedAlarm: Equatable, Sendable {
    /// 毎回同じ内容なら同じ id(予約し直すときに、変わっていないものはそのままにするため)
    var id: UUID
    var sessionId: String
    var kind: AlarmKind
    var day: String
    var fire: Date
    /// 何回目か(0 = 1回目)
    var index: Int
}

/// 計算に使う設定(端末に保存してある値を集めたもの)
struct AlarmPlanSettings: Equatable, Sendable {
    var wakeEnabled = false
    /// 朝のアラームを使い始めた時刻(これより前の時刻のアラームは作らない。オンにした瞬間に止められなくなるのを防ぐ)
    var wakeSince: Date? = nil
    /// 「起きる」の予定が無い日にも鳴らす時刻(0時からの分。nil = 予定が無い日は鳴らさない)
    var fallbackWakeMinutes: Int? = nil
    var leaveEnabled = false
    /// TAC のアラームを使い始めた時刻(自宅を登録し直したときも、この時刻を新しくする)
    var leaveSince: Date? = nil
    var presence: HomePresence = .unknown
    /// パスワードで止めた回("wake|2026-12-10" の形)
    var dismissed: Set<String> = []
    /// 「止める」を押した回と、次に鳴らす時刻(スヌーズ)。キーは dismissed と同じ形
    var snoozedUntil: [String: Date] = [:]
}

enum AlarmPlanner {
    /// 朝: 2分おきに 16 回(30分)
    static let wakeInterval: TimeInterval = 2 * 60
    static let wakeCount = 16
    /// 家を出る: 5分おきに 13 回(60分)
    static let leaveInterval: TimeInterval = 5 * 60
    static let leaveCount = 13
    /// 最後に鳴ってから、この時間まではパスワードの画面を出す
    static let grace: TimeInterval = 10 * 60
    /// 1つの回につき、iPhone に先に予約しておく数(これから鳴る分)。
    /// AlarmKit は、たくさん続けて予約すると鳴らないことがある(Apple の説明)ので、少しだけにする。
    /// 「止める」を押すたびに、次の分を予約し直す
    static let upcomingPerSession = 6
    /// 行き先の目印
    static let leaveKeyword = "TAC"

    // MARK: - 題名の読み方

    /// 題名を比べやすくする(空白を消す・矢印をそろえる・英字を大文字に)
    static func normalized(_ title: String) -> String {
        var text = title.uppercased()
        for space in [" ", "\u{3000}", "\t"] {
            text = text.replacingOccurrences(of: space, with: "")
        }
        for arrow in ["->", "➡️", "➡", "⇒", "⇨", "＞", ">"] {
            text = text.replacingOccurrences(of: arrow, with: "→")
        }
        return text
    }

    /// 「起きる」の予定か(題名が「起きる」「起床」で始まる、時刻のある予定)
    static func isWakeItem(_ item: PlanItem) -> Bool {
        guard item.isBlock, !item.isSleep, item.startMinutes != nil else { return false }
        let title = normalized(item.title)
        return title.hasPrefix("起きる") || title.hasPrefix("起床")
    }

    // MARK: - 時刻を決める

    /// その日に起きる時刻。
    /// ① 予定の「起きる」 → ② 睡眠の予定(前の夜)の起きる時刻 → ③ 予定が無い日の時刻(設定したときだけ)
    static func wakeTime(day: String, items: [PlanItem], sleeps: [SleepPlan],
                         fallbackMinutes: Int?, calendar: Calendar = DayKey.gregorian()) -> Date? {
        let wakeItems = items
            .filter { $0.date == day && isWakeItem($0) }
            .compactMap { $0.startMinutes }
        if let minutes = wakeItems.min() {
            return DayKey.date(dayKey: day, minutes: minutes, calendar: calendar)
        }
        let previousNight = DayKey.adding(-1, to: day, calendar: calendar)
        if let sleep = sleeps.first(where: { $0.night == previousNight }),
           DayKey.today(now: sleep.endAt, calendar: calendar) == day {
            return sleep.endAt
        }
        if let fallbackMinutes {
            return DayKey.date(dayKey: day, minutes: fallbackMinutes, calendar: calendar)
        }
        return nil
    }

    /// その日に TAC へ家を出る時刻。
    /// ① 「家→TAC」で始まる予定の開始 → ② TAC の予定がある日の「家を出る用意」の終わり・「家を出る」の開始
    static func leaveTime(day: String, items: [PlanItem], calendar: Calendar = DayKey.gregorian()) -> Date? {
        let dayItems = items.filter { $0.date == day && $0.isBlock && !$0.isSleep }
        let keyword = normalized(leaveKeyword)
        var candidates: [Int] = dayItems
            .filter { normalized($0.title).contains("家→" + keyword) }
            .compactMap { $0.startMinutes }
        if candidates.isEmpty, dayItems.contains(where: { normalized($0.title).contains(keyword) }) {
            for item in dayItems {
                let title = normalized(item.title)
                if title.contains("家を出る用意") || title.contains("家を出る準備") {
                    if let minutes = item.endMinutes ?? item.startMinutes { candidates.append(minutes) }
                } else if title.contains("家を出る") {
                    if let minutes = item.startMinutes { candidates.append(minutes) }
                }
            }
        }
        guard let minutes = candidates.min() else { return nil }
        return DayKey.date(dayKey: day, minutes: minutes, calendar: calendar)
    }

    /// 学校のある日か(科目が「学校」の予定、または題名が「学校」「通学」「登校」で始まる・「→学校」をふくむ予定がある)。
    /// 「明日(学校)の持ち物」のように、題名の途中に「学校」と書いてあるだけの予定は数えない
    static func isSchoolDay(day: String, items: [PlanItem]) -> Bool {
        items.contains { item in
            guard item.date == day, item.isBlock, !item.isSleep else { return false }
            if item.subject == "学校" { return true }
            let title = normalized(item.title)
            return title.hasPrefix("学校") || title.hasPrefix("通学") || title.hasPrefix("登校") || title.contains("→学校")
        }
    }

    /// アラームを使う日か: 学校の日ではなく、「家→TAC」(TAC に家から出かける)予定がある日だけ
    static func alarmLeaveTime(day: String, items: [PlanItem], calendar: Calendar = DayKey.gregorian()) -> Date? {
        guard !isSchoolDay(day: day, items: items) else { return nil }
        return leaveTime(day: day, items: items, calendar: calendar)
    }

    /// スヌーズの間隔(朝は2分・家を出るは5分)
    static func interval(for kind: AlarmKind) -> TimeInterval {
        kind == .wake ? wakeInterval : leaveInterval
    }

    /// 「止める」を押したあと、次に鳴らす時刻(押した時刻 + 間隔)
    static func resumeDate(stoppedAt: Date, kind: AlarmKind) -> Date {
        stoppedAt.addingTimeInterval(interval(for: kind))
    }

    static func fireDates(start: Date, interval: TimeInterval, count: Int) -> [Date] {
        (0..<max(count, 1)).map { start.addingTimeInterval(Double($0) * interval) }
    }

    // MARK: - まとめて決める

    /// 鳴らす回の一覧(今日と明日)。もう終わった回・パスワードで止めた回は入れない。
    /// どちらのアラームも「家→TAC」の日だけ。学校の日・家にいる日は鳴らさない
    static func sessions(days: [String], items: [PlanItem], sleeps: [SleepPlan],
                         settings: AlarmPlanSettings, now: Date,
                         calendar: Calendar = DayKey.gregorian()) -> [AlarmSession] {
        var result: [AlarmSession] = []
        for day in days {
            guard let leave = alarmLeaveTime(day: day, items: items, calendar: calendar) else { continue }
            if settings.wakeEnabled,
               let start = wakeTime(day: day, items: items, sleeps: sleeps,
                                    fallbackMinutes: settings.fallbackWakeMinutes, calendar: calendar),
               start > (settings.wakeSince ?? .distantFuture) {
                result.append(AlarmSession(kind: .wake, day: day,
                                           fireDates: fireDates(start: start, interval: wakeInterval, count: wakeCount)))
            }
            // 家を出るアラームは、家の円の中にいるとわかっているときだけ(外・わからないときは鳴らさない)
            if settings.leaveEnabled, settings.presence == .inside,
               leave > (settings.leaveSince ?? .distantFuture) {
                result.append(AlarmSession(kind: .leave, day: day,
                                           fireDates: fireDates(start: leave, interval: leaveInterval, count: leaveCount)))
            }
        }
        return result
            .filter { session in
                !settings.dismissed.contains(session.id) && session.end.addingTimeInterval(grace) >= now
            }
            .map { session in
                // 止めたことがある回は、止めた時刻から数え直す(その回の中の時刻だけ使う)
                var session = session
                if let resume = settings.snoozedUntil[session.id], resume >= session.start {
                    session.resumeAt = resume
                }
                return session
            }
    }

    /// iPhone に予約するアラーム。少し前に鳴った分も入れておく(鳴っている最中のものを消さないため)。
    /// これから鳴る分は、1つの回につき upcomingPerSession 個まで
    static func alarms(for sessions: [AlarmSession], now: Date) -> [PlannedAlarm] {
        sessions.flatMap { session -> [PlannedAlarm] in
            var upcoming = 0
            var result: [PlannedAlarm] = []
            for (index, fire) in session.pendingFires.enumerated() {
                guard fire.addingTimeInterval(grace) >= now else { continue }
                if fire > now {
                    guard upcoming < upcomingPerSession else { break }
                    upcoming += 1
                }
                let key = "\(session.id)|\(index)|\(Int(fire.timeIntervalSince1970))"
                result.append(PlannedAlarm(id: stableUUID(key), sessionId: session.id, kind: session.kind,
                                           day: session.day, fire: fire, index: index))
            }
            return result
        }
    }

    /// 今パスワードの画面を出すべき回(鳴り始めてから、最後の回の少しあとまで)
    static func activeSession(_ sessions: [AlarmSession], now: Date) -> AlarmSession? {
        sessions
            .filter { $0.start <= now && now <= $0.end.addingTimeInterval(grace) }
            .min { $0.start < $1.start }
    }

    /// 止めた回の記録のうち、古いもの(3日より前)を捨てる
    static func pruneDismissed(_ dismissed: Set<String>, today: String,
                               calendar: Calendar = DayKey.gregorian()) -> Set<String> {
        let oldest = DayKey.adding(-3, to: today, calendar: calendar)
        return dismissed.filter { key in
            guard let day = key.split(separator: "|").last.map(String.init) else { return false }
            return day >= oldest
        }
    }

    /// 文字から、いつも同じ UUID を作る(FNV-1a を2回)
    static func stableUUID(_ text: String) -> UUID {
        func fnv(_ seed: UInt64) -> UInt64 {
            var hash = seed
            for byte in text.utf8 {
                hash ^= UInt64(byte)
                hash = hash &* 0x100000001b3
            }
            return hash
        }
        let a = fnv(0xcbf29ce484222325)
        let b = fnv(0x84222325cbf29ce4)
        var bytes = [UInt8](repeating: 0, count: 16)
        for i in 0..<8 {
            bytes[i] = UInt8((a >> (56 - 8 * UInt64(i))) & 0xff)
            bytes[8 + i] = UInt8((b >> (56 - 8 * UInt64(i))) & 0xff)
        }
        bytes[6] = (bytes[6] & 0x0f) | 0x50   // UUID の形(版 5)
        bytes[8] = (bytes[8] & 0x3f) | 0x80
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }
}
