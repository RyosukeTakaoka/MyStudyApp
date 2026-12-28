import Foundation

// 子カードのしくみ(12/15 本人の希望)。
//
// 覚えられないカード A だけを、本人が小さいカード A1・A2… に分ける。
//   ① 同じカードで「もう一度」が 2 回続いたら、「子カードを作りますか?」と知らせる(自動では作らない)
//   ② 子を覚えているあいだ、親 A は休む(出さない)。親の FSRS の記録は一切変えない
//   ③ 休んでいない子が全部「復習」になり、間隔が 2 日以上になったら、親が次の日に戻る(出る日だけ変える)
//   ④ 親が戻ったら子は休む(子の記録は残す)
//   ⑤ 戻った親でまた「もう一度」が 2 回続いたら、休んでいた子が「その日だけ」もう一度出る(12/28 本人の希望)。
//      ・子は 1 枚ずつ、その日に言えたら(= 今日はもう出なくなったら)休む。間隔が何日かは見ない
//      ・次の日に出るのは、子ではなく親。その日に子が全部終わらなくても、次の日は親だけにする
//      ・親は休み(parentPaused)にせず、出る日だけを次の日にする。
//        「親が休みでないのに子が active」= この「その日だけもう 1 回」の途中、という見分けになる
// 「2 回」「2 日」はプリセットの値。
//
// ここは「答えたら、ほかのどのカードがどう変わるか」を決めるだけ(画面やサーバーには関係しない)。
// 変化は答えの記録といっしょにサーバーへ送る(anki_submit_reviews の "family")ので、電波がなくても動く。

/// 答えで変わった、ほかのカード(親・子)の状態。取り消すときは before にもどす
struct AnkiFamilyChange: Codable, Equatable, Sendable {
    var cardId: UUID
    var before: AnkiCardState
    var after: AnkiCardState

    enum CodingKeys: String, CodingKey {
        case before, after
        case cardId = "card_id"
    }

    /// 取り消し用(前と後を入れかえる)
    var reversed: AnkiFamilyChange { AnkiFamilyChange(cardId: cardId, before: after, after: before) }
}

/// 答えたあとに画面へ知らせること
enum AnkiAnswerEvent: Equatable, Sendable {
    /// ① 「もう一度」が続いた。子カードを作るかたずねる(drafts = 前に分けた下書きの枚数)
    case suggestChildren(parentId: UUID, drafts: Int)
    /// ⑤ 休んでいた子を、その日だけもう一度出す。親は次の日に出る
    case childrenWoken(count: Int)
    /// ③ 子を覚えたので、親が次の日に戻る
    case parentReturns
    /// ⑤ もう一度出した子が、その日に全部終わった
    case recheckDone
}

enum AnkiFamily {
    struct Result: Equatable {
        var state: AnkiCardState
        var changes: [AnkiFamilyChange] = []
        var event: AnkiAnswerEvent?
    }

