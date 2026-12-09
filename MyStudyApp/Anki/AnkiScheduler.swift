import Foundation

/// ボタン 1 つぶんの結果(押したらカードがどうなるか)
struct AnkiOutcome: Equatable, Sendable {
    var rating: Int                // 1 もう一度 / 2 難しい / 3 正解 / 4 簡単
    var state: AnkiCardState
    var leech: Bool                // リーチ(何度も忘れるカード)になったか
    /// ボタンの上に出す「次に出るまで」("<1分" "10分" "3日" "1.5か月")
    var label: String
}

// カードに答えたとき、次にいつ出すかを決める(Anki の v3 スケジューラ + FSRS と同じ考え方)。
//
// ・新規 / 学習中: 学習ステップ(1分 → 10分)を順に進む。最後のステップで「正解」なら卒業して復習へ
// ・復習: FSRS で次の間隔を決め、少しだけ日をずらす(ファズ)。ずらす先は、復習の少ない日を選びやすくする(ロードバランサー)
// ・復習で「もう一度」: 忘れた回数(lapses)を 1 増やし、再学習ステップ(10分)へ
//
// 同じカード・同じ回数なら同じ結果になるように、ゆらぎ(乱数)はカードの id と回数から作ります
// (ボタンの上に見せた日数と、押したあとの日数が必ず同じになるように)。
struct AnkiScheduler: Sendable {
    var preset: AnkiPreset
    var now: Date
    /// 日ごとの復習の枚数(Anki の日の番号 → 枚数)。ロードバランサーが使う
    var dueCounts: [Int: Int] = [:]

    private var fsrs: FSRS { FSRS(params: preset.fsrsParams) }
    private var today: Int { AnkiDay.number(of: now) }

    /// 4 つのボタンの結果(1〜4 の順)
    func outcomes(for card: AnkiCard) -> [AnkiOutcome] {
        var rng = SeededRandom(card: card.id, reps: card.state.reps)
        let old = card.state
        let prior: FSRS.Memory? = {
            guard old.stage != .new else { return nil }
            if let s = old.stability, let d = old.difficulty { return FSRS.Memory(stability: s, difficulty: d) }
            // FSRS の値が無い古いカード: 今の間隔から始める
            return FSRS.Memory(stability: Double(max(old.intervalDays, 1)), difficulty: 5)
        }()
        let elapsed = old.lastReviewAt.map { max(today - AnkiDay.number(of: $0), 0) } ?? 0

        // まず、評価ごとの S と D(覚えぐあい)を出す
        let memories = (1...4).map { fsrs.next(memory: prior, elapsedDays: elapsed, rating: $0, cardDecay: card.decay) }
        let idealDays = memories.map {
            fsrs.interval(stability: $0.stability, desiredRetention: preset.desiredRetention, cardDecay: card.decay)
        }

        var results: [AnkiOutcome] = []
        var lastGraduated: Int?        // 直前のボタンの日数(「簡単」は「正解」より長くする)
        for g in 1...4 {
            var s = old
            s.stability = memories[g - 1].stability
            s.difficulty = memories[g - 1].difficulty
            s.lastReviewAt = now
            s.reps += 1
            s.buriedUntil = nil
            var leech = false
            var shownDelay: Double?        // ボタンに出す待ち時間(ゆらぎを足す前。Anki と同じく「10分」と出す)

            switch old.stage {
            case .new, .learning, .relearning:
                let relearn = old.stage == .relearning
                let steps = relearn ? preset.relearnSteps : preset.learnSteps
                let current = old.stage == .new ? 0 : min(old.learningStep, max(steps.count - 1, 0))
                var step: Int?             // nil = 卒業
                var delay: Double = 0      // 秒
                switch g {
                case 1:
                    if !steps.isEmpty { step = 0; delay = steps[0] * 60 }
                case 2:
                    if !steps.isEmpty { step = current; delay = hardDelay(steps: steps, index: current) }
                case 3:
                    // 新規のカードは「1 つ目のステップを終えた」ので、2 つ目へ進む
                    let target = old.stage == .new ? 1 : current + 1
                    if target < steps.count { step = target; delay = steps[target] * 60 }
                default:
                    break
                }
                if let step {
                    s.stage = relearn ? .relearning : .learning
                    s.learningStep = step
                    s.dueAt = now.addingTimeInterval(learningFuzz(delay, &rng))
                    s.dueDay = nil
                    shownDelay = delay
                    if !relearn { s.intervalDays = 0 }
                    lastGraduated = nil
                } else {
                    let minimum = (lastGraduated ?? 0) + 1
                    let days = fuzzedInterval(idealDays[g - 1], minimum: max(minimum, 1), &rng)
                    graduate(&s, days: days)
                    lastGraduated = days
                }

            case .review:
                if g == 1 {
                    s.lapses += 1
                    leech = isLeech(lapses: s.lapses)
                    let days = max(Int(idealDays[0].rounded()), 1)
                    if preset.relearnSteps.isEmpty {
                        graduate(&s, days: min(days, preset.maxInterval))
                    } else {
                        s.stage = .relearning
                        s.learningStep = 0
                        s.intervalDays = min(days, preset.maxInterval)
                        s.dueAt = now.addingTimeInterval(learningFuzz(preset.relearnSteps[0] * 60, &rng))
                        s.dueDay = nil
                        shownDelay = preset.relearnSteps[0] * 60
                    }
                    if leech && preset.leechAction == 0 { s.suspended = true }
                } else {
                    // 難しい ≥ 1 日、正解 ≥ 難しい + 1、簡単 ≥ 正解 + 1
                    let minimum = (lastGraduated ?? 0) + 1
                    let days = fuzzedInterval(idealDays[g - 1], minimum: minimum, &rng)
                    graduate(&s, days: days)
                    lastGraduated = days
                }
            }
            let buttonLabel = shownDelay.map { AnkiScheduler.durationLabel(seconds: $0) } ?? label(for: s)
            results.append(AnkiOutcome(rating: g, state: s, leech: leech, label: buttonLabel))
        }
        return results
    }

