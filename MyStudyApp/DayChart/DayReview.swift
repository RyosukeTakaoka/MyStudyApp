import Foundation

// 大きい円グラフの画面の「ふりかえり」で使う計算(画面は持たない。テストしやすいように、ここだけで完結させる)。
// ・予定とのずれ: 予定ごとに「何分おくれて始めたか」「何分短かった・長かったか」
// ・予定になかった記録: どの予定にも結びつかなかった実測
// ・空白の時間: 予定も記録も無い時間
// 記録や予定を書きかえることはしない(見るだけ)。
enum DayReview {

    // MARK: - 予定とのずれ

    /// 1つの予定と、それに結びついた実測をくらべた結果
    struct Deviation: Identifiable, Equatable {
        enum Status: Equatable {
            /// まだ予定の時刻になっていない
            case upcoming
            /// 予定の時刻になったが、まだ始めていない
            case notStarted
            /// 予定の時刻が終わったのに、記録が1つも無い
            case missed
            /// 予定の時間の途中で、もう始めている(長さはまだ決まらない)
            case inProgress
            /// 予定の時間が終わっていて、記録もある
            case done
        }

        let plan: TimelineSegment
        let status: Status
        /// 結びついた実測の id
        let actualIds: [UUID]
        /// 結びついた実測のいちばん早い開始・いちばん遅い終わり(0時からの分数)
        let actualStart: Double?
        let actualEnd: Double?
        /// 結びついた実測の合計(重なりは1回だけ数える)
        let actualMinutes: Int

        var id: UUID { plan.id }

        /// 開始のずれ(分)。+ はおくれ、- は早め。記録が無ければ nil
        var startDelay: Int? {
            guard let actualStart else { return nil }
            return Int((actualStart - plan.startMinute).rounded())
        }

        /// 長さのずれ(分)。+ は長い、- は短い。終わっていない・記録が無いときは nil
        var lengthDifference: Int? {
            guard status == .done else { return nil }
            return actualMinutes - plan.minutes
        }

        /// 「15分おくれて開始」など(記録が無いときは nil)
        var startText: String? {
            guard let delay = startDelay else { return nil }
            if abs(delay) <= DayReview.onTimeMargin { return "時間どおりに開始" }
            return delay > 0 ? "\(DayReview.span(delay))おくれて開始" : "\(DayReview.span(-delay))早く開始"
        }

        /// 「30分短かった」など
        var lengthText: String? {
            switch status {
            case .inProgress:
                return "ここまで\(DayReview.span(actualMinutes))"
            case .done:
                guard let diff = lengthDifference else { return nil }
                if abs(diff) <= DayReview.onTimeMargin { return "予定どおりの長さ(\(DayReview.span(actualMinutes)))" }
                return diff > 0
                    ? "\(DayReview.span(diff))長かった(\(DayReview.span(actualMinutes)))"
                    : "\(DayReview.span(-diff))短かった(\(DayReview.span(actualMinutes)))"
            default:
                return nil
            }
        }

        /// 記録が無いときのひとこと(責める言い方にはしない)
        var statusText: String? {
            switch status {
            case .upcoming: return "これから"
            case .notStarted: return "まだ始めていません"
            case .missed: return "記録はありません"
            case .inProgress, .done: return nil
            }
        }

        /// 一覧に出す1行ぶんの説明
        var summary: String {
            if let statusText { return statusText }
            return [startText, lengthText].compactMap { $0 }.joined(separator: "・")
        }
    }

    /// このくらいのずれ(分)までは「時間どおり」「予定どおり」とみなす
    static let onTimeMargin = 5
    /// 題名で結びつけるとき、予定の前後どこまでの記録を見るか(分)
    static let titleMatchWindow = 90.0

    /// 予定ごとのずれ。
    /// nowMinute: 今が0時から何分か。過ぎた日は 1440、これからの日は 0 を渡す
    static func deviations(timeline: DayTimeline, nowMinute: Double) -> [Deviation] {
        matches(timeline: timeline).map { plan, actuals in
            let start = actuals.map(\.startMinute).min()
            let end = actuals.map(\.endMinute).max()
            let minutes = Int(unionMinutes(actuals.map { ($0.startMinute, $0.endMinute) }).rounded())

            let status: Deviation.Status
            if actuals.isEmpty {
                if nowMinute < plan.startMinute {
                    status = .upcoming
                } else if nowMinute < plan.endMinute {
                    status = .notStarted
                } else {
                    status = .missed
                }
            } else {
                status = nowMinute < plan.endMinute ? .inProgress : .done
            }
            return Deviation(plan: plan, status: status, actualIds: actuals.map(\.id),
                             actualStart: start, actualEnd: end, actualMinutes: minutes)
        }
    }

    /// どの予定にも結びつかなかった実測
    static func unplanned(timeline: DayTimeline) -> [TimelineSegment] {
        let used = Set(matches(timeline: timeline).flatMap { $0.actuals.map(\.id) })
        return timeline.segments.filter { !used.contains($0.id) }
    }

