import Foundation

// 「このままなら、今日は何時に終わるか」の計算。画面・ウィジェット・ライブアクティビティで同じものを使う。
//
// 考え方:
//   1. いま動いているタイマーの予定は「今 + のこりの時間」に終わる(のこり = 予定の長さ − もう勉強した時間)
//   2. それが予定の終わりよりおそければ、その分だけ、あとの予定も全部うしろにずらす(休けいの長さは予定どおり取る)
//   3. 「予備」「バッファ」の予定は、おくれを吸収する(その長さの分だけ、ずれがへる)
//   4. 時間がすぎたのにやっていない予定は、数えない(夜中まで延びてしまうため)。件数だけ別に出す
//   5. 今の予定よりあとにある「すぎた予定」「もう終わった予定」の時間は、あいた時間としておくれから引く
struct DayPace: Equatable, Sendable {
    enum State: Equatable, Sendable { case done, running, paused, waiting, missed }

    struct Entry: Identifiable, Equatable, Sendable {
        let item: PlanItem
        let plannedStart: Int
        let plannedEnd: Int
        /// このままなら始まる・終わる時刻(終わった予定・すぎた予定は、予定の時刻のまま)
        var start: Int
        var end: Int
        var state: State
        /// もう勉強した時間(分)
        var workedMinutes: Int

        var id: UUID { item.id }
        var plannedMinutes: Int { plannedEnd - plannedStart }
        /// 予定より何分うしろか
        var shift: Int { start - plannedStart }
        /// 指でずらせるのは、まだ始めていない予定だけ
        var canMove: Bool { state == .waiting && workedMinutes == 0 }
        var isBuffer: Bool { DayPace.isBuffer(item.title) }
    }

    var entries: [Entry]
    /// 予定の終わり(いちばんおそく終わる予定)
    var plannedEnd: Int?
    /// このままなら終わる時刻(のこりの予定が無ければ nil)
    var projectedEnd: Int?
    /// 目標(自分で決めた時刻。無ければ予定の終わり)
    var targetEnd: Int?

    static let empty = DayPace(entries: [], plannedEnd: nil, projectedEnd: nil, targetEnd: nil)

    /// 目標より何分おそいか(マイナスは早い)
    var lateMinutes: Int? {
        guard let projectedEnd, let targetEnd else { return nil }
        return projectedEnd - targetEnd
    }

    /// のこりの予定が無いか(予定が1つも無い日はふくまない)
    var isFinished: Bool { !entries.isEmpty && projectedEnd == nil }
    /// 時間がすぎて、やっていない勉強の予定の数
    var missedCount: Int { entries.filter { $0.state == .missed && $0.item.isStudy }.count }

    static func isBuffer(_ title: String) -> Bool { title.hasPrefix("予備") || title.contains("バッファ") }

    /// 1日の終わりの計算に入れる予定(時間つきで、終わりの時刻があるもの。睡眠は入れない)
    static func timed(_ items: [PlanItem]) -> [(item: PlanItem, start: Int, end: Int)] {
        items.compactMap { item in
            guard item.isBlock, !item.isSleep, !isNightSleep(item),
                  let start = item.startMinutes, let end = item.endMinutes, end > start else { return nil }
            return (item, start, end)
        }
        .sorted { ($0.start, $0.end, $0.item.sortOrder) < ($1.start, $1.end, $1.item.sortOrder) }
    }

    /// 夜の睡眠(仮眠は、1日の途中の予定として数える)
    private static func isNightSleep(_ item: PlanItem) -> Bool {
        StudyKind.isSleep(subject: item.subject, title: item.title) && (item.startMinutes ?? 0) >= 20 * 60
    }