    /// 答えたあとの、このカードの状態(state)と、ほかのカードの変化を決める。
    /// - card: 答えたカード(答える前)
    /// - state: ボタンで決まった、このカードの次の状態
    /// - cards: 全部のカード(答える前)
    static func afterAnswer(card: AnkiCard, state: AnkiCardState, rating: Int, cards: [AnkiCard],
                            preset: AnkiPreset, now: Date) -> Result {
        var result = Result(state: state)
        // 「もう一度」が何回続いているか
        result.state.againStreak = rating == 1 ? card.state.againStreak + 1 : 0

        if let parentId = card.parentCardId {
            // 子カードに答えた → ③④ 親が戻るか
            guard let parent = cards.first(where: { $0.id == parentId }) else { return result }
            let kids = activeChildren(of: parentId, in: cards)
            guard parent.state.parentPaused else {
                // ⑤ の途中: 言えた子から 1 枚ずつ休む(「もう一度」などで今日また出る子は、まだ休まない)
                guard isRechecking(parent: parent.state, now: now), result.state.stage == .review,
                      kids.contains(where: { $0.id == card.id }) else { return result }
                result.state.childState = AnkiCardState.childResting
                if kids.count == 1 { result.event = .recheckDone }
                return result
            }
            let learned = kids.allSatisfy { kid in
                let s = kid.id == card.id ? result.state : kid.state
                return s.stage == .review && s.intervalDays >= preset.childGraduateDays
            }
            guard learned, kids.contains(where: { $0.id == card.id }) else { return result }
            for kid in kids {
                if kid.id == card.id {
                    result.state.childState = AnkiCardState.childResting
                } else {
                    var after = kid.state
                    after.childState = AnkiCardState.childResting
                    result.changes.append(AnkiFamilyChange(cardId: kid.id, before: kid.state, after: after))
                }
            }
            let after = returningTomorrow(parent.state, now: now)
            result.changes.append(AnkiFamilyChange(cardId: parent.id, before: parent.state, after: after))
            result.event = .parentReturns
            return result
        }

        // 親になりうるカードに答えた → ①⑤
        guard rating == 1, result.state.againStreak >= preset.childAgainThreshold else {
            // ⑤ でその日に終わらなかった子が残っていたら、親に答えたところで休ませる
            if !card.state.parentPaused {
                for kid in activeChildren(of: card.id, in: cards) {
                    var after = kid.state
                    after.childState = AnkiCardState.childResting
                    result.changes.append(AnkiFamilyChange(cardId: kid.id, before: kid.state, after: after))
                }
            }
            return result
        }
        let kids = cards.filter { $0.parentCardId == card.id && !$0.state.suspended }
        if kids.isEmpty {
            // ① ちょうど回数に届いたときだけ知らせる(何度も出てうるさくならないように)
            if result.state.againStreak == preset.childAgainThreshold {
                let drafts = cards.filter { $0.draftParentCardId == card.id && $0.parentCardId == nil }.count
                result.event = .suggestChildren(parentId: card.id, drafts: drafts)
            }
            return result
        }
        // ⑤ 子を、その日だけもう一度出す。親は次の日に出る
        let today = AnkiDay.key(of: now)
        for kid in kids {
            var after = kid.state
            after.childState = AnkiCardState.childActive
            switch after.stage {
            case .review:
                if (after.dueDay ?? today) > today || after.dueDay == nil { after.dueDay = today }
            case .learning, .relearning:
                if (after.dueAt ?? now) > now || after.dueAt == nil { after.dueAt = now }
            case .new:
                break
            }
            if after != kid.state {
                result.changes.append(AnkiFamilyChange(cardId: kid.id, before: kid.state, after: after))
            }
        }
        result.state = returningTomorrow(result.state, now: now)
        result.event = .childrenWoken(count: kids.count)
        return result
    }

    /// 休んでいない子(一時停止したものはのぞく)
    static func activeChildren(of parentId: UUID, in cards: [AnkiCard]) -> [AnkiCard] {
        cards.filter {
            $0.parentCardId == parentId && !$0.state.suspended
                && ($0.state.childState ?? AnkiCardState.childActive) == AnkiCardState.childActive
        }
    }

    /// 親を次の日に出す。変えるのは出る日だけで、FSRS の記録はそのまま
    private static func returningTomorrow(_ state: AnkiCardState, now: Date) -> AnkiCardState {
        var after = state
        after.parentPaused = false
        after.againStreak = 0
        let tomorrow = AnkiDay.number(of: now) + 1
        switch after.stage {
        case .review:
            after.dueDay = AnkiDay.key(number: tomorrow)
        case .learning, .relearning:
            after.dueAt = startOf(day: tomorrow)
        case .new:
            break
        }
        return after
    }

    /// ⑤ の途中(子を「その日だけ」もう一度出しているあいだ)か。親が出る番になったら(次の日の 4:00)終わり
    static func isRechecking(parent: AnkiCardState, now: Date) -> Bool {
        guard !parent.parentPaused else { return false }
        if let dueAt = parent.dueAt { return now < dueAt }
        if let dueDay = parent.dueDay { return AnkiDay.key(of: now) < dueDay }
        return false
    }

    /// 休んでいない子を、今出してよいか。親が戻っているときは、⑤ の途中だけ出す
    /// (親が一時停止・新規のときは、子を止めると両方とも出なくなるので、そのまま出す)
    static func canShow(childOf parent: AnkiCardState, now: Date) -> Bool {
        parent.parentPaused || parent.suspended || parent.stage == .new || isRechecking(parent: parent, now: now)
    }

