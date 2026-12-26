import Foundation

// 「サインインしないで見てみる」の画面に出す、見本のデータ。
// サーバーとは通信せず、端末にも保存しない(閉じると消える)。

/// メモリの中だけの保存場所
@MainActor
final class MemoryStore: LocalStore {
    private var itemsById: [UUID: LocalItem] = [:]
    private var daysByDate: [String: LocalDay] = [:]

    func items(on dates: [String]) -> [LocalItem] { itemsById.values.filter { dates.contains($0.item.date) } }
    func item(id: UUID) -> LocalItem? { itemsById[id] }
    func days(on dates: [String]) -> [LocalDay] { dates.compactMap { daysByDate[$0] } }
    func pendingItems() -> [LocalItem] { itemsById.values.filter(\.needsSync) }
    func pendingDays() -> [LocalDay] { daysByDate.values.filter(\.reflectionNeedsSync) }
    func save(items: [LocalItem]) { for item in items { itemsById[item.item.id] = item } }
    func save(days: [LocalDay]) { for day in days { daysByDate[day.info.date] = day } }
    func deleteItems(ids: [UUID]) { for id in ids { itemsById[id] = nil } }
    func deleteDays(dates: [String]) { for date in dates { daysByDate[date] = nil } }
    func deleteEverything() { itemsById = [:]; daysByDate = [:] }
}

/// 通信しないサーバーのかわり。いつも同じ見本を返す(アプリでの変更は、メモリの保存場所に残る)
struct SampleAPI: PlanAPI, PlanBoardAPI {
    let data: SampleData

    func fetchItems(from: String, to: String) async throws -> [PlanItem] { data.box.items(from: from, to: to) }
    func fetchDays(from: String, to: String) async throws -> [DayInfo] { data.box.days(from: from, to: to) }
    func updateProgress(id: UUID, done: Bool, doneAt: Date?, actualMinutes: Int?, actualOverride: Int?) async throws {
        data.box.change(id) { $0.done = done; $0.doneAt = doneAt; $0.actualMinutes = actualMinutes; $0.actualOverride = actualOverride }
    }
    func saveReflection(userId: UUID, date: String, reflection: String) async throws { data.box.setReflection(reflection, on: date) }
    func insertSessions(_ sessions: [StudySession]) async throws {}
    func fetchItemSessions(itemId: UUID) async throws -> [StudySession] { data.sessions.filter { $0.itemId == itemId } }
    func upsertSessions(_ sessions: [StudySession]) async throws {}
    func deleteSessions(ids: [UUID]) async throws {}
    func setPauseReason(sessionId: UUID, reason: String) async throws -> Bool { true }
    func upsertItems(_ items: [PlanItem]) async throws { data.box.upsert(items) }
    func deleteItems(ids: [UUID]) async throws { data.box.delete(ids) }

    func fetchTermPlans(endingAfter from: String) async throws -> [TermPlan] { data.terms }
    func fetchWeeks(from: String, to: String) async throws -> [WeekPlan] { data.weeks }
    func fetchWeekGoals(from: String, to: String) async throws -> [WeekGoal] { data.box.goals }
    func updateGoalBoxes(id: UUID, doneBoxes: [Int]) async throws { data.box.changeGoal(id) { $0.doneBoxes = doneBoxes } }
    func updateGoalLabels(id: UUID, labels: [String]) async throws { data.box.changeGoal(id) { $0.boxLabels = labels } }
    func updateGoalStart(id: UUID, start: Int?) async throws { data.box.changeGoal(id) { $0.boxStart = start } }
}

/// 見本の中身を入れておく箱(いろいろな場所から同時に読み書きしても壊れないように、鍵をかける)
final class SampleBox: @unchecked Sendable {
    private let lock = NSLock()
    private var itemList: [PlanItem]
    private var goalList: [WeekGoal]
    private var reflections: [String: String] = [:]
    private let target: Int

    init(items: [PlanItem], goals: [WeekGoal], target: Int) {
        itemList = items
        goalList = goals
        self.target = target
    }

    private func locked<T>(_ body: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return body() }

