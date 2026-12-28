import Foundation

// 「今日どのカードを、どの順で出すか」を決める(Anki の v3 スケジューラと同じ考え方)。
//
// ・デッキを選ぶと、そのデッキと子デッキのカードが出る
// ・新規の上限: 選んだデッキの上限と、カードが入っているデッキ(とそのあいだのデッキ)それぞれの上限の両方を守る
//   (鑑定評価基準: デッキだけの上限 5、プリセットは 10 → 1 日 5 枚まで)
// ・今日すでに出した新規・復習の数は、今日の答えの記録から数える(取り消したものは数えない)
// ・出す順: 時刻が来た学習中のカード → 復習(期日の古い順) → 新規(位置の小さい順) → 少し先の学習中のカード
//   (プリセットの「1 周目は Again を最後に」がオンなら: 復習 → 新規 → 学習中のカード)
// ・子カード: 子を覚えているあいだの親(parent_paused)と、親に戻ったあとの子(resting)は出さない。
//   戻った親をまたまちがえて、子を「その日だけ」もう一度出したときは、次の日は子が残っていても親だけを出す
//   子カードの新規は上限に数えず、作った日から出す(ほかの新規より先に、順番どおり)
// ・「あとで調べる」を押したカード: 説明が入るまで出さない・数えない(waitingIds)。出る日や覚え具合は変えないので、
//   止まっているあいだに期日がすぎていたら、説明が入った日に出る
struct AnkiQueue {
    var decks: [AnkiDeck]
    var presets: [UUID: AnkiPreset]
    var cards: [AnkiCard]
    var todayReviews: [AnkiTodayReview]
    /// 「あとで調べる」を押して、まだ説明が入っていないカード
    var waitingIds: Set<UUID> = []
    var now: Date

    /// 学習中のカードを、何秒前倒しで出してよいか(Anki の初期設定 20 分)
    static let learnAheadSeconds: TimeInterval = 20 * 60

    struct Counts: Equatable, Sendable {
        var new = 0
        var learning = 0
        var review = 0
        var total: Int { new + learning + review }
    }

    private var todayKey: String { AnkiDay.key(of: now) }

    func preset(for deck: AnkiDeck) -> AnkiPreset {
        deck.presetId.flatMap { presets[$0] } ?? .fallback
    }

    private func newLimit(_ deck: AnkiDeck) -> Int { deck.newLimit ?? preset(for: deck).newPerDay }
    private func reviewLimit(_ deck: AnkiDeck) -> Int { deck.reviewLimit ?? preset(for: deck).reviewsPerDay }

    /// 取り消していない、今日の答え
    var validToday: [AnkiTodayReview] {
        let undone = Set(todayReviews.compactMap(\.undoesReviewId))
        return todayReviews.filter { $0.kind != "undo" && !undone.contains($0.id) && $0.rating > 0 }
    }

    private func isAvailable(_ card: AnkiCard) -> Bool {
        if card.state.suspended { return false }
        if card.state.parentPaused { return false }
        if waitingIds.contains(card.id) { return false }
        if card.isChild, card.state.childState == AnkiCardState.childResting { return false }
        if let buried = card.state.buriedUntil, buried >= todayKey { return false }
        if let parentId = card.parentCardId, let parent = cards.first(where: { $0.id == parentId }),
           !AnkiFamily.canShow(childOf: parent.state, now: now) { return false }
        return true
    }

    /// 戻った親をまたまちがえて、「その日だけ」もう一度出している子か
    private func isRecheckChild(_ card: AnkiCard) -> Bool {
        guard let parentId = card.parentCardId, isAvailable(card),
              let parent = cards.first(where: { $0.id == parentId }) else { return false }
        return AnkiFamily.isRechecking(parent: parent.state, now: now)
    }

    /// selected の中で、カードのデッキまでの道のり(selected 自身もふくむ)
    private func path(from selected: AnkiDeck, to deckId: UUID, byId: [UUID: AnkiDeck]) -> [AnkiDeck] {
        guard let deck = byId[deckId] else { return [selected] }
        return decks.filter { $0.contains(deck) && selected.contains($0) }
    }