    /// Anki の日 day のはじまり(日本時間の 4:00)
    static func startOf(day: Int) -> Date {
        Date(timeIntervalSince1970: Double(day) * 86400 - 5 * 3600)
    }

    // MARK: 子カードを作るときの初期値

    /// 子の表の初期値(文字だけ。改行あり)。1 枚目は「親の表(1/3)」、
    /// 2 枚目からは「前のカードの終わり: … → 続きは?」もつける(本人が前から使っている分け方)。
    /// 親の表の「前提・条文」の枠は、ここには入れない(作るときに front(fromPlain:parentFront:) で、枠のままつける)
    static func defaultFront(parentFront: String, number: Int, total: Int, previousBack: String?) -> String {
        let title = AnkiHTML.plain(AnkiPremise.split(parentFront).question)
        var front = "\(title)(\(number)/\(total))"
        if number > 1, let previousBack {
            let tail = lastSentences(AnkiHTML.plain(previousBack))
            if !tail.isEmpty {
                front += "\n前のカードの終わり：\n…\(tail)\n→ 続きは？"
            }
        }
        return front
    }

    /// 子の表(HTML)。書いた文のあとに、親の「前提・条文」の枠を同じ形でつける(文字だけにすると読みにくいため)
    static func front(fromPlain text: String, parentFront: String) -> String {
        let premise = AnkiPremise.split(parentFront).premise
        let question = html(fromPlain: text)
        return premise.isEmpty ? question : "<div>\(question)</div>\(premise)"
    }

    /// 文字だけの表を HTML にする(改行は <br>)
    static func html(fromPlain text: String) -> String {
        escape(text.trimmingCharacters(in: .whitespacesAndNewlines)).replacingOccurrences(of: "\n", with: "<br>")
    }

    /// 文の終わりの 1〜2 文(短すぎるときは 2 文)
    static func lastSentences(_ text: String) -> String {
        let flat = text.replacingOccurrences(of: "\n", with: "").trimmingCharacters(in: .whitespaces)
        var sentences: [String] = []
        var current = ""
        for ch in flat {
            current.append(ch)
            if ch == "。" || ch == "、" && current.count > 40 {
                sentences.append(current)
                current = ""
            }
        }
        if !current.trimmingCharacters(in: .whitespaces).isEmpty { sentences.append(current) }
        guard let last = sentences.last else { return "" }
        if last.count < 20, sentences.count >= 2 {
            return sentences[sentences.count - 2] + last
        }
        // 長すぎるときは、終わりの 40 字だけ
        return last.count > 60 ? String(last.suffix(40)) : last
    }

    /// 親のキーワードのうち、子の裏(文字だけ)に入っているもの
    static func keywords(from parent: [AnkiKeyword], inBack back: String) -> [AnkiKeyword] {
        let text = AnkiJudge.normalize(AnkiHTML.plain(back))
        return parent.filter { k in
            ([k.text] + k.aliases).contains { word in
                let w = AnkiJudge.normalize(word)
                return !w.isEmpty && text.contains(w)
            }
        }
    }

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}

/// 子カード 1 枚の中身(アプリで作って、サーバーの anki_app_make_children に送る)
struct AnkiChildPart: Codable, Equatable, Sendable {
    var cardId: UUID
    var noteId: UUID
    var childOrder: Int
    var front: String                // HTML
    var back: String                 // HTML(親の答えから選んだところ。太字などは残す)
    var keywords: [AnkiChildKeyword]

    enum CodingKeys: String, CodingKey {
        case front, back, keywords
        case cardId = "card_id"
        case noteId = "note_id"
        case childOrder = "child_order"
    }
}

struct AnkiChildKeyword: Codable, Equatable, Sendable {
    var text: String
    var aliases: [String]
    var match: String
    var required: Bool
}

/// まだサーバーに送っていない「子カードを作る」「下書きを子にする」
struct AnkiChildOp: Codable, Equatable, Identifiable, Sendable {
    enum Kind: String, Codable, Sendable {
        case makeChildren, useDrafts
    }

    let id: UUID
    var kind: Kind
    var at: Date
    var parentCardId: UUID
    var parts: [AnkiChildPart] = []
}
