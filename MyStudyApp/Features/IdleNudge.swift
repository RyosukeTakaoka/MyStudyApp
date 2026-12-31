import Foundation

// 「やっていない時間」を減らすための計算だけのファイル(画面・通知の仕組みには触らない)。
// Linux でもテストできるように、Foundation だけを使います。
//
// ・IdleRules … 「勉強の予定」(知らせる・数える対象)の見分け方
// ・IdleNudge … 離れたら知らせる通知を、いつ・何と出すか
// ・IdleStats … その日の「勉強の予定の中で、タイマーが動いていた分 / 予定の分」と「離れていた分」

enum IdleRules {
    /// この言葉が題名にある予定の時間は、知らせない・数えない(ごはん・休憩)
    static let restWords = ["昼ごはん", "晩ごはん", "朝ごはん", "夕ごはん", "夜ごはん", "ごはん", "昼食", "夕食", "朝食", "食事", "休憩"]
    /// 「空白」とみなす長さ(分)。これより短いすきま(カードの切りかえなど)は数えない
    static let gapMinutes: Double = 3

    /// 勉強の予定か: 時間つき・終わりの時刻あり・科目が「生活」でない・勉強の予定(学校の授業などは除く)・
    /// ごはん・休憩の予定でない・睡眠の行でない
    static func isFocusBlock(_ item: PlanItem) -> Bool {
        guard item.isBlock, !item.isSleep, item.startMinutes != nil, item.endMinutes != nil else { return false }
        guard item.subject != "生活", item.isStudy else { return false }
        return !restWords.contains(where: { item.title.contains($0) })
    }

    /// 知らせてはいけない予定か(ごはん・休憩・科目「生活」「睡眠」)
    static func isRestBlock(_ item: PlanItem) -> Bool {
        guard item.isBlock, !item.isSleep, item.startMinutes != nil else { return false }
        return ["生活", StudyKind.sleepSubject].contains(item.displaySubject) || restWords.contains(where: { item.title.contains($0) })
    }
}

// MARK: - 離れたら知らせる通知

enum IdleNudge {
    /// 通知の id の頭(ほかの通知と分けて消せるように)
    static let idPrefix = "idle-nudge-"
    /// 1回目のあと、もう1回だけ知らせるまでの分
    static let secondAfterMinutes = 5
    /// 何分で知らせるかの選択肢(0 = 知らせない)
    static let minuteChoices = [3, 5, 10]
    static let defaultMinutes = 3

    struct Nudge: Equatable {
        var id: String
        var fire: Date
        var title: String
        var body: String
    }

    /// その時刻にやっているはずの勉強の予定(まだチェックしていないもの)。
    /// ごはん・休憩・生活の予定と重なっている・寝ている時間なら nil(知らせない)
    static func focusBlock(at date: Date, items: [PlanItem], sleeps: [SleepPlan],
                           calendar: Calendar = DayKey.gregorian()) -> PlanItem? {
        if sleeps.contains(where: { $0.startAt <= date && date < $0.endAt }) { return nil }
        let day = DayKey.today(now: date, calendar: calendar)
        let minute = DayKey.minutesOfDay(date, calendar: calendar)
        let current = items.filter { item in
            guard item.date == day, let start = item.startMinutes else { return false }
            let end = item.endMinutes ?? start
            return start <= minute && minute < end
        }
        if current.contains(where: IdleRules.isRestBlock) { return nil }
        return current
            .filter { IdleRules.isFocusBlock($0) && !$0.done }
            .min { ($0.startMinutes ?? 0) < ($1.startMinutes ?? 0) }
    }

    /// アプリが裏に回ったときに予約する通知(多くて2つ)。
    /// 知らせるのは、(a) Anki の勉強の画面を開いたまま裏に回った、または (b) 勉強のタイマーが1つも動いていない とき。
    /// - 勉強の予定の途中で離れた: 離れてから minutes 分後と、その5分後
    /// - ごはん・休憩などのあいだに離れた: 次の勉強の予定が始まってから minutes 分後と、その5分後
    ///   (ごはんが40分あると「離れて3分・8分」はどちらもごはんの中で、そのあと一度も知らせがなかったため)
    /// それぞれの時刻に勉強の予定の中にいなければ、その分は出さない
    /// - minutes: 何分で知らせるか(nil・0 = 知らせない)
    static func plan(now: Date, items: [PlanItem], sleeps: [SleepPlan], timers: [RunningTimer],
                     ankiStudyOpen: Bool, minutes: Int?, calendar: Calendar = DayKey.gregorian()) -> [Nudge] {
        guard let minutes, minutes > 0 else { return [] }
        let studyTimerRunning = timers.contains { !$0.isPaused && StudyKind.isStudy(subject: $0.subject, title: $0.title) }
        guard ankiStudyOpen || !studyTimerRunning else { return [] }
        let steps = [minutes, minutes + secondAfterMinutes]

        /// base から数えて知らせる。title は「何分」を受け取って見出しを作る
        func nudges(from base: Date, title: (Int) -> String) -> [Nudge] {
            steps.enumerated().compactMap { index, after in
                let fire = base.addingTimeInterval(Double(after) * 60)
                guard let block = focusBlock(at: fire, items: items, sleeps: sleeps, calendar: calendar) else { return nil }
                return Nudge(id: "\(idPrefix)\(index)", fire: fire, title: title(after),
                             body: "戻りますか?(いまの予定:\(block.title))")
            }
        }

        let fromNow = nudges(from: now) { "\($0)分止まっています" }
        // 2つとも出せる(「休憩 2分」など)か、勉強の途中で離れて1つは出せるなら、離れてからの時間で知らせる
        let isStudying = focusBlock(at: now, items: items, sleeps: sleeps, calendar: calendar) != nil
        if fromNow.count == steps.count || (isStudying && !fromNow.isEmpty) { return fromNow }
        guard let start = nextFocusStart(after: now, items: items, sleeps: sleeps, calendar: calendar) else { return fromNow }
        let fromStart = nudges(from: start) { "予定が始まって\($0)分たちました" }
        return fromStart.isEmpty ? fromNow : fromStart
    }