    // MARK: 種類ごとのカード

    /// 時刻で決まる学習中のカード(時刻の早い順)。until までに時刻が来るもの
    private func intradayLearning(in ids: Set<UUID>, until: Date) -> [AnkiCard] {
        cards.filter {
            ids.contains($0.deckId) && isAvailable($0)
                && ($0.state.stage == .learning || $0.state.stage == .relearning)
                && ($0.state.dueAt.map { $0 <= until } ?? false)
        }
        .sorted { ($0.state.dueAt ?? .distantPast) < ($1.state.dueAt ?? .distantPast) }
    }

    /// 今日出す復習(日で決まる学習中のカードもふくむ)。上限を守った分だけ
    private func dueReviews(in selected: AnkiDeck, ids: Set<UUID>, byId: [UUID: AnkiDeck]) -> [AnkiCard] {
        let today = todayKey
        let candidates = cards.filter {
            ids.contains($0.deckId) && isAvailable($0) && $0.state.dueAt == nil
                && $0.state.stage != .new && ($0.state.dueDay.map { $0 <= today } ?? false)
        }
        .sorted {
            let a = $0.state.dueDay ?? "", b = $1.state.dueDay ?? ""
            if a != b { return a < b }
            return shuffleKey($0.id) < shuffleKey($1.id)
        }
        let done = validToday.filter { $0.beforeStage == .review }
        return takeWithinLimits(candidates, selected: selected, byId: byId, done: done, limit: reviewLimit)
    }

    /// 子カードの id(今日の新規の数に入れないため)
    private var childIds: Set<UUID> { Set(cards.filter(\.isChild).map(\.id)) }

    /// 今日出す新規。上限を守った分だけ(子カードは上限に数えず、全部・先に出す)
    private func newCards(in selected: AnkiDeck, ids: Set<UUID>, byId: [UUID: AnkiDeck]) -> [AnkiCard] {
        let all = cards.filter { ids.contains($0.deckId) && isAvailable($0) && $0.state.stage == .new }
        let kids = all.filter(\.isChild).sorted {
            ($0.parentCardId?.uuidString ?? "", $0.childOrder ?? Int.max, $0.id.uuidString)
                < ($1.parentCardId?.uuidString ?? "", $1.childOrder ?? Int.max, $1.id.uuidString)
        }
        let candidates = all.filter { !$0.isChild }
        let byPosition = preset(for: selected).newGatherPriority == 1
        let sorted = candidates.sorted {
            if !byPosition {
                let a = byId[$0.deckId]?.name ?? "", b = byId[$1.deckId]?.name ?? ""
                if a != b { return a < b }
            }
            return ($0.newPosition ?? Int.max, $0.id.uuidString) < ($1.newPosition ?? Int.max, $1.id.uuidString)
        }
        let children = childIds
        let done = validToday.filter { $0.beforeStage == .new && !($0.cardId.map { children.contains($0) } ?? false) }
        return kids + takeWithinLimits(sorted, selected: selected, byId: byId, done: done, limit: newLimit)
    }

    /// 候補を前から見て、道のりのどのデッキも上限を超えない分だけ取る
    private func takeWithinLimits(_ candidates: [AnkiCard], selected: AnkiDeck, byId: [UUID: AnkiDeck],
                                  done: [AnkiTodayReview], limit: (AnkiDeck) -> Int) -> [AnkiCard] {
        var remaining: [UUID: Int] = [:]
        for deck in decks where selected.contains(deck) {
            let used = done.filter { r in r.deckId.flatMap { byId[$0] }.map { deck.contains($0) } ?? false }.count
            remaining[deck.id] = max(limit(deck) - used, 0)
        }
        var taken: [AnkiCard] = []
        for card in candidates {
            if (remaining[selected.id] ?? 0) <= 0 { break }
            let way = path(from: selected, to: card.deckId, byId: byId)
            guard way.allSatisfy({ (remaining[$0.id] ?? 0) > 0 }) else { continue }
            for deck in way { remaining[deck.id, default: 0] -= 1 }
            taken.append(card)
        }
        return taken
    }