    private func graduate(_ s: inout AnkiCardState, days: Int) {
        s.stage = .review
        s.learningStep = 0
        s.intervalDays = days
        s.dueAt = nil
        s.dueDay = AnkiDay.key(number: today + days)
    }

    /// 「難しい」の待ち時間: 1 つ目のステップなら 1 つ目と 2 つ目の平均、それ以外は今のステップ
    private func hardDelay(steps: [Double], index: Int) -> Double {
        if index == 0 {
            if steps.count >= 2 { return (steps[0] + steps[1]) / 2 * 60 }
            return min(steps[0] * 1.5 * 60, steps[0] * 60 + 86400)
        }
        return steps[index] * 60
    }

    private func isLeech(lapses: Int) -> Bool {
        let t = preset.leechThreshold
        guard t > 0, lapses >= t else { return false }
        return (lapses - t) % max(t / 2, 1) == 0
    }

    /// 学習ステップのゆらぎ: 最大で 25%(5 分まで)おそくする
    private func learningFuzz(_ seconds: Double, _ rng: inout SeededRandom) -> Double {
        let extra = min(seconds * 0.25, 300)
        guard extra >= 1 else { return seconds }
        return seconds + rng.nextDouble() * extra
    }

    // MARK: ファズとロードバランサー

    /// 間隔(日)のゆらぎの幅(Anki と同じ: 2.5 日未満はゆらさない)
    static func fuzzBounds(_ interval: Double, minimum: Int, maximum: Int) -> (Int, Int) {
        let minimum = min(minimum, maximum)
        let ivl = min(max(interval, Double(minimum)), Double(maximum))
        var delta = 0.0
        if ivl >= 2.5 {
            delta = 1
            for (start, end, factor) in [(2.5, 7.0, 0.15), (7.0, 20.0, 0.1), (20.0, Double.infinity, 0.05)] {
                delta += factor * max(min(ivl, end) - start, 0)
            }
        }
        var lower = Int((ivl - delta).rounded())
        var upper = Int((ivl + delta).rounded())
        lower = min(max(lower, minimum), maximum)
        upper = min(max(upper, minimum), maximum)
        if upper == lower, upper > 2, upper < maximum, delta > 0 { upper = lower + 1 }
        return (lower, max(upper, lower))
    }

    private func fuzzedInterval(_ interval: Double, minimum: Int, _ rng: inout SeededRandom) -> Int {
        let (lower, upper) = AnkiScheduler.fuzzBounds(interval, minimum: max(minimum, 1), maximum: preset.maxInterval)
        guard upper > lower else { return lower }
        // 復習の少ない日ほど選ばれやすい。近い日も少しだけ選ばれやすい
        let days = Array(lower...upper)
        let weights = days.map { d -> Double in
            let count = Double(dueCounts[today + d] ?? 0)
            return pow(1 / (count + 1), 2) / Double(max(d, 1))
        }
        let total = weights.reduce(0, +)
        var pick = rng.nextDouble() * total
        for (d, weight) in zip(days, weights) {
            pick -= weight
            if pick <= 0 { return d }
        }
        return upper
    }

    // MARK: 表示

    private func label(for s: AnkiCardState) -> String {
        if s.stage == .learning || s.stage == .relearning, let dueAt = s.dueAt {
            return AnkiScheduler.durationLabel(seconds: dueAt.timeIntervalSince(now))
        }
        return AnkiScheduler.durationLabel(seconds: Double(s.intervalDays) * 86400)
    }

    static func durationLabel(seconds: Double) -> String {
        let minutes = seconds / 60
        if minutes < 1 { return "<1分" }
        if minutes < 60 { return "\(Int(minutes.rounded()))分" }
        let hours = minutes / 60
        if hours < 24 { return trimmed(hours) + "時間" }
        let days = hours / 24
        if days < 30 { return "\(Int(days.rounded()))日" }
        let months = days / 30.4375
        if months < 12 { return trimmed(months) + "か月" }
        return trimmed(days / 365.25) + "年"
    }

    private static func trimmed(_ value: Double) -> String {
        let r = (value * 10).rounded() / 10
        return r == r.rounded() ? String(Int(r)) : String(format: "%.1f", r)
    }
}

/// いつも同じ順に出る乱数(カードの id と回数から作る)
struct SeededRandom {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    init(card: UUID, reps: Int) {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        withUnsafeBytes(of: card.uuid) { bytes in
            for b in bytes { h = (h ^ UInt64(b)) &* 0x100_0000_01b3 }
        }
        state = h ^ UInt64(truncatingIfNeeded: reps &* 0x9E37_79B9)
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// 0 以上 1 未満
    mutating func nextDouble() -> Double { Double(next() >> 11) / Double(1 << 53) }
}
