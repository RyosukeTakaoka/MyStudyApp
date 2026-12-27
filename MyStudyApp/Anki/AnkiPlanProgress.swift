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
// ・出すカードが決まっている予定(「価格時点と時点修正」の 10 枚など): そのカードは、いつ答えてもその予定の 1 枚。
//   ほかの「基準 30枚」の予定には数えない。決まっているカードを全部答えたら終わり
// ・どの予定も、赤い数字(学習中 = 「もう一度」「難しい」などで今日また出るカード)が残っているあいだは終わりにしない。
//   時間のデッキの数字が全部 0 になったときに終わる(枚数そのものは、上の数え方のまま増えない)
struct AnkiPlanProgress: Equatable {
    struct Part: Equatable {
        var target: AnkiPlanTarget
        /// 答えた枚数(枚数が決まっているとき。予定の枚数まで)
        var answered = 0
        /// その種類の、今日の残り(デッキ一覧の数と同じ)。デッキが見つからなければ nil
        var remaining: Int?
        /// 今日もう答えて、今日のうちにまた出るカード(赤い数字)の枚数。0 になるまで終わりにしない
        var again = 0
        var isDone = false

        /// 「論点 12/30枚」「経済 あと 5枚」。枚数がそろっても赤いカードが残っていれば「論点 30/30枚(学習中 あと2枚)」
        var text: String { firstPassDone && again > 0 ? "\(countText)(学習中 あと\(again)枚)" : countText }

        /// 赤いカードのほかは、もう全部答えたか
        private var firstPassDone: Bool {
            if target.cards == nil, let count = target.count, answered >= count { return true }
            return remaining == 0
        }

        private var countText: String {
            if target.cards != nil {
                guard let remaining else { return target.text }
                return "\(target.deckLabel) \(answered)/\(answered + remaining)枚"
            }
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
    ///   - remaining: その種類の、今日の残りの枚数(2 つ目は、もっとあとの予定に決めてあるので数えないカード)
    ///   - again: その種類の、今日もう答えて、今日のうちにまた出るカードの枚数
    static func compute(items: [PlanItem], reviews: [AnkiTodayReview], cards: [AnkiCard], decks: [AnkiDeck],
                        remaining: (AnkiPlanTarget, Set<UUID>) -> Int?,
                        again: (AnkiPlanTarget, Set<UUID>) -> Int) -> [UUID: AnkiPlanProgress] {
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

        let hidden = hiddenCards(plans: plans, cards: cards)
        /// 今日答えたカード
        let answeredIds = Set(reviews.compactMap(\.cardId))

        for review in reviews.sorted(by: { $0.reviewedAt < $1.reviewedAt }) {
            guard let cardId = review.cardId else { continue }
            let card = cardById[cardId]
            guard let deckId = card?.deckId ?? review.deckId, let deckName = deckNames[deckId] else { continue }
            answeredDecks.insert(deckName)
            let family = [cardId, card?.parentCardId].compactMap { $0 }
            /// この予定に、この答えを数えてよいか
            func counts(_ plan: PlanItem) -> Bool {
                let start = plan.createdAt ?? .distantPast
                guard review.reviewedAt >= start else { return false }
                if plan.done, review.reviewedAt > (plan.doneAt ?? .distantPast) { return false }
                // この予定ができてから、もう数えたカード(と、その親から分かれた子)は数えない
                return !family.contains { id in countedAt[id].map { $0 >= start } ?? false }
            }
            // カードが決まっている予定が先
            var place: (plan: Int, part: Int)?
            for (p, plan) in plans.enumerated() where place == nil && counts(plan) {
                if let i = result[p].parts.firstIndex(where: { $0.target.cards?.contains(cardId) ?? false }) { place = (p, i) }
            }
            for (p, plan) in plans.enumerated() where place == nil && counts(plan) {
                if let i = result[p].parts.firstIndex(where: { part in
                    guard part.target.cards == nil, let count = part.target.count else { return false }
                    return part.answered < count && part.target.includes(deckNamed: deckName)
                }) { place = (p, i) }
            }
            if let place {
                result[place.plan].parts[place.part].answered += 1
                countedAt[cardId] = review.reviewedAt
            }
        }

        struct LeftKey: Hashable {
            var deck: String?
            var cards: [UUID]?
            var hidden: Set<UUID>
        }
        var left: [LeftKey: (rest: Int?, again: Int)] = [:]
        for p in result.indices {
            for i in result[p].parts.indices {
                let part = result[p].parts[i]
                let skip = part.target.cards == nil ? hidden[plans[p].id] ?? [] : []
                let key = LeftKey(deck: part.target.deck, cards: part.target.cards, hidden: skip)
                let (rest, back) = left[key] ?? (remaining(part.target, skip), again(part.target, skip))
                left[key] = (rest, back)
                result[p].parts[i].remaining = rest
                result[p].parts[i].again = back
                // 今日その種類を 1 枚も答えていないときは、残り 0 でも終わりにしない(まだ読みこめていないときなど)
                if let ids = part.target.cards {
                    result[p].parts[i].isDone = rest == 0 && back == 0 && ids.contains(where: answeredIds.contains)
                    continue
                }
                let finishedDeck = rest == 0 && answeredDecks.contains { part.target.includes(deckNamed: $0) }
                let reached = part.target.count.map { part.answered >= $0 } ?? false
                result[p].parts[i].isDone = (reached || finishedDeck) && back == 0
            }
        }
        return Dictionary(uniqueKeysWithValues: zip(plans.map(\.id), result))
    }
}

extension AnkiPlanProgress {
    /// 予定ごとに「もっとあとの時間に決めてあるので、まだ出さないカード」(子カードもふくむ)。
    /// 完了にした予定・時間のない予定に決めてある分は、かくさない
    static func hiddenCards(plans: [PlanItem], cards: [AnkiCard]) -> [UUID: Set<UUID>] {
        let fixed: [(start: Int, ids: Set<UUID>)] = plans.compactMap { plan in
            guard !plan.done, let start = plan.startMinutes else { return nil }
            let listed = Set((plan.ankiTargets ?? []).flatMap { $0.cards ?? [] })
            guard !listed.isEmpty else { return nil }
            let children = cards.filter { $0.parentCardId.map { listed.contains($0) } ?? false }.map(\.id)
            return (start, listed.union(children))
        }
        guard !fixed.isEmpty else { return [:] }
        var out: [UUID: Set<UUID>] = [:]
        for plan in plans {
            guard let start = plan.startMinutes else { continue }
            let ids = fixed.filter { $0.start > start }.reduce(into: Set<UUID>()) { $0.formUnion($1.ids) }
            if !ids.isEmpty { out[plan.id] = ids }
        }
        return out
    }
}

/// 時間のデッキ: Anki の予定 1 つ分。「16:30〜16:50 基準」の名前で、Anki タブの上に出す。
/// 予定から作るだけなので、カードは元のデッキに入ったまま(出る日・覚え具合も変わらない)。
/// 予定の時刻が変われば名前も変わり、次の日になれば消える
struct AnkiTimeSlot: Identifiable, Equatable {
    /// 予定の id
    let id: UUID
    var timeText: String
    var startMinutes: Int
    var endMinutes: Int?
    var parts: [AnkiPlanProgress.Part]
    /// もっとあとの時間に決めてあるカード
    var hidden: Set<UUID>
    /// 予定が完了しているか
    var done: Bool

