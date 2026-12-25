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
        locked { DayKey.keys(from: from, to: to).map { DayInfo(date: $0, goal: nil, reflection: reflections[$0], targetMinutes: target) } }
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
        // 夜中や早朝に開いても見本らしく見えるように、「いま」を 10:00〜20:00 の中に入れる
        let minute = min(max(DayKey.minutesOfDay(now), 10 * 60), 20 * 60)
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
        let base = minute - 47
        _ = add(today, base - 75, base - 45, "単語", "英語", actual: 30, late: 2, goal: "英単語", box: [5])
        let english = add(today, base - 5, base + 85, "英語リーディング", "英語", goal: "英語の長文", box: [3])
        _ = add(today, base + 100, base + 190, "ゼミ資料", "学校", goal: "ゼミ資料", box: [2])
        _ = add(today, base + 200, base + 260, "ジム", "生活")
        let lastEnd = min(base + 390, 23 * 60 + 30)
        _ = add(today, base + 270, lastEnd, "アプリ開発", "その他", goal: "アプリ開発", box: [4])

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

        let started = now.addingTimeInterval(-42 * 60 - 18)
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
        return SampleData(box: SampleBox(items: items, goals: goals, target: 360), sessions: sessions, running: [running],
                          terms: [term], weeks: [week], dayEnd: lastEnd)
    }
}
