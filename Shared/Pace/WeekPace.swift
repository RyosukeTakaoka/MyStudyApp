import Foundation

/// 週の「予定と実際」。ウィジェットにもこの形で渡す
struct WeekPace: Codable, Equatable, Sendable {
    struct Day: Codable, Equatable, Sendable, Identifiable {
        var dayKey: String
        var planned: Int
        var actual: Int
        /// 実際のうち、予定の長さをこえた分(前の版で保存したデータには無い)
        var over: Int? = nil
        var id: String { dayKey }
    }

    var weekStart: String
    var days: [Day]
    /// 今までに終わっているはずの予定(分)。今日の分は、今の時刻までに終わる予定だけ
    var plannedSoFar: Int

    var planned: Int { days.reduce(0) { $0 + $1.planned } }
    var actual: Int { days.reduce(0) { $0 + $1.actual } }

    /// 今までの予定のうち、実際にできた割合(%)。まだ予定が始まっていなければ nil
    var percent: Int? {
        plannedSoFar > 0 ? Int((Double(actual) / Double(plannedSoFar) * 100).rounded()) : nil
    }

    /// このペースなら、週の終わりに何分になるか(のこりの予定も、同じ割合でできるとして)
    var projected: Int {
        let rest = max(0, planned - plannedSoFar)
        let rate = plannedSoFar > 0 ? min(1.5, Double(actual) / Double(plannedSoFar)) : 1
        return actual + Int((Double(rest) * rate).rounded())
    }

    /// のびた時間の、ひとこと。「金曜だけ +25分のびた」「いちばんのびたのは水曜 +40分」。15分より短ければ出さない
    var overText: String? {
        let names = ["月", "火", "水", "木", "金", "土", "日"]
        let long = days.enumerated().compactMap { index, day in (day.over ?? 0) >= 15 ? (names[index % 7], day.over!) : nil }
        guard let top = long.max(by: { $0.1 < $1.1 }) else { return nil }
        return long.count == 1 ? "\(top.0)曜だけ +\(NowNext.durationText(top.1))のびた" : "いちばんのびたのは\(top.0)曜 +\(NowNext.durationText(top.1))"
    }

    /// 勉強の予定だけを数える(食事・移動などの生活の予定は入れない)
    static func build(items: [PlanItem], weekStart: String, now: Date) -> WeekPace {
        let keys = (0..<7).map { DayKey.adding($0, to: weekStart) }
        let study = items.filter { $0.isStudy && keys.contains($0.date) }
        let days = keys.map { key in
            let own = study.filter { $0.date == key }
            return Day(dayKey: key, planned: own.reduce(0) { $0 + PaceMath.planned($1) },
                       actual: own.reduce(0) { $0 + max(0, $1.actualMinutes ?? 0) },
                       over: own.reduce(0) { $0 + PaceMath.over($1) })
        }
        return WeekPace(weekStart: weekStart, days: days, plannedSoFar: PaceMath.plannedSoFar(study, now: now))
    }

    /// 棒の中身の1行(その日の勉強の予定1つ)
    struct Line: Identifiable, Equatable, Sendable {
        let item: PlanItem
        let planned: Int
        let actual: Int
        let over: Int
        var id: UUID { item.id }
    }

    /// その日の棒の中身。全部足すと、棒の「予定・実際・のびた分」と同じになる(時刻の順。時刻の無いものは最後)
    static func lines(items: [PlanItem], on dayKey: String) -> [Line] {
        items.filter { $0.isStudy && $0.date == dayKey }
            .map { Line(item: $0, planned: PaceMath.planned($0), actual: max(0, $0.actualMinutes ?? 0), over: PaceMath.over($0)) }
            .filter { $0.planned > 0 || $0.actual > 0 }
            .sorted { ($0.item.startMinutes ?? .max, $0.item.sortOrder) < ($1.item.startMinutes ?? .max, $1.item.sortOrder) }
    }
}

enum PaceMath {
    static func planned(_ item: PlanItem) -> Int {
        guard item.isBlock, let start = item.startMinutes, let end = item.endMinutes, end > start else { return 0 }
        return end - start
    }

    /// 予定の長さをこえて勉強した分(長さの無い予定は 0)
    static func over(_ item: PlanItem) -> Int {
        let length = planned(item)
        return length > 0 ? max(0, (item.actualMinutes ?? 0) - length) : 0
    }

    /// 予定のうち、できた分。のびた分は入れない。記録の無い「できた」は、予定どおりとみなす
    static func achieved(_ item: PlanItem) -> Int {
        let length = planned(item)
        return min(length, item.actualMinutes.flatMap { $0 > 0 ? $0 : nil } ?? (item.done ? length : 0))
    }