    /// - Parameters:
    ///   - now: 今の時刻。その日が今日でなければ nil(予定どおりに並べるだけ)
    ///   - timers: 動いているタイマー(一時停止中もふくむ)
    ///   - target: 自分で決めた終わりの時刻
    static func compute(items: [PlanItem], dayKey: String, now: Date?, timers: [RunningTimer] = [], target: Int?) -> DayPace {
        let blocks = timed(items)
        let plannedEnd = blocks.map(\.end).max()
        var entries = blocks.map { block in
            Entry(item: block.item, plannedStart: block.start, plannedEnd: block.end, start: block.start, end: block.end,
                  state: block.item.done ? .done : .waiting, workedMinutes: max(0, block.item.actualMinutes ?? 0))
        }
        guard let now else {
            return DayPace(entries: entries, plannedEnd: plannedEnd, projectedEnd: plannedEnd, targetEnd: target ?? plannedEnd)
        }
        let today = DayKey.today(now: now)
        if dayKey > today {
            return DayPace(entries: entries, plannedEnd: plannedEnd, projectedEnd: plannedEnd, targetEnd: target ?? plannedEnd)
        }
        let dayStart = DayKey.date(dayKey: dayKey, minutes: 0) ?? now
        let nowMinute = Int(now.timeIntervalSince(dayStart) / 60)

        // 動いているタイマーの予定。いちばんおそく終わるものを、ずれの基準にする
        var reference: Int?
        for index in entries.indices where !entries[index].item.done {
            guard let running = timers.first(where: { $0.itemId == entries[index].id }) else { continue }
            let worked = running.displaySeconds(now: now) / 60
            let rest = max(0, Double(entries[index].plannedMinutes) - worked)
            entries[index].state = running.isPaused ? .paused : .running
            entries[index].workedMinutes = Int(worked)
            entries[index].start = min(entries[index].plannedStart, nowMinute)
            // タイマーのカードの「このままなら」と同じ分になるように、秒までふくめて足してから切り捨てる
            entries[index].end = Int(now.timeIntervalSince(dayStart) / 60 + rest)
            if reference == nil || entries[index].end > entries[reference!].end { reference = index }
        }
        // すぎてしまった予定
        for index in entries.indices where entries[index].state == .waiting && entries[index].plannedEnd <= nowMinute {
            entries[index].state = .missed
        }
        // タイマーが無いとき: いまの時間の、まだ始めていない(途中の)勉強の予定を基準にする
        if reference == nil, let index = entries.firstIndex(where: {
            $0.state == .waiting && $0.plannedStart <= nowMinute && $0.item.isStudy
        }) {
            let rest = max(0, entries[index].plannedMinutes - entries[index].workedMinutes)
            if entries[index].workedMinutes == 0 { entries[index].start = nowMinute }
            entries[index].end = nowMinute + rest
            reference = index
        }

        if let reference {
            var shift = max(0, entries[reference].end - entries[reference].plannedEnd)
            /// ここまでの予定の時間は、もう数えた(重なっている予定の時間を、2回引かないため)
            var counted = entries[reference].plannedEnd
            for index in entries.indices where index != reference {
                guard entries[index].state == .waiting else {
                    // もうやらない予定(すぎた・終わった)の時間は、あいているので、おくれがへる
                    if index > reference, entries[index].state == .missed || entries[index].state == .done {
                        let nextStart = entries[index...].first { $0.state == .waiting }?.plannedStart ?? .max
                        let freeEnd = min(entries[index].plannedEnd, nextStart)
                        shift -= min(shift, max(0, freeEnd - max(entries[index].plannedStart, counted)))
                        counted = max(counted, freeEnd)
                    }
                    continue
                }
                let length = entries[index].plannedMinutes
                if index < reference {
                    // 基準より前の予定で、まだやっていないもの: 今の予定が終わってから
                    entries[index].start = max(entries[index].plannedStart, entries[reference].end)
                    entries[index].end = entries[index].start + length
                    continue
                }
                counted = max(counted, entries[index].plannedEnd)
                entries[index].start = entries[index].plannedStart + shift
                if entries[index].isBuffer {
                    let absorbed = min(shift, length)
                    entries[index].end = entries[index].start + length - absorbed
                    shift -= absorbed
                } else {
                    entries[index].end = entries[index].start + length
                }
            }
        }
        let projected = entries.filter { $0.state != .done && $0.state != .missed }.map(\.end).max()
        return DayPace(entries: entries, plannedEnd: plannedEnd, projectedEnd: projected, targetEnd: target ?? plannedEnd)
    }

    /// 指でずらしたあとの形。moves = 予定の id → 新しい始まり。
    /// ずらした予定と重なる、あとの予定は、重ならないところまで押し出す
    func applying(moves: [UUID: Int]) -> DayPace {
        guard !moves.isEmpty else { return self }
        var result = self
        for index in result.entries.indices {
            guard result.entries[index].canMove, let start = moves[result.entries[index].id] else { continue }
            let length = result.entries[index].end - result.entries[index].start
            result.entries[index].start = start
            result.entries[index].end = start + length
        }
        let waiting = result.entries.indices
            .filter { result.entries[$0].canMove }
            .sorted { (result.entries[$0].start, result.entries[$0].plannedStart) < (result.entries[$1].start, result.entries[$1].plannedStart) }
        var pushed = false
        var lastEnd: Int?
        for index in waiting {
            let entry = result.entries[index]
            // もともと重ねてある予定(ながら勉強など)は、そのまま重ねておく
            if let lastEnd, entry.start < lastEnd, pushed || moves[entry.id] != nil {
                let length = entry.end - entry.start
                result.entries[index].start = lastEnd
                result.entries[index].end = lastEnd + length
            }
            if moves[entry.id] != nil { pushed = true }
            lastEnd = max(lastEnd ?? 0, result.entries[index].end)
        }
        result.projectedEnd = result.entries.filter { $0.state != .done && $0.state != .missed }.map(\.end).max()
        return result
    }

    /// 「このずれでOK」で予定に書きこむもの(まだ始めていなくて、時刻が変わった予定だけ)
    var rescheduled: [PlanItem] {
        entries.compactMap { entry in
            guard entry.canMove, entry.start != entry.plannedStart || entry.end != entry.plannedEnd,
                  entry.end > entry.start, entry.end < 24 * 60 else { return nil }
            var item = entry.item
            item.startTime = String(format: "%02d:%02d:00", entry.start / 60, entry.start % 60)
            item.endTime = String(format: "%02d:%02d:00", entry.end / 60, entry.end % 60)
            return item
        }
    }
}

extension RunningTimer {
    /// 予定の長さ(分)まで勉強すると終わる時刻。もう過ぎていたら今
    func finishDate(plannedMinutes: Int, now: Date) -> Date {
        now.addingTimeInterval(max(0, TimeInterval(plannedMinutes * 60) - displaySeconds(now: now)))
    }
}
