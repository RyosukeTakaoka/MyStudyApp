import Foundation

// 離脱(タイマーなしでアプリを閉じていた時間)を、予定に合わせて分ける決まり(12/31 本人の希望)。
//   睡眠の予定と重なる時間 → 科目「睡眠」 / 生活の予定(食事・休憩など)と重なる時間 → 科目「生活」 / 残り → 科目「離脱」
// 離脱の合計(ダイナミックアイランド・「時間の使い方」)には、残りの「離脱」だけを数える。
// 画面にもサーバーにも関係しない計算だけを、ここに置く。

/// 離脱に数えない予定(睡眠・生活)1つ
struct AwayPlan: Equatable {
    var start: Date
    var end: Date
    /// 「睡眠」か「生活」
    var subject: String
    var title: String
}

enum AnkiAwayPlan {
    /// ダイナミックアイランドの数字を止める予定の、いちばん短い長さ。
    /// (止められるのは1回だけなので、「休憩 2分」のために使わない。短い分は、アプリに戻ったときに正しく引く)
    static let minHold: TimeInterval = 15 * 60
    /// 一度止めて動き出したあと、もう一度止める予定の長さ(夜の睡眠など)
    static let minSecondHold: TimeInterval = 60 * 60

    /// 睡眠の予定と、終わりの時刻がある睡眠・生活の予定を集める
    static func plans(items: [PlanItem], sleeps: [SleepPlan], calendar: Calendar = DayKey.gregorian()) -> [AwayPlan] {
        let nights = sleeps.map {
            AwayPlan(start: $0.startAt, end: $0.endAt, subject: StudyKind.sleepSubject, title: StudyKind.sleepSubject)
        }
        let blocks = items.compactMap { item -> AwayPlan? in
            let subject = item.displaySubject
            guard item.isBlock, !item.isSleep, subject == StudyKind.sleepSubject || subject == "生活",
                  let from = item.startMinutes, let to = item.endMinutes,
                  let start = DayKey.date(dayKey: item.date, minutes: from, calendar: calendar),
                  let end = DayKey.date(dayKey: item.date, minutes: to, calendar: calendar)
            else { return nil }
            return AwayPlan(start: start, end: end, subject: subject, title: item.title)
        }
        return (nights + blocks).filter { $0.end > $0.start }
    }

    /// start〜end の離脱を、予定に合わせて分ける(時刻の順)。睡眠と生活が重なっていれば、睡眠にする。
    /// 1つ目の id は離脱の id のまま(どの端末で分けても同じ id になり、サーバーで二重にならない)
    static func split(start: Date, end: Date, plans: [AwayPlan]) -> [StudySession] {
        guard end > start else { return [] }
        let near = plans.filter { $0.end > start && $0.start < end }
        let cuts = Set(near.flatMap { [$0.start, $0.end] }.filter { $0 > start && $0 < end } + [start, end]).sorted()
        var pieces: [AwayPlan] = []
        for (from, to) in zip(cuts, cuts.dropFirst()) {
            let covering = near.filter { $0.start <= from && $0.end >= to }
            // 睡眠が先。同じ科目なら、あとから始まる予定・題名の順(いつ分けても同じ結果になるように)
            let plan = covering.min {
                let a = $0.subject == StudyKind.sleepSubject ? 0 : 1, b = $1.subject == StudyKind.sleepSubject ? 0 : 1
                if a != b { return a < b }
                if $0.start != $1.start { return $0.start > $1.start }
                return $0.title < $1.title
            }
            let subject = plan?.subject ?? DayTimeline.awaySubject, title = plan?.title ?? DayTimeline.awaySubject
            if let last = pieces.last, last.subject == subject, last.title == title {
                pieces[pieces.count - 1].end = to
            } else {
                pieces.append(AwayPlan(start: from, end: to, subject: subject, title: title))
            }
        }
        return pieces.enumerated().map { index, piece in
            StudySession(id: AnkiAwayLog.sessionId(start: start, part: index), itemId: AnkiAwayLog.awayItemId,
                         itemDate: DayKey.string(from: piece.start), title: piece.title, subject: piece.subject,
                         startedAt: piece.start, endedAt: piece.end, endReason: "stop")
        }
    }

    /// 分けたうちの、離脱として数える秒数
    static func awaySeconds(_ sessions: [StudySession]) -> TimeInterval {
        sessions.filter { $0.subject == DayTimeline.awaySubject }
            .reduce(0) { $0 + $1.endedAt.timeIntervalSince($1.startedAt) }
    }

    /// 重なっている・続いている予定を、1つの時間にまとめる(晩ごはん→シャワー→睡眠 など)
    static func merged(_ plans: [AwayPlan]) -> [AwayPlan] {
        var result: [AwayPlan] = []
        for plan in plans.sorted(by: { ($0.start, $0.end) < ($1.start, $1.end) }) {
            if let last = result.last, plan.start <= last.end {
                result[result.count - 1].end = max(last.end, plan.end)
            } else {
                result.append(plan)
            }
        }
        return result
    }

    #if canImport(ActivityKit)
    typealias Count = AnkiAwayActivityAttributes.Count

    /// ダイナミックアイランドの数え方を決める。
    /// アプリが閉じているあいだは表示を直せないので、「今の数え方」と「1回だけ切りかえたあとの数え方」を先に決めておく。
    /// - now: 今 / seconds: 今までの今日の離脱の合計(今回の分もふくむ) / carried: そのうち、今回より前の分
    /// - resetAt: 合計を 0 に戻す時刻(次の起きる時刻)
    static func counts(now: Date, seconds: Double, carried: Double, resetAt: Date, plans: [AwayPlan])
        -> (first: Count, second: Count, switchAt: Date) {
        let pauses = merged(plans.filter { $0.end > now })
        let hold = pauses.first { $0.start < resetAt && ($0.start <= now || $0.end.timeIntervalSince($0.start) >= minHold) }
        func nextLong(after time: Date) -> Date? {
            pauses.first { $0.start > time && $0.end.timeIntervalSince($0.start) >= minSecondHold }?.start
        }
        guard let hold else {
            // 止める予定がない: 起きる時刻まで数えて、0 に戻す
            return (Count(seconds: seconds, carried: carried, from: now, until: nil, pausedTitle: nil),
                    Count(seconds: 0, carried: 0, from: resetAt, until: nextLong(after: resetAt), pausedTitle: nil),
                    resetAt)
        }
        let paused = hold.start <= now
        // 今かかっている予定の題名(続きの予定をまとめる前のもの)
        let title = plans.filter { $0.start <= now && $0.end > now }.max { $0.start < $1.start }?.title
        let first = Count(seconds: seconds, carried: carried, from: paused ? nil : now,
                          until: paused ? nil : hold.start, pausedTitle: paused ? (title ?? hold.title) : nil)
        let atHold = seconds + (paused ? 0 : hold.start.timeIntervalSince(now))
        let isNextDay = resetAt <= hold.end   // 止まっているあいだに起きる時刻をすぎたら、0 から
        let second = Count(seconds: isNextDay ? 0 : atHold, carried: isNextDay ? 0 : carried,
                           from: hold.end, until: nextLong(after: hold.end), pausedTitle: nil)
        return (first, second, hold.end)
    }
    #endif
}