    private func shuffleKey(_ id: UUID) -> UInt64 {
        var rng = SeededRandom(card: id, reps: AnkiDay.number(of: now))
        return rng.next()
    }

    // MARK: 外から使うもの

    private func scope(_ selected: AnkiDeck) -> (Set<UUID>, [UUID: AnkiDeck]) {
        let byId = Dictionary(uniqueKeysWithValues: decks.map { ($0.id, $0) })
        return (Set(decks.filter { selected.contains($0) }.map(\.id)), byId)
    }

    /// 「今日覚えるカード」の 1 枚がどの種類として出るか
    enum TodayKind: Int, Comparable {
        case learning, review, new
        static func < (a: TodayKind, b: TodayKind) -> Bool { a.rawValue < b.rawValue }
        var title: String {
            switch self {
            case .learning: "学習中"
            case .review: "復習"
            case .new: "新規"
            }
        }
    }

    /// 今日出るカードをまとめて返す(「今日覚えるカード」の画面用)。新規・学習中・復習の全部。
    /// 今日もう答えたカード(前から)+ これから出るカード(いちばん上のデッキごとに、上限どおり)。
    /// 答えた分も残すので、Anki を進めても今日のリストは同じまま
    func todayCards() -> [(card: AnkiCard, kind: TodayKind)] {
        let byId = Dictionary(decks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let cardById = Dictionary(cards.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var seen = Set<UUID>()
        var result: [(card: AnkiCard, kind: TodayKind)] = []
        for review in validToday.sorted(by: { $0.reviewedAt < $1.reviewedAt }) {
            guard let id = review.cardId, let card = cardById[id], seen.insert(id).inserted else { continue }
            // 子を覚えているあいだの親・休んでいる子は出さない
            if card.state.parentPaused || (card.isChild && card.state.childState == AnkiCardState.childResting) { continue }
            // 説明待ちのカードも出さない(意味がわからないまま覚えない)
            if waitingIds.contains(id) { continue }
            let kind: TodayKind = switch review.beforeStage {
            case .new?: .new
            case .learning?, .relearning?: .learning
            default: .review
            }
            result.append((card, kind))
        }
        // Anki の 1 日の終わり(次の日の 4:00)まで
        let endOfDay = Date(timeIntervalSince1970: Double(AnkiDay.number(of: now) + 1) * 86400 - 5 * 3600)
        let roots = decks.filter { $0.parentName == nil }.sorted { $0.name < $1.name }
        for root in roots {
            let ids = Set(decks.filter { root.contains($0) }.map(\.id))
            for card in intradayLearning(in: ids, until: endOfDay) where seen.insert(card.id).inserted {
                result.append((card, .learning))
            }
            for card in dueReviews(in: root, ids: ids, byId: byId) where seen.insert(card.id).inserted {
                result.append((card, card.state.stage == .review ? .review : .learning))
            }
            for card in newCards(in: root, ids: ids, byId: byId) where seen.insert(card.id).inserted {
                result.append((card, .new))
            }
        }
        return result
    }

    /// Anki で今日の分がもう終わったカード(「今日覚えるカード」のしぼり込み用)。
    /// = 今日(4:00 区切り)に 1 回以上答えていて、今日のうちにはもう出ないカード。
    ///   学習中・再学習中で、今日の終わり(次の日の 4:00)までにまた出るカード(1 分後・10 分後など)は、まだ終わっていない。
    ///   期日が今日以前のまま残っている復習・学習中のカード(取り消したあとなど)も、まだ終わっていない
    func finishedToday() -> Set<UUID> {
        let cardById = Dictionary(cards.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let endOfDay = Date(timeIntervalSince1970: Double(AnkiDay.number(of: now) + 1) * 86400 - 5 * 3600)
        let today = todayKey
        var result = Set<UUID>()
        for id in Set(validToday.compactMap(\.cardId)) {
            guard let card = cardById[id] else { continue }
            if isAvailable(card) {
                let state = card.state
                if state.stage == .new { continue }
                if state.stage == .learning || state.stage == .relearning, let due = state.dueAt, due < endOfDay { continue }
                if state.dueAt == nil, let day = state.dueDay, day <= today { continue }
            }
            result.insert(id)
        }
        return result
    }

    /// デッキ一覧に出す数(新規・学習中・復習)
    func counts(for selected: AnkiDeck) -> Counts {
        let (ids, byId) = scope(selected)
        let reviews = dueReviews(in: selected, ids: ids, byId: byId)
        let interday = reviews.filter { $0.state.stage != .review }.count
        return Counts(
            new: newCards(in: selected, ids: ids, byId: byId).count,
            learning: intradayLearning(in: ids, until: now.addingTimeInterval(AnkiQueue.learnAheadSeconds)).count + interday,
            review: reviews.count - interday)
    }

    /// 次に出すカード。nil なら今日はおしまい
    func nextCard(in selected: AnkiDeck, excluding skip: Set<UUID> = []) -> AnkiCard? {
        let (ids, byId) = scope(selected)
        // 「1 周目は Again を最後に」がオンなら、今日の復習と新規が残っているあいだは学習中のカードを先に出さない
        let firstPassFirst = preset(for: selected).againAfterFirstPass
        if !firstPassFirst,
           let card = intradayLearning(in: ids, until: now).first(where: { !skip.contains($0.id) }) { return card }
        let reviews = dueReviews(in: selected, ids: ids, byId: byId).filter { !skip.contains($0.id) }
        let news = newCards(in: selected, ids: ids, byId: byId).filter { !skip.contains($0.id) }
        if let main = Self.mixed(reviews: reviews, news: news, mix: preset(for: selected).newMix).first { return main }
        // 1 周目が終わったら(またはオフなら)学習中のカード。時刻の早い順(= 「もう一度」を押した順)
        return intradayLearning(in: ids, until: now.addingTimeInterval(AnkiQueue.learnAheadSeconds))
            .first { !skip.contains($0.id) }
    }

    /// 今日の復習と新規を、出す順にならべる(プリセットの newMix)
    private static func mixed(reviews: [AnkiCard], news: [AnkiCard], mix: Int) -> [AnkiCard] {
        switch mix {
        case 1: return reviews + news                            // 復習のあと
        case 2: return news + reviews                            // 復習の前
        default:                                                 // 混ぜる: 残りの多いほうから
            var out: [AnkiCard] = []
            var r = reviews[...], n = news[...]
            while !r.isEmpty || !n.isEmpty {
                if r.count >= n.count, let card = r.popFirst() { out.append(card) } else if let card = n.popFirst() { out.append(card) }
            }
            return out
        }
    }

    // MARK: 時間のデッキ(予定 1 つ分のカード)

    /// 時間のデッキの、これから出るカード(先頭が次のカード)。
    /// 種類が 2 つ以上あるとき(会計 → 民法)は、書いてある順に 1 つずつ終わらせる。
    /// 「もう一度」で戻ったカード(と、「その日だけ」もう一度出した子)は、枚数(「約30枚」)に数えずに、その種類の最後に出す
    func slotCards(_ parts: [AnkiPlanProgress.Part], hidden: Set<UUID> = []) -> [AnkiCard] {
        var seen = Set<UUID>()
        return parts.flatMap { slotCards($0, hidden: hidden) }.filter { seen.insert($0.id).inserted }
    }

    private func slotCards(_ part: AnkiPlanProgress.Part, hidden: Set<UUID>) -> [AnkiCard] {
        if let ids = part.target.cards { return listedCards(ids) }
        var queue = self
        queue.waitingIds.formUnion(hidden)       // もっとあとの時間に決めてあるカードは、先に出さない
        let selected = decks.filter { deck in part.target.deck.map { deck.name == $0 } ?? (deck.parentName == nil) }
            .sorted { $0.name < $1.name }
        let answered = Set(validToday.compactMap(\.cardId))
        var left = part.target.count.map { max($0 - part.answered, 0) }
        var out: [AnkiCard] = []
        for deck in selected {
            let (ids, byId) = queue.scope(deck)
            let again = queue.intradayLearning(in: ids, until: now.addingTimeInterval(Self.learnAheadSeconds))
            // 前の日から続いている学習中のカードは、今日の 1 枚として数える
            let carried = again.filter { !answered.contains($0.id) && !queue.isRecheckChild($0) }
            let planned = Self.mixed(reviews: queue.dueReviews(in: deck, ids: ids, byId: byId),
                                     news: queue.newCards(in: deck, ids: ids, byId: byId), mix: preset(for: deck).newMix)
            // 「その日だけ」もう一度出した子は、枚数がそろっていても、この時間に全部出す
            let recheck = planned.filter(queue.isRecheckChild)
            let main = planned.filter { !queue.isRecheckChild($0) }
            let isDue = { (card: AnkiCard) in (card.state.dueAt ?? now) <= now }
            /// 「1 周目は Again を最後に」がオフなら、時刻の来た学習中のカードが先(ふつうのデッキと同じ)
            let learningFirst = !preset(for: deck).againAfterFirstPass
            // 枚数が決まっているときは、出す順に数えて、その枚数で止める(戻ったカードは数えない)
            var once = learningFirst ? carried.filter(isDue) + main + carried.filter { !isDue($0) } : main + carried
            if let rest = left {
                once = Array(once.prefix(rest))
                left = rest - once.count
            }
            let allowed = Set(once.map(\.id))
            let learning = again.filter { answered.contains($0.id) || allowed.contains($0.id) || queue.isRecheckChild($0) }
            if learningFirst { out += learning.filter(isDue) }
            out += main.filter { allowed.contains($0.id) }
            out += recheck
            out += learningFirst ? learning.filter { !isDue($0) } : learning
        }
        return out
    }

    /// その種類のカードのうち、今日もう答えて、今日のうちに(次の日の 4:00 までに)また出るもの。
    /// 時間のデッキの赤い数字。これが残っているあいだは、予定を完了にしない。
    /// カードが決まっている分では、途中で分けた子カードの、まだ答えていない分もふくむ(それも同じ時間に出すため)。
    /// 「その日だけ」もう一度出した子は、どちらの分でも、まだ答えていない分もふくむ
    func againToday(_ target: AnkiPlanTarget, hidden: Set<UUID> = []) -> [AnkiCard] {
        let answered = Set(validToday.compactMap(\.cardId))
        let endOfDay = Date(timeIntervalSince1970: Double(AnkiDay.number(of: now) + 1) * 86400 - 5 * 3600)
        let isBack = { (card: AnkiCard) in
            answered.contains(card.id) && (card.state.stage == .learning || card.state.stage == .relearning)
                && (card.state.dueAt.map { $0 < endOfDay } ?? false)
        }
        if let ids = target.cards {
            let listed = Set(ids)
            return cards.filter { card in
                guard isAvailable(card) else { return false }
                if listed.contains(card.id) { return isBack(card) }
                guard card.parentCardId.map({ listed.contains($0) }) ?? false else { return false }
                return isBack(card) || isDueToday(card, answered: answered)
            }
        }
        let deckIds = Set(decks.filter { target.includes(deckNamed: $0.name) }.map(\.id))
        return cards.filter { deckIds.contains($0.deckId) && !hidden.contains($0.id) && isAvailable($0)
                && (isBack($0) || (isRecheckChild($0) && isDueToday($0, answered: answered))) }
    }

    /// カードが決まっている分。書いてある順に出し、戻ったカード(と、途中で分けた子カード)は最後に出す
    private func listedCards(_ ids: [UUID]) -> [AnkiCard] {
        let listed = Set(ids)
        let answered = Set(validToday.compactMap(\.cardId))
        let children = cards.filter { !listed.contains($0.id) && ($0.parentCardId.map { listed.contains($0) } ?? false) }
            .filter { isDueToday($0, answered: answered) }
            .sorted { ($0.childOrder ?? Int.max, $0.id.uuidString) < ($1.childOrder ?? Int.max, $1.id.uuidString) }
        let ahead = now.addingTimeInterval(Self.learnAheadSeconds)
        let back = cards.filter {
            (listed.contains($0.id) || ($0.parentCardId.map { listed.contains($0) } ?? false))
                && isAvailable($0) && ($0.state.dueAt.map { $0 <= ahead } ?? false)
        }
        .sorted { ($0.state.dueAt ?? .distantPast) < ($1.state.dueAt ?? .distantPast) }
        return firstPass(of: ids) + children + back
    }

    /// 決まっているカードのうち、今日まだ答えていないもの(書いてある順)。
    /// 出る日が先のカードは出さない(出る日や覚え具合を変えないため)
    func firstPass(of ids: [UUID]) -> [AnkiCard] {
        let byId = Dictionary(cards.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let answered = Set(validToday.compactMap(\.cardId))
        var seen = Set<UUID>()
        return ids.compactMap { byId[$0] }.filter { seen.insert($0.id).inserted && isDueToday($0, answered: answered) }
    }

    /// 今日まだ答えていなくて、今日出るカードか(新規・期日が今日までの復習・前の日から続いている学習中)
    private func isDueToday(_ card: AnkiCard, answered: Set<UUID>) -> Bool {
        guard isAvailable(card) else { return false }
        if let due = card.state.dueAt {
            return !answered.contains(card.id) && due <= now.addingTimeInterval(Self.learnAheadSeconds)
        }
        return card.state.stage == .new || (card.state.dueDay.map { $0 <= todayKey } ?? false)
    }

    /// カードのならびを、新規・学習中・復習の数にする
    static func counts(of cards: [AnkiCard]) -> Counts {
        cards.reduce(into: Counts()) { counts, card in
            switch card.state.stage {
            case .new: counts.new += 1
            case .learning, .relearning: counts.learning += 1
            case .review: counts.review += 1
            }
        }
    }

    /// 時間のデッキで、まだ時刻が来ていない学習中のカードのいちばん早い時刻
    func nextLearningDue(inSlot parts: [AnkiPlanProgress.Part]) -> Date? {
        parts.compactMap { part -> Date? in
            if let ids = part.target.cards {
                let listed = Set(ids)
                let today = AnkiDay.number(of: now)
                return cards.filter {
                    (listed.contains($0.id) || ($0.parentCardId.map { listed.contains($0) } ?? false)) && isAvailable($0)
                }
                .compactMap(\.state.dueAt)
                .filter { $0 > now && AnkiDay.number(of: $0) == today }
                .min()
            }
            return decks.filter { deck in part.target.deck.map { deck.name == $0 } ?? (deck.parentName == nil) }
                .compactMap { nextLearningDue(in: $0) }.min()
        }
        .min()
    }

    /// まだ時刻が来ていない学習中のカードのうち、いちばん早い時刻(「◯分後にまた出ます」用)
    func nextLearningDue(in selected: AnkiDeck) -> Date? {
        let (ids, _) = scope(selected)
        let today = AnkiDay.number(of: now)
        return cards.filter {
            ids.contains($0.deckId) && isAvailable($0) && ($0.state.stage == .learning || $0.state.stage == .relearning)
        }
        .compactMap(\.state.dueAt)
        .filter { $0 > now && AnkiDay.number(of: $0) == today }
        .min()
    }

    /// 日ごとの復習の枚数(ロードバランサー用。Anki の日の番号 → 枚数)
    static func dueCounts(cards: [AnkiCard]) -> [Int: Int] {
        var counts: [Int: Int] = [:]
        for card in cards where card.state.stage == .review && !card.state.suspended {
            if let day = card.state.dueDay.flatMap(AnkiDay.number(of:)) { counts[day, default: 0] += 1 }
        }
        return counts
    }
}
