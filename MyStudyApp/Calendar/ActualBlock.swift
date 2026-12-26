import Foundation

/// カレンダーの「実際」の列に出す箱1つ
struct ActualBlock: Identifiable, Equatable {
    var id: UUID
    /// つながっている予定(離脱などは nil)
    var itemId: UUID?
    /// 0時からの分
    var start: Int
    var end: Int
    var title: String
    var subject: String
    /// 予定の長さより、のびた分(箱のいちばん下をオレンジにする)
    var overMinutes = 0
    /// いま動いているタイマーの箱か / 一時停止中の予定の、最後の箱か
    var isLive = false
    var isPaused = false

    var isAway: Bool { subject == DayTimeline.awaySubject }

    /// 記録と、いま動いているタイマーから、その日の箱を作る。
    /// ・睡眠は入れない(離脱は、灰色の箱で出す)
    /// ・一時停止してすぐ再開したような、すき間が2分までの同じ予定は、1つの箱につなげる
    /// ・一時停止中のタイマーは、止めたときに記録になっているので、二重に描かない
    static func build(sessions: [StudySession], timers: [RunningTimer], items: [PlanItem], dayKey: String, now: Date) -> [ActualBlock] {
        var pieces = DayTimeline.build(sessions: sessions, dayKey: dayKey).segments
            .filter { $0.subject != StudyKind.sleepSubject }
            .map { segment in
                ActualBlock(id: segment.id, itemId: segment.subject == DayTimeline.awaySubject ? nil : segment.itemId,
                            start: Int(segment.startMinute), end: max(Int(segment.startMinute) + 1, Int(segment.endMinute.rounded(.up))),
                            title: segment.title, subject: segment.subject)
            }
        if dayKey == DayKey.today(now: now) {
            for timer in timers where !timer.isPaused && !StudyKind.isSleep(subject: timer.subject, title: timer.title) {
                let from = DayKey.string(from: timer.startedAt) == dayKey ? DayKey.minutesOfDay(timer.startedAt) : 0
                pieces.append(ActualBlock(id: timer.itemId, itemId: timer.itemId, start: from,
                                          end: max(from + 1, DayKey.minutesOfDay(now)), title: timer.title, subject: timer.subject, isLive: true))
            }
        }
        pieces.sort { ($0.start, $0.end) < ($1.start, $1.end) }

        var blocks: [ActualBlock] = []
        for piece in pieces {
            if let index = blocks.lastIndex(where: { piece.itemId != nil && $0.itemId == piece.itemId && $0.title == piece.title }),
               piece.start - blocks[index].end <= 2 {
                blocks[index].end = max(blocks[index].end, piece.end)
                blocks[index].isLive = blocks[index].isLive || piece.isLive
            } else {
                blocks.append(piece)
            }
        }

        // 予定の長さをこえた分を、うしろの箱につける
        var worked: [UUID: Int] = [:]
        for index in blocks.indices {
            guard let itemId = blocks[index].itemId, let item = items.first(where: { $0.id == itemId }) else { continue }
            let planned = PaceMath.planned(item), length = blocks[index].end - blocks[index].start
            let total = worked[itemId, default: 0] + length
            worked[itemId] = total
            // 1分のちがいは、秒の切り上げで出ることがあるので「のびた」にしない
            if planned > 0, total - planned >= 2 { blocks[index].overMinutes = min(length, total - planned) }
        }
        for timer in timers where timer.isPaused {
            if let index = blocks.lastIndex(where: { $0.itemId == timer.itemId }) { blocks[index].isPaused = true }
        }
        // 終わりは分に切り上げているので、すぐ次を始めると1〜2分だけ重なって見える。横にならべず、縦にぴったりつなげる
        for index in blocks.indices {
            let next = blocks.indices.filter { $0 != index && blocks[$0].start > blocks[index].start && blocks[$0].start < blocks[index].end }
                .map { blocks[$0].start }.min()
            if let next, blocks[index].end - next <= 2 { blocks[index].end = next }
        }
        return blocks
    }

    /// 予定のうち、実際にできた割合(%)。予定の無い時間・のびた分・離脱は数えない
    static func percent(blocks: [ActualBlock], items: [PlanItem], dayKey: String, now: Date) -> Int? {
        let study = items.filter(\.isStudy)
        let planned = PaceMath.plannedSoFar(study, now: now)
        guard planned > 0 else { return nil }
        let ids = Set(study.map(\.id))
        let done = blocks.reduce(0) { sum, block in
            guard let id = block.itemId, ids.contains(id) else { return sum }
            return sum + block.end - block.start - block.overMinutes
        }
        return min(100, Int((Double(done) / Double(planned) * 100).rounded()))
    }
}