    /// 「価格時点と時点修正」「会計→民法」
    var name: String {
        // 「残りを0まで」のように、たくさんのデッキを空にする予定は、名前をならべると長いので短くする
        if parts.count >= 4, parts.allSatisfy({ $0.target.count == nil }) { return "残りのAnki全部" }
        return parts.map(\.target.deckLabel).joined(separator: "→")
    }
    /// デッキの名前(「9:40〜10:00 価格時点と時点修正」)
    var title: String { "\(timeText) \(name)" }
    var progressText: String { parts.map(\.text).joined(separator: "・") }

    /// 今がこの時間か
    func isNow(minutes: Int) -> Bool { startMinutes <= minutes && minutes < (endMinutes ?? startMinutes + 1) }

    /// 今日の予定から作る(時間と、Anki の種類・枚数のある予定だけ。早い順)
    static func make(items: [PlanItem], progress: [UUID: AnkiPlanProgress], cards: [AnkiCard]) -> [AnkiTimeSlot] {
        let plans = PlanItem.sortedForDisplay(items).filter { !($0.ankiTargets ?? []).isEmpty }
        let hidden = AnkiPlanProgress.hiddenCards(plans: plans, cards: cards)
        return plans.compactMap { item in
            guard let time = item.timeRangeText, let start = item.startMinutes, let parts = progress[item.id]?.parts else { return nil }
            return AnkiTimeSlot(id: item.id, timeText: time, startMinutes: start, endMinutes: item.endMinutes,
                                parts: parts, hidden: hidden[item.id] ?? [], done: item.done)
        }
    }
}

/// 勉強の画面に出す「予定 論点 12/30枚」の 1 行
struct AnkiPlanLine: Equatable {
    var itemId: UUID
    var title: String
    var part: AnkiPlanProgress.Part
}