    /// 今までに終わっているはずの予定の合計(途中の予定は、今の時刻までの分)
    static func plannedSoFar(_ study: [PlanItem], now: Date) -> Int {
        let today = DayKey.today(now: now), minute = DayKey.minutesOfDay(now)
        return study.reduce(0) { sum, item in
            let length = planned(item)
            if item.date < today { return sum + length }
            guard item.date == today, let start = item.startMinutes else { return sum }
            return sum + min(length, max(0, minute - start))
        }
    }
}

/// 月の「このペースなら、いつ終わるか」
struct MonthPace: Equatable, Sendable {
    struct Week: Identifiable, Equatable, Sendable {
        var number: Int
        var from: String
        var to: String
        var planned: Int
        var actual: Int
        var id: Int { number }
    }
    /// 間に合わせるための、もう1つの方法(「経済の予定を3つ減らす」)
    struct Cut: Equatable, Sendable {
        var subject: String
        var count: Int
    }

    var first: String
    var last: String
    var weeks: [Week]
    var plannedSoFar: Int
    var actual: Int
    /// このペースなら、今月の予定が終わる日(まだ計算できなければ nil)
    var finish: String?
    /// 予定より何日おそいか(0以下なら間に合う)
    var lateDays: Int
    /// 間に合わせるには、のこりの日に1日あたり何分ふやせばよいか
    var extraPerDay: Int
    var cut: Cut?

    static func build(items: [PlanItem], monthOf dayKey: String, now: Date) -> MonthPace {
        let first = String(dayKey.prefix(7)) + "-01"
        var last = first
        for key in DayKey.keys(from: first, to: DayKey.adding(31, to: first)) where key.hasPrefix(dayKey.prefix(7)) { last = key }
        let study = items.filter { $0.isStudy && $0.date >= first && $0.date <= last }
        let today = DayKey.today(now: now)

        // 月曜はじまりの週ごとに分ける(月の途中で切れる週は、月の中の日だけ)
        var weeks: [Week] = []
        var from = first
        while from <= last {
            let to = min(DayKey.adding(6, to: DayKey.mondayOfWeek(from)), last)
            let own = study.filter { $0.date >= from && $0.date <= to }
            weeks.append(Week(number: weeks.count + 1, from: from, to: to,
                              planned: own.reduce(0) { $0 + PaceMath.planned($1) },
                              actual: own.reduce(0) { $0 + max(0, $1.actualMinutes ?? 0) }))
            from = DayKey.adding(1, to: to)
        }

        let soFar = PaceMath.plannedSoFar(study, now: now)
        let actual = weeks.reduce(0) { $0 + $1.actual }
        var pace = MonthPace(first: first, last: last, weeks: weeks, plannedSoFar: soFar, actual: actual,
                             finish: nil, lateDays: 0, extraPerDay: 0, cut: nil)
        guard soFar > 0, actual > 0 else { return pace }

        let days = DayKey.keys(from: first, to: last).count
        let rate = Double(actual) / Double(soFar)
        // 割合 r で進むと、days 日ぶんの予定には days ÷ r 日かかる(2年より先は切る)
        let needed = min(730, Int((Double(days) / rate).rounded(.up)))
        pace.lateDays = max(0, needed - days)
        pace.finish = DayKey.adding(pace.lateDays, to: last)

        let deficit = soFar - actual
        if today >= first, today <= last, deficit > 0 {
            let rest = DayKey.keys(from: today, to: last).count
            pace.extraPerDay = Int((Double(deficit) / Double(rest) / 5).rounded(.up)) * 5
            pace.cut = Self.cut(deficit: deficit, items: study.filter { $0.date > today && !$0.done })
        }
        return pace
    }

    /// のこりの予定から、いちばん時間の多い科目をいくつ減らせば足りるか(足りなければ nil)
    private static func cut(deficit: Int, items: [PlanItem]) -> Cut? {
        let bySubject = Dictionary(grouping: items.filter { PaceMath.planned($0) > 0 }, by: \.subject)
        let total: ([PlanItem]) -> Int = { $0.reduce(0) { $0 + PaceMath.planned($1) } }
        guard let top = bySubject.max(by: { (total($0.value), $1.key) < (total($1.value), $0.key) }) else { return nil }
        var sum = 0
        for (index, item) in top.value.sorted(by: { PaceMath.planned($0) > PaceMath.planned($1) }).enumerated() {
            sum += PaceMath.planned(item)
            if sum >= deficit { return Cut(subject: top.key, count: index + 1) }
        }
        return nil
    }
}