    var goals: [WeekGoal] { locked { goalList } }
    func items(from: String, to: String) -> [PlanItem] { locked { itemList.filter { $0.date >= from && $0.date <= to } } }
    func days(from: String, to: String) -> [DayInfo] {
        locked {
            DayKey.keys(from: from, to: to).map { date in
                var day = DayInfo(date: date, goal: nil, reflection: reflections[date], targetMinutes: target)
                #if DEBUG
                if UserDefaults.standard.bool(forKey: "guest.dense") {
                    day.goal = "基準 Anki を午前中に終わらせる"
                    day.coachNote = "きのうは夜の経済までよく続きました。きょうは昼ごはんのあとが山なので、最初の5分だけ始めてみましょう。"
                }
                #endif
                return day
            }
        }
    }
    func change(_ id: UUID, _ body: (inout PlanItem) -> Void) {
        locked { if let index = itemList.firstIndex(where: { $0.id == id }) { body(&itemList[index]) } }
    }
    func changeGoal(_ id: UUID, _ body: (inout WeekGoal) -> Void) {
        locked { if let index = goalList.firstIndex(where: { $0.id == id }) { body(&goalList[index]) } }
    }
    func setReflection(_ text: String, on date: String) { locked { reflections[date] = text } }
    func upsert(_ items: [PlanItem]) {
        locked {
            let ids = Set(items.map(\.id))
            itemList = itemList.filter { !ids.contains($0.id) } + items
        }
    }
    func delete(_ ids: [UUID]) { locked { itemList.removeAll { ids.contains($0.id) } } }
}

/// 見本の1か月分。今日は、いまの時刻に合わせて「少しおくれている日」になるように作る
struct SampleData: Sendable {
    let box: SampleBox
    let sessions: [StudySession]
    let running: [RunningTimer]
    let terms: [TermPlan]
    let weeks: [WeekPlan]
    /// 終わりの目標(分)
    let dayEnd: Int

