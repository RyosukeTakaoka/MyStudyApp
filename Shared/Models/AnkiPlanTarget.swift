import Foundation

/// Anki の予定の「種類(デッキ)と枚数」。items.anki_targets の1つ分。
/// 例: 「論点Anki 30枚」→ deck = "論点"、count = 30。「残りを0まで」→ count = nil。「全部のデッキ」→ deck = nil
struct AnkiPlanTarget: Codable, Hashable, Sendable {
    /// デッキの名前(子デッキもふくむ)。nil なら全部のデッキ
    var deck: String?
    /// 枚数。nil なら「残りが 0 になるまで」
    var count: Int?
    /// 出すカードが決まっているとき、そのカードの id(出す順)。いくつもの小さいデッキにまたがってもよい。
    /// nil ならデッキ全体から出す
    var cards: [UUID]? = nil
    /// 時間のデッキにつける名前(例「価格時点と時点修正」)。nil ならデッキの名前
    var name: String? = nil

    /// 画面に出す短い名前(「鑑定評価基準」は「基準」、子デッキは最後の部分)
    var deckLabel: String {
        if let name, !name.isEmpty { return name }
        guard let deck else { return "全部" }
        let last = deck.components(separatedBy: "::").last ?? deck
        return last == "鑑定評価基準" ? "基準" : last
    }

    /// 「論点 30枚」「経済 0まで」
    var text: String {
        if let cards { return "\(deckLabel) \(cards.count)枚" }
        return count.map { "\(deckLabel) \($0)枚" } ?? "\(deckLabel) 残り0まで"
    }

    /// その名前のデッキのカードを数えるか(自分か、その子・孫)
    func includes(deckNamed name: String) -> Bool {
        guard let deck else { return true }
        return name == deck || name.hasPrefix(deck + "::")
    }
}