    /// ごはん・休憩・睡眠が終わって、次に勉強の予定に入る時刻(その日のうちだけ)。
    /// 勉強の予定の始まり、または生活の予定の終わりが、その時刻になる
    static func nextFocusStart(after now: Date, items: [PlanItem], sleeps: [SleepPlan],
                               calendar: Calendar = DayKey.gregorian()) -> Date? {
        let day = DayKey.today(now: now, calendar: calendar)
        let edges = items.filter { $0.date == day }.flatMap { item -> [Int] in
            if IdleRules.isFocusBlock(item) { return [item.startMinutes].compactMap { $0 } }
            if IdleRules.isRestBlock(item) { return [item.endMinutes].compactMap { $0 } }
            return []
        }
        return Set(edges).sorted()
            .compactMap { DayKey.date(dayKey: day, minutes: $0, calendar: calendar) }
            .first { $0 > now && focusBlock(at: $0, items: items, sleeps: sleeps, calendar: calendar) != nil }
    }
}

// MARK: - その日の「離れていた時間」

struct IdleStats: Equatable {
    /// 勉強の予定の分(今日は今の時刻まで)
    var plannedMinutes: Int
    /// そのうち、勉強のタイマー(Anki タブの記録もふくむ)が動いていた分
    var activeMinutes: Int
    /// そのうち、3分以上の空白の合計
    var idleMinutes: Int
    /// 3分以上の空白の回数
    var idleCount: Int

    static let empty = IdleStats(plannedMinutes: 0, activeMinutes: 0, idleMinutes: 0, idleCount: 0)

    /// 計算する。
    /// - plans: その日の予定(勉強の予定だけを使う)
    /// - studyIntervals: 勉強の記録の区間(0時からの分。生活の記録は入れないで渡す)
    /// - upTo: ここ(0時からの分)より後ろは数えない(今日なら今の時刻。終わった日は nil)
    static func compute(plans: [PlanItem], studyIntervals: [(start: Double, end: Double)], upTo: Double? = nil) -> IdleStats {
        let limit = upTo ?? 1440
        let windows = merge(plans.filter(IdleRules.isFocusBlock).compactMap { item -> (start: Double, end: Double)? in
            guard let s = item.startMinutes, let e = item.endMinutes else { return nil }
            let end = min(Double(e), limit)
            return end > Double(s) ? (Double(s), end) : nil
        })
        let busy = merge(studyIntervals.filter { $0.end > $0.start })

        var planned = 0.0, active = 0.0, idle = 0.0, count = 0
        for window in windows {
            planned += window.end - window.start
            var cursor = window.start
            for interval in busy where interval.end > window.start && interval.start < window.end {
                let s = max(interval.start, window.start), e = min(interval.end, window.end)
                if s - cursor >= IdleRules.gapMinutes {
                    idle += s - cursor
                    count += 1
                }
                active += e - s
                cursor = max(cursor, e)
            }
            if window.end - cursor >= IdleRules.gapMinutes {
                idle += window.end - cursor
                count += 1
            }
        }
        return IdleStats(plannedMinutes: Int(planned.rounded()), activeMinutes: Int(active.rounded()),
                         idleMinutes: Int(idle.rounded()), idleCount: count)
    }

    /// 重なっている・くっついている区間を1つにまとめる
    static func merge(_ intervals: [(start: Double, end: Double)]) -> [(start: Double, end: Double)] {
        var result: [(start: Double, end: Double)] = []
        for interval in intervals.sorted(by: { $0.start < $1.start }) {
            if let last = result.last, interval.start <= last.end {
                result[result.count - 1].end = max(last.end, interval.end)
            } else {
                result.append(interval)
            }
        }
        return result
    }
}
