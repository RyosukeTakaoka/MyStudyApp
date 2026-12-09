import Foundation

// FSRS-6(Anki が使っている「次にいつ出すか」を決める計算)。
// Anki と同じ式・同じ既定の値です。式は docs/ANKI_DESIGN.md にも書いてあります。
//
// ことば:
//   S(安定性)  … 想起率が 90% に下がるまでの日数。大きいほどよく覚えている
//   D(難しさ)  … 1〜10。大きいほど難しいカード
//   R(想起率)  … いま思い出せる確率
//   G(評価)    … 1 もう一度 / 2 難しい / 3 正解 / 4 簡単
struct FSRS: Sendable {
    static let defaultParams: [Double] = [
        0.212, 1.2931, 2.3065, 8.2956, 6.4133, 0.8334, 3.0194, 0.001, 1.8722, 0.1666, 0.796,
        1.4835, 0.0614, 0.2629, 1.6483, 0.6014, 1.8729, 0.5425, 0.0912, 0.0658, 0.1542,
    ]
    static let minStability = 0.001
    static let maxStability = 36500.0

    let w: [Double]

    /// params が空・数が足りないときは既定の値を使う
    init(params: [Double] = []) {
        w = params.count >= 21 ? Array(params.prefix(21)) : FSRS.defaultParams
    }

    struct Memory: Equatable, Sendable {
        var stability: Double
        var difficulty: Double
    }

    /// 忘れ方の曲線の形(カードごとに保存されていればそれ、なければ w20)
    func decay(_ cardDecay: Double? = nil) -> Double { -(cardDecay ?? w[20]) }

    private func factor(_ decay: Double) -> Double { pow(0.9, 1 / decay) - 1 }

    /// elapsedDays 日たったときの想起率
    func retrievability(elapsedDays: Double, stability: Double, cardDecay: Double? = nil) -> Double {
        let d = decay(cardDecay)
        return pow(1 + factor(d) * elapsedDays / stability, d)
    }

    /// 想起率が desiredRetention に下がるまでの日数(丸める前)
    func interval(stability: Double, desiredRetention: Double, cardDecay: Double? = nil) -> Double {
        let d = decay(cardDecay)
        return stability / factor(d) * (pow(desiredRetention, 1 / d) - 1)
    }

    private func initialDifficulty(_ g: Int) -> Double {
        w[4] - exp(w[5] * Double(g - 1)) + 1
    }

    private func clampD(_ d: Double) -> Double { min(max(d, 1), 10) }
    private func clampS(_ s: Double) -> Double { min(max(s, FSRS.minStability), FSRS.maxStability) }

    private func nextDifficulty(_ d: Double, _ g: Int) -> Double {
        let delta = -w[6] * Double(g - 3)
        let damped = d + delta * (10 - d) / 9
        return clampD(w[7] * (initialDifficulty(4) - damped) + damped)
    }

    private func recallStability(d: Double, s: Double, r: Double, g: Int) -> Double {
        let hard = g == 2 ? w[15] : 1
        let easy = g == 4 ? w[16] : 1
        return s * (exp(w[8]) * (11 - d) * pow(s, -w[9]) * (exp(w[10] * (1 - r)) - 1) * hard * easy + 1)
    }

    private func forgetStability(d: Double, s: Double, r: Double) -> Double {
        let sf = w[11] * pow(d, -w[12]) * (pow(s + 1, w[13]) - 1) * exp(w[14] * (1 - r))
        return min(sf, s / exp(w[17] * w[18]))
    }

    private func shortTermStability(s: Double, g: Int) -> Double {
        var inc = exp(w[17] * (Double(g - 3) + w[18])) * pow(s, -w[19])
        if g >= 3 { inc = max(inc, 1) }
        return s * inc
    }

    /// 答えたあとの S と D。memory が nil なら初めて答えたとき。elapsedDays は Anki の日で数えた日数(同じ日なら 0)
    func next(memory: Memory?, elapsedDays: Int, rating g: Int, cardDecay: Double? = nil) -> Memory {
        let g = min(max(g, 1), 4)
        guard let m = memory else {
            return Memory(stability: clampS(w[g - 1]), difficulty: clampD(initialDifficulty(g)))
        }
        let s: Double
        if elapsedDays <= 0 {
            s = shortTermStability(s: m.stability, g: g)
        } else {
            let r = retrievability(elapsedDays: Double(elapsedDays), stability: m.stability, cardDecay: cardDecay)
            s = g == 1 ? forgetStability(d: m.difficulty, s: m.stability, r: r)
                       : recallStability(d: m.difficulty, s: m.stability, r: r, g: g)
        }
        return Memory(stability: clampS(s), difficulty: nextDifficulty(m.difficulty, g))
    }
}
