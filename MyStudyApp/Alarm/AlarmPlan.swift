import Foundation

// アラーム(① 朝起きる ② 遅れても TAC・学校に行く)の「いつ鳴らすか」を決める計算だけのファイル。
// TAC の日も学校の日も鳴らす。学校の授業のあいだに入る時刻には鳴らさない。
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
    /// 「スヌーズ」を押したあと、次に鳴らす時刻。nil = まだ一度も押していない
    var resumeAt: Date? = nil
    /// 鳴らさない時間帯(学校の授業のあいだ)。スヌーズのあとの時刻にも使う
    var quietRanges: [Range<Date>] = []
    /// 家を出る: 予定の出発時刻(0時からの分)。同じ日でも出発時刻を組み直したら、別の回として鳴らすため
    var leaveMinutes: Int? = nil
    /// 家を出る: この時刻までは、パスワードの画面を出さない(パスワードで10分止めた・シャワーが終わって10分以内)
    var quietUntil: Date? = nil

    var id: String { Self.makeId(kind: kind, day: day, leaveMinutes: leaveMinutes) }
    var start: Date { fireDates.first ?? .distantPast }
    var end: Date { fireDates.last ?? .distantPast }

    /// これから実際に鳴らす時刻。
    /// スヌーズを押したことがあれば「押した時刻 + 間隔」から同じ間隔で、最後の回(end)の少しあと(grace)まで。
    /// (パスワードの画面を出すのも end + grace までなので、それに合わせる)
    /// まだ押していなければ、はじめの予定のまま
    var pendingFires: [Date] {
        guard let resumeAt else { return fireDates }
        let interval = AlarmPlanner.interval(for: kind)
        let last = end.addingTimeInterval(AlarmPlanner.grace)
        var result: [Date] = []
        var fire = resumeAt
        while fire <= last {
            if !isQuiet(fire) { result.append(fire) }
            fire = fire.addingTimeInterval(interval)
        }
        return result
    }

    /// 授業のあいだの時刻か
    func isQuiet(_ date: Date) -> Bool { quietRanges.contains { $0.contains(date) } }

    /// 朝は "wake|2026-12-26"、家を出るは出発時刻も入れて "leave|0825|2026-12-26"(日付はいつも最後)
    static func makeId(kind: AlarmKind, day: String, leaveMinutes: Int? = nil) -> String {
        guard let leaveMinutes else { return "\(kind.rawValue)|\(day)" }
        return "\(kind.rawValue)|" + String(format: "%02d%02d", leaveMinutes / 60, leaveMinutes % 60) + "|\(day)"
    }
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
    /// もう鳴らさない回("wake|2026-12-10"・"leave|0825|2026-12-10" の形)。
    /// 朝はパスワードで止めた回、家を出るは「今日は出かけない」にした回・もう出かけた回
    var dismissed: Set<String> = []
    /// 「スヌーズ」を押した回と、次に鳴らす時刻。キーは dismissed と同じ形
    var snoozedUntil: [String: Date] = [:]
    /// 家を出る: パスワードで10分止めた回と、パスワードの画面をまた出してよい時刻
    var quietUntil: [String: Date] = [:]
    /// 出発ロック(家を出るまでスマホを使えなくする)
    var lockEnabled = false
    /// 出発ロックを使い始めた時刻(オンにした瞬間にかからないように、これより前の出発時刻では、かけない)
    var lockSince: Date? = nil
}

enum AlarmPlanner {
    /// 朝: 2分おきに 16 回(30分)
    static let wakeInterval: TimeInterval = 2 * 60
    static let wakeCount = 16
    /// 家を出る: 5分おきに 13 回(60分)
    static let leaveInterval: TimeInterval = 5 * 60
    static let leaveCount = 13
    /// 家を出る: シャワーの予定を「完了」にしてから、鳴らすまでの時間
    static let afterShower: TimeInterval = 10 * 60
    /// 家を出る: シャワーが早く終わっても、予定の出発時刻よりこれ以上は早く鳴らさない(TAC が開く前に着かないように)
    static let earliestLead: TimeInterval = 15 * 60
    /// 家を出る: パスワードで止めても、家にいれば、これだけたつとまた鳴らす
    static let leavePause: TimeInterval = 10 * 60
    /// 家を出る: シャワーが遅れても、予定の出発時刻からこの時間でおしまいにする(出発ロックと同じ長さ)
    static let leaveLimit: TimeInterval = LeaveLock.maxDuration
    /// 最後に鳴ってから、この時間まではパスワードの画面を出す
    static let grace: TimeInterval = 10 * 60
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

