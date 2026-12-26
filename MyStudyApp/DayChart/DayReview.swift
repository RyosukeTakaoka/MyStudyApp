import Foundation

// 予定と実際の記録をくらべる計算(画面は持たない。テストしやすいように、ここだけで完結させる)。
// 終わった予定の行に「15分おくれて開始・30分短かった」のような一言を出すのに使う。
// 記録や予定を書きかえることはしない(見るだけ)。
enum DayReview {

    /// このくらいのずれ(分)までは「予定どおり」とみなす
    static let onTimeMargin = 5
    /// 題名で結びつけるとき、予定の前後どこまでの記録を見るか(分)
    static let titleMatchWindow = 90.0

    /// 予定の id → 終わったときの一言。記録が無い予定には出さない。
    /// skipLength: 長さをくらべない予定(実績の時間を手で直したもの)
    static func closingNotes(plans: [TimelineSegment], actuals: [TimelineSegment], skipLength: Set<UUID> = []) -> [UUID: String] {
        var notes: [UUID: String] = [:]
        for (plan, found) in matches(plans: plans, actuals: actuals) {
            guard let start = found.map(\.startMinute).min() else { continue }
            let delay = Int((start - plan.startMinute).rounded())
            let minutes = Int(unionMinutes(found.map { ($0.startMinute, $0.endMinute) }).rounded())
            let difference = skipLength.contains(plan.id) ? 0 : minutes - plan.minutes

            var parts: [String] = []
            if abs(delay) > onTimeMargin {
                parts.append(delay > 0 ? "\(span(delay))おくれて開始" : "\(span(-delay))早く開始")
            }
            if abs(difference) > onTimeMargin {
                parts.append(difference > 0 ? "\(span(difference))長かった" : "\(span(-difference))短かった")
            }
            notes[plan.id] = parts.isEmpty ? "予定どおり" : parts.joined(separator: "・")
        }
        return notes
    }

    /// 予定と実際の記録を結びつける。
    /// 1. その予定からタイマーを始めた記録(itemId が同じ)
    /// 2. 1が1つも無い予定には、同じ題名で、予定の前後90分の中にある記録
    /// 1つの記録は、1つの予定にしか結びつけない
    private static func matches(plans: [TimelineSegment], actuals: [TimelineSegment]) -> [(plan: TimelineSegment, actuals: [TimelineSegment])] {
        var used = Set<UUID>()
        var result: [(plan: TimelineSegment, actuals: [TimelineSegment])] = plans
            .sorted { ($0.startMinute, $0.endMinute) < ($1.startMinute, $1.endMinute) }
            .map { ($0, []) }

        for index in result.indices {
            let plan = result[index].plan
            result[index].actuals = actuals.filter { $0.itemId == plan.id && !used.contains($0.id) }
            used.formUnion(result[index].actuals.map(\.id))
        }
        for index in result.indices where result[index].actuals.isEmpty {
            let plan = result[index].plan
            let title = normalized(plan.title)
            guard !title.isEmpty else { continue }
            result[index].actuals = actuals.filter {
                !used.contains($0.id)
                    && normalized($0.title) == title
                    && $0.endMinute > plan.startMinute - titleMatchWindow
                    && $0.startMinute < plan.endMinute + titleMatchWindow
            }
            used.formUnion(result[index].actuals.map(\.id))
        }
        return result
    }

    private static func normalized(_ title: String) -> String {
        title.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "　", with: " ")
            .lowercased()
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
}