    /// 実測の id → 結びついた予定
    static func planFor(actualId: UUID, timeline: DayTimeline) -> TimelineSegment? {
        matches(timeline: timeline).first { $0.actuals.contains { $0.id == actualId } }?.plan
    }

    /// 予定と実測を結びつける。
    /// 1. その予定からタイマーを始めた記録(itemId が同じ)
    /// 2. 1が1つも無い予定には、同じ題名で、予定の前後90分の中にある記録
    /// 1つの記録は、1つの予定にしか結びつけない
    private static func matches(timeline: DayTimeline) -> [(plan: TimelineSegment, actuals: [TimelineSegment])] {
        let plans = timeline.planSegments.sorted { ($0.startMinute, $0.endMinute) < ($1.startMinute, $1.endMinute) }
        var used = Set<UUID>()
        var result: [(plan: TimelineSegment, actuals: [TimelineSegment])] = plans.map { ($0, []) }

        // 1. itemId が同じもの
        for index in result.indices {
            let plan = result[index].plan
            let found = timeline.segments.filter { $0.itemId == plan.id && !used.contains($0.id) }
            found.forEach { used.insert($0.id) }
            result[index].actuals = found
        }

        // 2. 題名が同じで、近い時間のもの
        for index in result.indices where result[index].actuals.isEmpty {
            let plan = result[index].plan
            let title = normalized(plan.title)
            guard !title.isEmpty else { continue }
            let found = timeline.segments.filter { segment in
                !used.contains(segment.id)
                    && normalized(segment.title) == title
                    && segment.endMinute > plan.startMinute - titleMatchWindow
                    && segment.startMinute < plan.endMinute + titleMatchWindow
            }
            found.forEach { used.insert($0.id) }
            result[index].actuals = found
        }

        return result.map { ($0.plan, $0.actuals.sorted { $0.startMinute < $1.startMinute }) }
    }

    private static func normalized(_ title: String) -> String {
        title.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "　", with: " ")
            .lowercased()
    }

    // MARK: - 空白の時間

    /// 予定も記録も無い時間
    struct Gap: Identifiable, Equatable {
        let startMinute: Double
        let endMinute: Double
        var id: Double { startMinute }
        var minutes: Int { Int((endMinute - startMinute).rounded()) }
    }

    /// これより短い空白は数えない(分)
    static let minimumGap = 5.0

    /// 空白の時間。その日の最初の予定・記録から、最後の予定・記録まで(今日なら、今まで)のあいだで探す
    static func gaps(timeline: DayTimeline, nowMinute: Double) -> [Gap] {
        let intervals = (timeline.segments + timeline.planSegments)
            .map { ($0.startMinute, $0.endMinute) }
            .filter { $0.1 > $0.0 }
            .sorted { $0.0 < $1.0 }
        guard let first = intervals.first else { return [] }
        let rangeEnd = min(intervals.map(\.1).max() ?? first.1, nowMinute)
        guard rangeEnd > first.0 else { return [] }

        var gaps: [Gap] = []
        var coveredUntil = first.1
        for interval in intervals.dropFirst() {
            if interval.0 > coveredUntil {
                let end = min(interval.0, rangeEnd)
                if end - coveredUntil >= minimumGap {
                    gaps.append(Gap(startMinute: coveredUntil, endMinute: end))
                }
            }
            coveredUntil = max(coveredUntil, interval.1)
            if coveredUntil >= rangeEnd { break }
        }
        return gaps
    }

    static func totalMinutes(of gaps: [Gap]) -> Int {
        gaps.reduce(0) { $0 + $1.minutes }
    }

    // MARK: - 小さな道具

    /// 区間の長さの合計(重なりは1回だけ数える)
    static func unionMinutes(_ intervals: [(Double, Double)]) -> Double {
        var total = 0.0
        var current: (Double, Double)?
        for interval in intervals.sorted(by: { $0.0 < $1.0 }) {
            if let c = current, interval.0 <= c.1 {
                current = (c.0, max(c.1, interval.1))
            } else {
                if let c = current { total += c.1 - c.0 }
                current = interval
            }
        }
        if let c = current { total += c.1 - c.0 }
        return total
    }

    /// 15 → 「15分」、75 → 「1時間15分」
    static func span(_ minutes: Int) -> String {
        let hours = minutes / 60
        let rest = minutes % 60
        if hours == 0 { return "\(rest)分" }
        if rest == 0 { return "\(hours)時間" }
        return "\(hours)時間\(rest)分"
    }

    /// その日の「今」が0時から何分か。過ぎた日は 1440、これからの日は 0
    static func nowMinute(dayKey: String, today: String, minutesOfDay: Int) -> Double {
        if dayKey < today { return 1440 }
        if dayKey > today { return 0 }
        return Double(minutesOfDay)
    }
}
