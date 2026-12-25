import Foundation

/// 終わった日の「予定より何分おそく終わったか」(月のカレンダーと、おつかれさまの画面で使う)
struct DayResult: Equatable, Sendable {
    struct Line: Identifiable, Equatable, Sendable {
        let id: UUID
        let title: String
        let plannedMinutes: Int
        /// 実際の時間(記録が無ければ nil)
        let actualMinutes: Int?
        let done: Bool
        var difference: Int? { actualMinutes.map { $0 - plannedMinutes } }
    }

    /// 目標の終わり(自分で決めた時刻。無ければ予定の終わり)
    var targetEnd: Int?
    /// 実際の終わり(その日の最後の記録の終わり)
    var actualEnd: Int?
    /// 勉強の予定ごとの、予定と実際のちがい
    var lines: [Line]
    /// 予定の半分以上ができなかった日で、早く終わっている(=「早い」と言えない日)
    var stoppedEarly: Bool

    var lateMinutes: Int? {
        guard let targetEnd, let actualEnd else { return nil }
        return actualEnd - targetEnd
    }

    static func compute(dayKey: String, items: [PlanItem], sessions: [StudySession], target: Int?) -> DayResult {
        let blocks = DayPace.timed(items)
        let end = target ?? blocks.map(\.end).max()
        let study = blocks.filter { $0.item.isStudy }
        let lines = study.map {
            Line(id: $0.item.id, title: $0.item.title, plannedMinutes: $0.end - $0.start,
                 actualMinutes: $0.item.actualMinutes.flatMap { $0 > 0 ? $0 : nil }, done: $0.item.done)
        }
        let actualEnd = lastActivity(dayKey: dayKey, sessions: sessions)
        let undone = lines.filter { !$0.done && $0.actualMinutes == nil }.count
        let early = (actualEnd ?? 0) < (end ?? 0) && lines.count > 0 && undone * 2 >= lines.count
        return DayResult(targetEnd: end, actualEnd: actualEnd, lines: lines, stoppedEarly: early)
    }

    /// その日の最後の記録の終わり。朝4時までは前の日の続きとみなす。睡眠・離脱は数えない
    static func lastActivity(dayKey: String, sessions: [StudySession]) -> Int? {
        guard let dayStart = DayKey.date(dayKey: dayKey, minutes: 0) else { return nil }
        let from = dayStart.addingTimeInterval(4 * 3600), to = dayStart.addingTimeInterval(28 * 3600)
        return sessions.filter { session in
            session.startedAt >= from && session.startedAt < to
                && session.subject != "離脱" && !StudyKind.isSleep(subject: session.subject, title: session.title)
        }
        .map { Int($0.endedAt.timeIntervalSince(dayStart) / 60) }
        .max()
    }
}