    /// その日に TAC・学校へ家を出る時刻。
    /// ① 「家→TAC」で始まる予定の開始(学校の日は「家→学校」で始まる予定の開始も)
    /// → ② TAC の予定がある日・学校の日の「家を出る用意」の終わり・「家を出る」の開始
    static func leaveTime(day: String, items: [PlanItem], calendar: Calendar = DayKey.gregorian()) -> Date? {
        let dayItems = items.filter { $0.date == day && $0.isBlock && !$0.isSleep }
        let keyword = normalized(leaveKeyword)
        let schoolDay = isSchoolDay(day: day, items: items)
        var candidates: [Int] = dayItems
            .filter { item in
                let title = normalized(item.title)
                return title.contains("家→" + keyword) || (schoolDay && title.hasPrefix("家→学校"))
            }
            .compactMap { $0.startMinutes }
        if candidates.isEmpty, schoolDay || dayItems.contains(where: { normalized($0.title).contains(keyword) }) {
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

    /// 家を出る前の「シャワー」の予定(題名が「シャワー」で始まる)を「完了」にした時刻。まだなら nil。
    /// 出発の予定よりあとに入っているシャワー(夜など)は見ない
    static func showerDoneAt(day: String, items: [PlanItem], leave: Date,
                             calendar: Calendar = DayKey.gregorian()) -> Date? {
        items.compactMap { item -> Date? in
            guard item.date == day, item.isBlock, !item.isSleep, item.done, let doneAt = item.doneAt,
                  normalized(item.title).hasPrefix("シャワー"),
                  let minutes = item.startMinutes,
                  let start = DayKey.date(dayKey: day, minutes: minutes, calendar: calendar), start <= leave,
                  DayKey.today(now: doneAt, calendar: calendar) == day
            else { return nil }
            return doneAt
        }.max()
    }

    /// 家を出るアラームの、鳴らし始めと終わり。
    /// ・ふつうは、予定の出発時刻から 60 分
    /// ・シャワーを「完了」にしたら、その 10 分後から(予定より早くても、15 分前まで)。遅れたら、そこから 60 分
    static func leaveSpan(leave: Date, showerDoneAt: Date?) -> (start: Date, end: Date) {
        let usual = Double(leaveCount - 1) * leaveInterval
        guard let ready = showerDoneAt?.addingTimeInterval(afterShower) else {
            return (leave, leave.addingTimeInterval(usual))
        }
        let start = ready < leave ? max(ready, leave.addingTimeInterval(-earliestLead)) : leave
        let end = min(max(leave, ready).addingTimeInterval(usual), leave.addingTimeInterval(leaveLimit))
        return (start, end)
    }

    /// 学校のある日か。学校に行く予定(授業そのもの・通学)が時間つきである日だけ。
    /// - 数える: 「学校」「学校(終業式)」「学校・見学会」、「学校→TAC:…」、「通学」「登校」で始まる予定、「→学校」をふくむ予定、
    ///   題名に「授業」が入った予定(例「授業(補習)」。ただし「授業の復習」のような勉強の言葉があれば数えない)
    /// - 数えない: 科目が「学校」でも、宿題・学校の問題集(例「数学Ⅱ 冬休み課題 6〜10問目」「論理表現Ⅱ Navibook」)。
    ///   宿題は科目「学校」で入れる決まり(12/16)なので、科目で判断すると冬休みの TAC の日もアラームが止まってしまう
    /// - 「明日(学校)の持ち物」のように、題名の途中に「学校」と書いてあるだけの予定も数えない
    /// - 科目が「授業」の予定がある日も、学校の日
    static func isSchoolDay(day: String, items: [PlanItem]) -> Bool {
        items.contains { item in
            guard item.date == day, item.isBlock, !item.isSleep else { return false }
            if item.subject.trimmingCharacters(in: .whitespaces) == StudyKind.classSubject { return true }
            let raw = item.title.trimmingCharacters(in: .whitespaces)
            if StudyKind.isSchoolClass(raw) { return true }
            let title = normalized(item.title)
            if title.hasPrefix("学校→") || title.hasPrefix("通学") || title.hasPrefix("登校") || title.contains("→学校") {
                return true
            }
            let hasStudyWord = StudyKind.studyWords.contains(where: { item.title.contains($0) })
            return title.contains("授業") && !hasStudyWord
        }
    }

    /// 家を出るアラームの時刻(TAC の日・学校の日。無ければ nil)
    static func alarmLeaveTime(day: String, items: [PlanItem], calendar: Calendar = DayKey.gregorian()) -> Date? {
        leaveTime(day: day, items: items, calendar: calendar)
    }

    /// 鳴らさない時間帯: その日の学校の授業の予定(科目「授業」・題名「学校」「学校(…)」・題名に「授業」)の開始〜終了
    static func quietRanges(day: String, items: [PlanItem], calendar: Calendar = DayKey.gregorian()) -> [Range<Date>] {
        items.compactMap { item in
            guard item.date == day, item.isBlock, !item.isSleep,
                  StudyKind.isClass(subject: item.subject, title: item.title),
                  let startMinutes = item.startMinutes, let endMinutes = item.endMinutes, endMinutes > startMinutes,
                  let start = DayKey.date(dayKey: day, minutes: startMinutes, calendar: calendar),
                  let end = DayKey.date(dayKey: day, minutes: endMinutes, calendar: calendar)
            else { return nil }
            return start..<end
        }
    }

    /// スヌーズの間隔(朝は2分・家を出るは5分)
    static func interval(for kind: AlarmKind) -> TimeInterval {
        kind == .wake ? wakeInterval : leaveInterval
    }

    /// 「スヌーズ」を押したあと、次に鳴らす時刻(押した時刻 + 間隔)
    static func resumeDate(stoppedAt: Date, kind: AlarmKind) -> Date {
        stoppedAt.addingTimeInterval(interval(for: kind))
    }

    static func fireDates(start: Date, interval: TimeInterval, count: Int) -> [Date] {
        (0..<max(count, 1)).map { start.addingTimeInterval(Double($0) * interval) }
    }

    // MARK: - まとめて決める

    /// 鳴らす回の一覧(今日と明日)。もう終わった回・パスワードで止めた回は入れない。
    /// 「家→TAC」の日と学校の日だけ鳴らす(家にいる日は鳴らさない)。学校の授業のあいだの時刻は鳴らさない
    static func sessions(days: [String], items: [PlanItem], sleeps: [SleepPlan],
                         settings: AlarmPlanSettings, now: Date,
                         calendar: Calendar = DayKey.gregorian()) -> [AlarmSession] {
        var result: [AlarmSession] = []
        for day in days {
            let leave = alarmLeaveTime(day: day, items: items, calendar: calendar)
            guard leave != nil || isSchoolDay(day: day, items: items) else { continue }
            let quiet = quietRanges(day: day, items: items, calendar: calendar)
            func make(_ kind: AlarmKind, start: Date, interval: TimeInterval, count: Int, leaveMinutes: Int? = nil) {
                let fires = fireDates(start: start, interval: interval, count: count)
                    .filter { fire in !quiet.contains { $0.contains(fire) } }
                guard !fires.isEmpty else { return }
                result.append(AlarmSession(kind: kind, day: day, fireDates: fires, quietRanges: quiet,
                                           leaveMinutes: leaveMinutes))
            }
            if settings.wakeEnabled,
               let start = wakeTime(day: day, items: items, sleeps: sleeps,
                                    fallbackMinutes: settings.fallbackWakeMinutes, calendar: calendar),
               start > (settings.wakeSince ?? .distantFuture) {
                make(.wake, start: start, interval: wakeInterval, count: wakeCount)
            }
            // 家を出るアラームは、家の円の中にいるとわかっているときだけ(外・わからないときは鳴らさない)
            if settings.leaveEnabled, settings.presence == .inside, let leave,
               leave > (settings.leaveSince ?? .distantFuture) {
                let shower = showerDoneAt(day: day, items: items, leave: leave, calendar: calendar)
                let span = leaveSpan(leave: leave, showerDoneAt: shower)
                let count = Int(span.end.timeIntervalSince(span.start) / leaveInterval) + 1
                make(.leave, start: span.start, interval: leaveInterval, count: count,
                     leaveMinutes: DayKey.minutesOfDay(leave, calendar: calendar))
                // シャワーが予定の出発時刻のあとに終わったら、鳴っていても一度止めて、10分後にまた鳴らす
                if let shower, let last = result.indices.last, result[last].kind == .leave, result[last].day == day {
                    let ready = shower.addingTimeInterval(afterShower)
                    if ready > leave {
                        result[last].resumeAt = ready
                        result[last].quietUntil = ready
                    }
                }
            }
        }
        return result
            .filter { session in
                !settings.dismissed.contains(session.id) && session.end.addingTimeInterval(grace) >= now
            }
            .map { session in
                // 止めたことがある回は、止めた時刻から数え直す(その回の中の時刻だけ使う)
                var session = session
                // (家を出るで、シャワーの「完了」の10分後のほうがあとなら、そちらまで待つ)
                if let resume = settings.snoozedUntil[session.id], resume >= session.start {
                    session.resumeAt = max(resume, session.resumeAt ?? resume)
                }
                if let quiet = settings.quietUntil[session.id] {
                    session.quietUntil = max(quiet, session.quietUntil ?? quiet)
                }
                return session
            }
    }

    // MARK: - 出発ロック(家を出るまでスマホを使えなくする)

    /// もう始まっていて、まだ終わっていない出発の回の名前(出発時刻から 4 時間まで)。
    /// 出かけて帰ってきたとき・「今日は出かけない」のときに、その回を終わりにするのに使う
    static func startedLeaveIds(days: [String], items: [PlanItem], now: Date,
                                calendar: Calendar = DayKey.gregorian()) -> [String] {
        leaveWindows(days: days, items: items, calendar: calendar)
            .filter { $0.start <= now && now < $0.end }
            .map(\.id)
    }

    /// 出発ロックの時間帯(今日・明日)。家にいるかどうかは、かけるときに見る(LeaveLockState)
    static func lockWindows(days: [String], items: [PlanItem], settings: AlarmPlanSettings, now: Date,
                            calendar: Calendar = DayKey.gregorian()) -> [LeaveLockWindow] {
        // 家の円を見張っていないと外せないので、家を出るアラームがオンのときだけ
        guard settings.leaveEnabled, settings.lockEnabled else { return [] }
        let since = max(settings.leaveSince ?? .distantFuture, settings.lockSince ?? .distantFuture)
        return leaveWindows(days: days, items: items, calendar: calendar)
            .filter { $0.start > since && $0.end > now && !settings.dismissed.contains($0.id) }
    }

    private static func leaveWindows(days: [String], items: [PlanItem], calendar: Calendar) -> [LeaveLockWindow] {
        days.compactMap { day in
            guard let leave = alarmLeaveTime(day: day, items: items, calendar: calendar) else { return nil }
            let id = AlarmSession.makeId(kind: .leave, day: day,
                                         leaveMinutes: DayKey.minutesOfDay(leave, calendar: calendar))
            return LeaveLockWindow(id: id, start: leave, end: leave.addingTimeInterval(LeaveLock.maxDuration))
        }
    }

    /// 予約するとき、これより近い時刻のものは「もう間に合わない」とみなして、その次を予約する
    static let bookingMargin: TimeInterval = 5

    /// その回のこれから鳴らす全部の時刻を、予約の形にしたもの(id は時刻と回の中の順番から決まる)
    static func allAlarms(for session: AlarmSession) -> [PlannedAlarm] {
        session.pendingFires.enumerated().map { index, fire in
            let key = "\(session.id)|\(index)|\(Int(fire.timeIntervalSince1970))"
            return PlannedAlarm(id: stableUUID(key), sessionId: session.id, kind: session.kind,
                                day: session.day, fire: fire, index: index)
        }
    }

    /// iPhone に予約するアラーム。1つの回につき、予約するのは「次に鳴る1回」だけ。
    ///
    /// AlarmKit では、鳴っているアラームがあるときに次のアラームの時刻が来ると、
    /// 両方とも音が消えてしまう(鳴っている扱いのまま無音になる)。
    /// だから、同じ回のアラームを重ねて予約しない:
    /// ・もう鳴った分が、まだ iPhone に残っている(alive = 鳴っている最中)なら、それは消さずに残し、次の分は予約しない
    ///   (止めずに放っておくと、1回目がずっと鳴り続ける)
    /// ・もう鳴った分が iPhone に残っていなければ(止めた・鳴りやんだ・スヌーズの処理が動かなかった)、
    ///   次の1回を予約する。前は「もう鳴った分がある回は、次を予約しない」決まりだったので、
    ///   スヌーズの処理が動かなかったとき、その朝はもう二度と鳴らなかった(12/18 の朝)
    /// ・「スヌーズ」を押したら、押した時刻 + 間隔 の1回を予約する(alarmStopped)
    ///
    /// alive: 今 iPhone(AlarmKit)に入っているアラームの id(鳴っている最中のものもふくむ)
    static func alarms(for sessions: [AlarmSession], now: Date, alive: Set<UUID>) -> [PlannedAlarm] {
        sessions.flatMap { session -> [PlannedAlarm] in
            let all = allAlarms(for: session)
            let ringing = all.filter { $0.fire <= now && alive.contains($0.id) }
            if !ringing.isEmpty { return ringing }
            return Array(all.filter { $0.fire > now.addingTimeInterval(bookingMargin) }.prefix(1))
        }
    }

    /// 今パスワードの画面を出すべき回(鳴り始めてから、最後の回の少しあとまで。quietUntil までは出さない)
    static func activeSession(_ sessions: [AlarmSession], now: Date) -> AlarmSession? {
        sessions
            .filter { $0.start <= now && now <= $0.end.addingTimeInterval(grace) && ($0.quietUntil ?? .distantPast) <= now }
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
