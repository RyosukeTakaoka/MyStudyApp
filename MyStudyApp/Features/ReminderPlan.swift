import Foundation

/// 予約する通知1件
struct Reminder: Equatable {
    let id: String
    let fireDate: Date
    let title: String
    let body: String
}

// 「予定の開始時刻に通知」の中身を決める計算(実際の予約は NotificationScheduler が行う)
enum ReminderPlan {
    static let idPrefix = "plan-"

    /// 何を知らせるか
    struct Options: Equatable {
        /// 始まりの時刻に
        var atStart = true
        /// 始まる何分前に(nil = 知らせない)
        var beforeMinutes: Int?
        /// 予定から何分ずれたら(nil = 知らせない)
        var lateMinutes: Int?
    }

    /// 未チェックの予定ブロックのうち、これから始まるものの通知を作る。
    /// iPhone は1つのアプリにつき64件までしか通知を予約できないので、早い順に limit 件まで
    static func make(items: [PlanItem], now: Date, options: Options = Options(), timers: [RunningTimer] = [],
                     calendar: Calendar = DayKey.gregorian(), limit: Int = 58) -> [Reminder] {
        var reminders: [Reminder] = []
        for item in items {
            // 学校の授業の予定は、始まりに通知しない(授業の始まりに鳴らないように)
            guard item.isBlock, !item.done, !StudyKind.isClass(subject: item.subject, title: item.title),
                  let start = item.startMinutes,
                  let startDate = DayKey.date(dayKey: item.date, minutes: start, calendar: calendar) else { continue }
            let id = idPrefix + item.id.uuidString
            let body = [item.timeRangeText, item.displaySubject].compactMap { $0 }.joined(separator: " ・ ")
            if options.atStart, startDate > now {
                reminders.append(Reminder(id: id, fireDate: startDate, title: "\(item.title) の時間です", body: body))
            }
            if let before = options.beforeMinutes {
                let date = startDate.addingTimeInterval(TimeInterval(-before * 60))
                if date > now {
                    reminders.append(Reminder(id: id + "-before", fireDate: date, title: "\(before)分後: \(item.title)", body: body))
                }
            }
            if let late = options.lateMinutes, item.isStudy, let reminder = lateReminder(item, start: startDate, late: late, now: now, timers: timers) {
                reminders.append(reminder)
            }
        }
        return Array(reminders.sorted { $0.fireDate < $1.fireDate }.prefix(limit))
    }

    /// 予定から late 分ずれたときの通知。
    ///   ・まだ始めていない: 始まりの時刻 + late 分
    ///   ・一時停止中: このまま止まっていると、終わりが late 分おくれる時刻
    ///   ・動いている: ずれはふえないので、知らせない
    private static func lateReminder(_ item: PlanItem, start: Date, late: Int, now: Date, timers: [RunningTimer]) -> Reminder? {
        guard let end = item.endMinutes, let begin = item.startMinutes, end > begin else { return nil }
        let running = timers.first { $0.itemId == item.id }
        if let running, !running.isPaused { return nil }
        let worked = running.map { $0.displaySeconds(now: now) } ?? TimeInterval((item.actualMinutes ?? 0) * 60)
        // のこりの時間を今から始めて、ちょうど late 分おくれる時刻
        let date = start.addingTimeInterval(worked + TimeInterval(late * 60))
        guard date > now, date < start.addingTimeInterval(TimeInterval((end - begin) * 60) + 1) else { return nil }
        return Reminder(id: idPrefix + item.id.uuidString + "-late", fireDate: date,
                        title: "予定から\(late)分ずれています",
                        body: "\(item.title) ・ いま始めれば、\(late)分うしろで終わります。カレンダーで立て直せます。")
    }
}
