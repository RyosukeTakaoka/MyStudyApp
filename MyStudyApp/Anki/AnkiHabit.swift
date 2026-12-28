import Foundation

// 「くせ直し」(12/28 本人の希望)。よくある間違い(紫)をまたしたカードを、その日のうちに正しい言葉で上書きする。
//
//   ① よくある間違いをして「もう一度」 → 次は、問題文の下に正しい言葉だけを見せて答える(show)
//   ② 見て答えられたら → その日のうちに、正しい言葉なしでもう 1 回(hidden)
//   ③ なしで「正解」なら終わり。まちがえたら ① にもどる(なしで正解するまでくり返す)
//
// ・まちがいの言葉は見せない(見ると、まちがいのほうを覚え直してしまうため)。見せるのは正しい言葉だけ
// ・今どこまで進んだかは、答えの記録(anki_reviews の note)に入れる。新しい列やテーブルはいらない。
//   取り消しても、ほかの端末で続けても、最後の答えの記録を見れば同じ続きになる
// ・日がかわったら(4:00)終わり。次の日は、正しい言葉を見せずにふつうに出す
struct AnkiHabitDrill: Codable, Equatable, Sendable {
    enum Round: String, Codable, Sendable {
        case show, hidden, done
    }

    /// 次に出すとき、正しい言葉を見せるか
    var round: Round
    /// 正しい言葉(よくある間違いの correct / 抜ける言葉)
    var words: [String]

    enum CodingKeys: String, CodingKey {
        case round = "habit"
        case words
    }

    // MARK: 記録(anki_reviews の note)との変換

    /// 例: {"habit":"show","words":["不利な影響"]}
    var note: String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(self)).flatMap { String(data: $0, encoding: .utf8) }
    }

    /// ほかのメモ(「出題日を 1 に変更」など)なら nil
    init?(note: String?) {
        guard let note, note.hasPrefix("{"),
              let drill = try? JSONDecoder().decode(AnkiHabitDrill.self, from: Data(note.utf8)) else { return nil }
        self = drill
    }

    init(round: Round, words: [String]) {
        self.round = round
        self.words = words
    }

    // MARK: 決まり

    /// このカードの、今の「くせ直し」。validToday = 取り消していない今日の答え
    static func current(for card: AnkiCard, validToday: [AnkiTodayReview]) -> AnkiHabitDrill? {
        guard card.state.stage == .learning || card.state.stage == .relearning,
              let last = validToday.filter({ $0.cardId == card.id }).max(by: { $0.reviewedAt < $1.reviewedAt }),
              let drill = AnkiHabitDrill(note: last.note), drill.round != .done, !drill.words.isEmpty else { return nil }
        return drill
    }

    /// 答えたあとの「くせ直し」(記録に入れる)。関係のない答えなら nil。
    /// marked = 今回またしてしまった間違いの、正しい言葉
    static func next(current: AnkiHabitDrill?, rating: Int, marked: [String], after: AnkiCardState) -> AnkiHabitDrill? {
        let staysToday = after.stage == .learning || after.stage == .relearning
        if rating == 1 {
            var words = current?.words ?? []
            for word in marked where !words.contains(word) { words.append(word) }
            return words.isEmpty || !staysToday ? nil : AnkiHabitDrill(round: .show, words: words)
        }
        guard var drill = current else { return nil }
        if !staysToday {
            drill.round = .done
        } else if rating >= 3 {
            drill.round = .hidden
        }                                       // 「難しい」は、同じ形でもう一度
        return drill
    }

    /// 正しい言葉を見て答えたときは、「正解」「簡単」でも今日は終わりにしない(言葉なしでもう 1 回出す)。
    /// 見て答えた分なので、覚えぐあい(FSRS)は変えない
    static func adjust(_ outcomes: [AnkiOutcome], card: AnkiCard, drill: AnkiHabitDrill?, preset: AnkiPreset,
                       now: Date) -> [AnkiOutcome] {
        guard drill?.round == .show else { return outcomes }
        let steps = card.state.stage == .relearning ? preset.relearnSteps : preset.learnSteps
        let minutes = steps.last ?? 10
        return outcomes.map { outcome in
            guard outcome.rating >= 3, outcome.state.stage == .review else { return outcome }
            var state = card.state
            state.reps += 1
            state.lastReviewAt = now
            state.buriedUntil = nil
            state.dueDay = nil
            state.dueAt = now.addingTimeInterval(minutes * 60)
            return AnkiOutcome(rating: outcome.rating, state: state, leech: false,
                               label: AnkiScheduler.durationLabel(seconds: minutes * 60))
        }
    }

    /// 間違いの、正しい言葉(正しい言葉が決まっていないものは、のぞく)
    static func words(for mistakes: [AnkiMistake]) -> [String] {
        var words: [String] = []
        for mistake in mistakes {
            let word = (mistake.kind == "missing" ? mistake.text : mistake.correct ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !word.isEmpty, !words.contains(word) { words.append(word) }
        }
        return words
    }
}