    static func make(now: Date = Date()) -> SampleData {
        let today = DayKey.today(now: now)
        let minute = DayKey.minutesOfDay(now)
        // 0時すぎに開いたときは、タイマーが前の日にはみ出さないようにする
        let elapsed = min(42, max(1, minute - 6))
        var items: [PlanItem] = []
        var sessions: [StudySession] = []

        func add(_ day: String, _ start: Int, _ end: Int, _ title: String, _ subject: String, actual: Int? = nil,
                 late: Int = 0, goal: String? = nil, box: [Int] = []) -> PlanItem {
            var item = PlanItem(id: UUID(), date: day, kind: "block", startTime: TimeOfDay.text(start) + ":00", endTime: TimeOfDay.text(end) + ":00",
                                title: title, subject: subject, sortOrder: items.count, source: "claude",
                                done: actual != nil, doneAt: nil, actualMinutes: actual, note: nil)
            item.weekGoalTitle = goal
            item.weekGoalBoxes = box
            items.append(item)
            if let actual, let from = DayKey.date(dayKey: day, minutes: start + late) {
                sessions.append(StudySession(itemId: item.id, itemDate: day, title: title, subject: subject,
                                             startedAt: from, endedAt: from.addingTimeInterval(TimeInterval(actual * 60)), endReason: "done"))
            }
            return item
        }

        // 今日: 朝の予定は終わり、英語が動いていて、あとの予定がのこっている
        let start = max(0, minute - elapsed - 5)
        let english = add(today, start, min(start + 90, 24 * 60 - 6), "英語リーディング", "英語", goal: "英語の長文", box: [3])
        var next = start + 105, before = start - 30
        var lastEnd = min(start + 90, 24 * 60 - 6)
        if before >= 30 { _ = add(today, before - 30, before, "単語", "英語", actual: 30, late: 2, goal: "英単語", box: [5]) }
        before -= 45
        for (title, subject, length, goal, box) in [("ゼミ資料", "学校", 90, "ゼミ資料", 2), ("ジム", "生活", 60, nil, 0),
                                                    ("アプリ開発", "その他", 120, "アプリ開発", 4)] as [(String, String, Int, String?, Int)] {
            let boxes = box == 0 ? [] : [box]
            if next + length <= 23 * 60 + 30 {
                _ = add(today, next, next + length, title, subject, goal: goal, box: boxes)
                lastEnd = next + length
                next += length + 15
            } else if before - length >= 0 {
                // 夜おそくて入らない分は、もう終わったことにする
                _ = add(today, before - length, before, title, subject, actual: length, goal: goal, box: boxes)
                before -= length + 15
            }
        }

        #if DEBUG
        func addDenseDay() {
            items.removeAll { $0.date == today }
            sessions.removeAll { $0.itemDate == today }
            let plan: [(Int, Int, String, String, Int?)] = [
                (420, 455, "予備・朝ごはん(7:35になったら、途中でもシャワーへ)", "生活", nil), (455, 495, "シャワー・用意(8:15まで)", "生活", 41),
                (495, 505, "家を出る用意(8:25に家を出る)", "生活", nil), (505, 545, "家→TAC:経済Anki 約15枚(残りはTACで)", "経済", nil),
                (545, 560, "TAC:まず民法 ミニテスト② 1問", "民法", nil), (560, 575, "TAC:民法 直し", "民法", nil),
                (575, 595, "TAC:基準Anki 今日の7枚", "鑑定理論", nil), (595, 670, "TAC:基準Anki 約30枚(もう一度は最後に。残り約22枚は18:15の枠で)", "鑑定理論", nil),
                (670, 710, "昼ごはん(TACの近く)", "生活", nil), (710, 730, "TAC:論点Anki ① 約15枚", "鑑定理論", nil),
                (730, 750, "TAC:論点Anki ② 約15枚", "鑑定理論", nil), (750, 775, "TAC:論点Anki ③ 約15枚", "鑑定理論", nil),
                (775, 790, "調べ物15分(紙にメモしたものだけ)", "鑑定理論", nil), (790, 850, "TAC:マスター問題集 答案構成", "鑑定理論", nil),
                (850, 870, "会計 計算", "会計", nil), (870, 895, "民法 論証", "民法", nil), (900, 960, "英語の宿題", "学校", nil),
                (960, 1040, "行政法規 過去問", "行政法規", nil), (1040, 1080, "TAC→家", "生活", nil), (1095, 1200, "基準Anki 残り", "鑑定理論", nil),
                (1200, 1240, "夕ごはん", "生活", nil), (1240, 1360, "経済 ミクロ", "経済", nil),
            ]
            for (start, end, title, subject, actual) in plan { _ = add(today, start, end, title, subject, actual: actual, late: 29) }
            for (from, to) in [(0.0, 190.0), (191, 484), (525.5, 526.2), (526.4, 543), (546, 570)] where to < Double(minute) {
                guard let day = DayKey.date(dayKey: today, minutes: 0) else { continue }
                sessions.append(StudySession(itemId: UUID(), itemDate: today, title: "離脱", subject: "離脱", startedAt: day.addingTimeInterval(from * 60),
                                             endedAt: day.addingTimeInterval(to * 60), endReason: "away"))
            }
            lastEnd = 1360
        }
        #endif

        // 前後の日
        let monday = DayKey.mondayOfWeek(today)
        let first = CalendarMath.monthStart(of: today)
        let days = DayKey.keys(from: min(first, monday), to: max(CalendarMath.monthEnd(first), DayKey.adding(6, to: monday)))
        for (index, day) in days.enumerated() where day != today {
            let past = day < today
            let late = [0, 4, 30, 10, -5, 18, 0, 7, 25][index % 9]
            func done(_ minutes: Int) -> Int? { past ? minutes : nil }
            _ = add(day, 9 * 60, 10 * 60 + 30, "英語リーディング", "英語", actual: done(80))
            _ = add(day, 11 * 60, 12 * 60 + 30, "ゼミ資料", "学校", actual: done(index % 4 == 1 ? 45 : 88))
            _ = add(day, 14 * 60, 15 * 60, "ジム", "生活", actual: done(60))
            _ = add(day, 20 * 60, 22 * 60, "アプリ開発", "その他", actual: done(120), late: late)
        }

        #if DEBUG
        // 開発用: 予定が多い日の見え方を確かめる(起動の引数 -guest.dense YES)
        let isDense = UserDefaults.standard.bool(forKey: "guest.dense")
        if isDense { addDenseDay() }
        #else
        let isDense = false
        #endif

        let started = now.addingTimeInterval(TimeInterval(-elapsed * 60 - 18))
        let running = RunningTimer(itemId: english.id, title: english.title, subject: english.subject, startedAt: started,
                                   plannedEnd: nil, isAuto: false, itemDate: today)

        func goal(_ group: String, _ title: String, _ detail: String, _ count: Int, _ done: [Int], _ order: Int, _ labels: [String] = []) -> WeekGoal {
            WeekGoal(id: UUID(), weekStart: monday, groupName: group, title: title, detail: detail, targetCount: count,
                     doneBoxes: done, sortOrder: order, boxLabels: labels)
        }
        let goals = [
            goal("英語", "英単語", "1日50個", 7, [1, 2, 3, 4], 0),
            goal("英語", "英語の長文", "1週間で5本", 5, [1, 2], 1),
            goal("学校", "ゼミ資料", "", 4, [1], 2),
            goal("自分", "アプリ開発", "", 6, [1, 2, 3], 3),
            goal("自分", "ジム", "", 4, [1, 2], 4),
        ].map { goal in
            var goal = goal
            if goal.detail == "" { goal.detail = nil }
            return goal
        }
        let term = TermPlan(id: UUID(), title: "アプリを公開する", startDate: first, endDate: CalendarMath.monthEnd(first),
                            overviewTitle: nil, stats: [], overviewNote: nil, phases: [])
        let week = WeekPlan(weekStart: monday, label: nil, color: "blue", subtitle: nil, events: [], buffer: nil)
        return SampleData(box: SampleBox(items: items, goals: goals, target: 360), sessions: sessions, running: isDense ? [] : [running],
                          terms: [term], weeks: [week], dayEnd: lastEnd)
    }
}
