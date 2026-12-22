import Foundation

// Anki の予定(「論点Anki ① 30枚」など)が、今日どこまで進んだか。
//
// 数え方:
// ・種類(デッキ)が合う予定を、早い時刻の予定から順に埋める(① が 30 枚になったら、次のカードから ②)。
//   時刻は見ない。予定より早く・おそくやっても、やった枚数だけ進む
// ・答えたカード 1 枚で 1 枚。同じカードが「もう一度」でまた出ても、2 枚とは数えない
// ・予定を作ったあとに答えた分だけ数える(昼に「残り 30 枚」で立て直したら、朝の分は入れない)
// ・自分で先にチェックした予定には、そのあとの分を入れない(次の予定に入る)
// ・その種類の残りが 0 になったら、枚数にとどいていなくても終わり(「約16枚」が本当は 14 枚だったとき)
// ・子カード: 予定を作ったときからある子は、ふつうのカードと同じ 1 枚。
//   予定の途中で親に「もう一度」が続いて出てきた子は、親を 1 枚と数えてあるので数えない
//   (数えると、予定の枚数に入っていた別のカードが残ったまま終わってしまうため)
struct AnkiPlanProgress: Equatable {
    struct Part: Equatable {
        var target: AnkiPlanTarget
        /// 答えた枚数(枚数が決まっているとき。予定の枚数まで)
        var answered = 0
        /// その種類の、今日の残り(デッキ一覧の数と同じ)。デッキが見つからなければ nil
        var remaining: Int?
        var isDone = false

        /// 「論点 12/30枚」「経済 あと 5枚」
        var text: String {
            if let count = target.count { return "\(target.deckLabel) \(answered)/\(count)枚" }
            guard let remaining else { return target.text }
            return remaining == 0 ? "\(target.deckLabel) 残り0" : "\(target.deckLabel) あと\(remaining)枚"
        }
    }

    var parts: [Part]
    var isDone: Bool { !parts.isEmpty && parts.allSatisfy(\.isDone) }
    var text: String { parts.map(\.text).joined(separator: "・") }

    /// - Parameters:
    ///   - items: その日(Anki の日。4:00 区切り)の予定
    ///   - reviews: 今日の答え(取り消したものを除いたもの)
    ///   - remaining: その種類の、今日の残りの枚数
    static func compute(items: [PlanItem], reviews: [AnkiTodayReview], cards: [AnkiCard], decks: [AnkiDeck],
                        remaining: (AnkiPlanTarget) -> Int?) -> [UUID: AnkiPlanProgress] {
        let plans = PlanItem.sortedForDisplay(items).filter { !($0.ankiTargets ?? []).isEmpty }
        guard !plans.isEmpty else { return [:] }
        let deckNames = Dictionary(decks.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let cardById = Dictionary(cards.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var result = plans.map { plan in
            AnkiPlanProgress(parts: (plan.ankiTargets ?? []).map { Part(target: $0) })
        }
        /// カードを最後に「1 枚」と数えた時刻
        var countedAt: [UUID: Date] = [:]
        /// 今日答えたカードのデッキ
        var answeredDecks = Set<String>()

        for review in reviews.sorted(by: { $0.reviewedAt < $1.reviewedAt }) {
            guard let cardId = review.cardId else { continue }
            let card = cardById[cardId]
            guard let deckId = card?.deckId ?? review.deckId, let deckName = deckNames[deckId] else { continue }
            answeredDecks.insert(deckName)
            search: for (p, plan) in plans.enumerated() {
                let start = plan.createdAt ?? .distantPast
                guard review.reviewedAt >= start else { continue }
                if plan.done, review.reviewedAt > (plan.doneAt ?? .distantPast) { continue }
                // この予定ができてから、もう数えたカード(と、その親から分かれた子)は数えない
                let family = [cardId, card?.parentCardId].compactMap { $0 }
                if family.contains(where: { (countedAt[$0] ?? .distantPast) >= start && countedAt[$0] != nil }) { continue }
                for i in result[p].parts.indices {
                    let part = result[p].parts[i]
                    guard let count = part.target.count, part.answered < count,
                          part.target.includes(deckNamed: deckName) else { continue }
                    result[p].parts[i].answered += 1
                    countedAt[cardId] = review.reviewedAt
                    break search
                }
            }
        }

        var left: [String?: Int?] = [:]
        for p in result.indices {
            for i in result[p].parts.indices {
                let part = result[p].parts[i]
                let rest: Int?
                if let known = left[part.target.deck] { rest = known } else {
                    rest = remaining(part.target)
                    left[part.target.deck] = .some(rest)
                }
                result[p].parts[i].remaining = rest
                // 今日その種類を 1 枚も答えていないときは、残り 0 でも終わりにしない(まだ読みこめていないときなど)
                let finishedDeck = rest == 0 && answeredDecks.contains { part.target.includes(deckNamed: $0) }
                let reached = part.target.count.map { part.answered >= $0 } ?? false
                result[p].parts[i].isDone = reached || finishedDeck
            }
        }
        return Dictionary(uniqueKeysWithValues: zip(plans.map(\.id), result))
    }
}

/// 勉強の画面に出す「予定 論点 12/30枚」の 1 行
struct AnkiPlanLine: Equatable {
    var itemId: UUID
    var title: String
    var part: AnkiPlanProgress.Part
}

extension Notification.Name {
    /// 枚数が終わって、予定を自動で完了にした(userInfo["title"] = 予定の題名)
    static let ankiPlanCompleted = Notification.Name("ankiPlanCompleted")
}
