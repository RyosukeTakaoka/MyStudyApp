import Foundation

/// カードごとの「よくある間違い」1 つ。
/// チャットの Claude が anki_set_mistakes で決めるほか、本人もアプリで足す・直す・消すことができる(AnkiMistakeEditorView)
struct AnkiMistake: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    var cardId: UUID
    /// wrong = 書きまちがえる言葉 / missing = いつも抜ける言葉
    var kind: String
    /// wrong: まちがいの言葉 / missing: 抜ける言葉(正しい答えに書いてあるとおり)
    var text: String
    /// wrong: ほかのまちがい方 / missing: 書いてあれば OK な言いかえ
    var aliases: [String]
    /// 正しい言葉(wrong だけ)
    var correct: String?
    /// ひとことの説明
    var note: String?
    var sortOrder: Int

    enum CodingKeys: String, CodingKey {
        case id, kind, text, aliases, correct, note
        case cardId = "card_id"
        case sortOrder = "sort_order"
    }
}

// 打った答えで、決めてある「よくある間違い」をまたしていないかを調べる(紫のマーカー)。
//
// ・キーワードの自動判定(AnkiJudge)と同じく、端末の中だけで比べる。採点(ボタン)には使わない
// ・全角半角・カタカナひらがな・空白・句読点のちがいは気にしない
// ・端末の AI は使わない(合っている言葉まで紫にしないため、決めた言葉があるときだけ)
enum AnkiMistakes {
    struct Hit: Equatable, Identifiable, Sendable {
        var mistake: AnkiMistake
        /// 紫にする言葉。wrong: 打った答えの中 / missing: 正しい答えの中
        var phrases: [String]

        var id: UUID { mistake.id }
        var isMissing: Bool { mistake.kind == "missing" }
    }

    /// 同じ間違いをしているものを、決めた順に返す。answer は正しい答え(ふつうの文。メモは入れない)
    static func hits(typed: String, answer: String, mistakes: [AnkiMistake],
                     reading: ((String) -> String?)? = nil) -> [Hit] {
        let typedNorm = AnkiJudge.normalize(typed)
        guard !typedNorm.isEmpty else { return [] }
        let answerNorm = AnkiJudge.normalize(answer)
        return mistakes.compactMap { mistake in
            if mistake.kind == "wrong" {
                let found = ([mistake.text] + mistake.aliases).filter { word in
                    let n = AnkiJudge.normalize(word)
                    // 正しい答えにもある言葉は、まちがいにしない(あとでカードの裏を直したとき用)
                    return !n.isEmpty && typedNorm.contains(n) && !answerNorm.contains(n)
                }
                return found.isEmpty ? nil : Hit(mistake: mistake, phrases: found)
            }
            guard mistake.kind == "missing" else { return nil }
            let n = AnkiJudge.normalize(mistake.text)
            // このカードの答えに無い言葉は、抜けたことにしない(親カードの分を子カードで見るとき用)
            guard !n.isEmpty, answerNorm.contains(n) else { return nil }
            // 「書けているか」は、キーワードと同じ決まりで調べる(書き方のちがい・言いかえ・読みも OK)
            let keyword = AnkiKeyword(id: mistake.id, cardId: mistake.cardId, text: mistake.text, aliases: mistake.aliases,
                                      match: "normal", required: false, sortOrder: 0)
            let written = AnkiJudge.judge(typed: typed, keywords: [keyword], reading: reading).first?.found ?? false
            return written ? nil : Hit(mistake: mistake, phrases: [mistake.text])
        }
    }

    /// このカードの答えで起こりうる「よくある間違い」(打たずに答えを見たとき、自分で選ぶため)。
    /// 答えに無い「抜ける言葉」はのぞく(親カードの分を子カードで見るとき用)
    static func possible(answer: String, mistakes: [AnkiMistake]) -> [AnkiMistake] {
        let answerNorm = AnkiJudge.normalize(answer)
        return mistakes.filter { mistake in
            guard mistake.kind == "missing" else { return mistake.kind == "wrong" }
            let n = AnkiJudge.normalize(mistake.text)
            return !n.isEmpty && answerNorm.contains(n)
        }
    }

    /// 正しい答えに出てくる順(上から下)に並べる(12/30 本人の希望。登録した順は関係ない)。
    /// 場所は「正しい言葉」で決める。答えに見つからないものは、元の順のまま最後に置く
    static func inAnswerOrder(_ mistakes: [AnkiMistake], answer: String) -> [AnkiMistake] {
        inAnswerOrder(mistakes, answer: answer) { $0.kind == "missing" ? $0.text : $0.correct ?? "" }
    }

    static func inAnswerOrder<Item>(_ items: [Item], answer: String, word: (Item) -> String) -> [Item] {
        guard items.count > 1 else { return items }
        let answerNorm = AnkiJudge.normalize(answer)
        let keyed = items.enumerated().map { index, item -> (position: Int, index: Int, item: Item) in
            let n = AnkiJudge.normalize(word(item))
            guard !n.isEmpty, let range = answerNorm.range(of: n) else { return (Int.max, index, item) }
            return (answerNorm.distance(from: answerNorm.startIndex, to: range.lowerBound), index, item)
        }
        return keyed.sorted { ($0.position, $0.index) < ($1.position, $1.index) }.map(\.item)
    }

    /// 打った答えの色分けに、紫(.mistake)を重ねる
    static func mark(_ segments: [AnkiDiff.Segment], phrases: [String]) -> [AnkiDiff.Segment] {
        let units = segments.flatMap { s in AnkiDiff.units(s.text).map { (unit: $0, kind: s.kind) } }
        let flags = flags(units.map(\.unit.key), phrases: phrases)
        var result: [AnkiDiff.Segment] = []
        for (i, item) in units.enumerated() {
            let kind = flags[i] ? .mistake : item.kind
            if result.last?.kind == kind {
                result[result.count - 1].text += item.unit.text
            } else {
                result.append(AnkiDiff.Segment(text: item.unit.text, kind: kind))
            }
        }
        return result
    }

    /// 文字の並び(比べる形。nil = 句読点など)の中で、phrases が出てくるところに true をつける
    static func flags(_ keys: [String?], phrases: [String]) -> [Bool] {
        var result = [Bool](repeating: false, count: keys.count)
        // 1 文字ずつにならし、元の何番目の文字かを覚えておく(「㈱」のように、ならすと 2 文字以上になるものがあるため)
        var chars: [Character] = [], owner: [Int] = []
        for (i, key) in keys.enumerated() {
            for c in key ?? "" { chars.append(c); owner.append(i) }
        }
        for phrase in phrases {
            let word = Array(AnkiJudge.normalize(phrase))
            guard !word.isEmpty, chars.count >= word.count else { continue }
            for start in 0...(chars.count - word.count) where chars[start] == word[0] {
                guard chars[start..<(start + word.count)].elementsEqual(word) else { continue }
                // 間の句読点・空白もいっしょに塗る
                for i in owner[start]...owner[start + word.count - 1] { result[i] = true }
            }
        }
        return result
    }
}
