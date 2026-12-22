import Foundation

// 打った答えと正しい答えを、1文字ずつ比べる(Anki の「入力して答える」と同じ考え方)。
//
// ・同じ文字が 2 文字以上つづいて同じ順番で出てくるところを「合っている」とする
// ・打った答えの側: 合っている = 緑、正しい答えに無い文字 = 赤
// ・正しい答えの側: 打てていた = 緑、抜けていた = 赤
// ・全角半角・カタカナひらがな・空白・句読点のちがいは気にしない(AnkiJudge.normalize と同じ)
enum AnkiDiff {
    enum Kind: Equatable, Sendable {
        /// 合っている
        case good
        /// 打った答えにだけある(まちがい・よけいな文字)
        case bad
        /// 正しい答えにあるのに、打てていない
        case missing
        /// 空白・句読点など、比べない文字
        case plain
        /// よくある間違い(AnkiMistakes)。打った答えではまちがいの言葉、正しい答えではいつも抜ける言葉
        case mistake
    }

    struct Segment: Equatable, Sendable {
        var text: String
        var kind: Kind
    }

    /// 比べる単位(1文字。HTML の &amp; などは1文字として数える)
    struct Unit: Equatable {
        var text: String
        /// 比べるときの形。nil なら比べない文字(空白・句読点)
        var key: String?
    }

    static func units(_ text: String) -> [Unit] {
        text.map { Unit(text: String($0), key: key(String($0))) }
    }

    static func key(_ text: String) -> String? {
        let n = AnkiJudge.normalize(text)
        return n.isEmpty ? nil : n
    }

    // MARK: - ふつうの文どうし

    /// 打った答えと正しい答え(ふつうの文)を比べる
    static func compare(typed: String, expected: String) -> (typed: [Segment], expected: [Segment]) {
        let a = units(typed), b = units(expected)
        let (goodA, goodB) = match(a.map(\.key), b.map(\.key))
        return (segments(a, good: goodA, otherwise: .bad), segments(b, good: goodB, otherwise: .missing))
    }

    // MARK: - 正しい答えが HTML のとき

    /// 正しい答え(HTML)の文字に印をつける(打てていた = mark.ok、抜けていた = mark.ng)。タグの中は書きかえない。
    /// mistakes = いつも抜けて、また抜けた言葉(mark.mk。紫)
    static func markHTML(_ html: String, typed: String, mistakes: [String] = []) -> String {
        // HTML を「タグ」と「文字」に分ける
        var tokens: [(isTag: Bool, units: [Unit], raw: String)] = []
        var rest = Substring(html)
        while !rest.isEmpty {
            if rest.first == "<" {
                let close = rest.firstIndex(of: ">").map { rest.index(after: $0) } ?? rest.endIndex
                tokens.append((true, [], String(rest[..<close])))
                rest = rest[close...]
            } else {
                let end = rest.firstIndex(of: "<") ?? rest.endIndex
                tokens.append((false, htmlUnits(rest[..<end]), ""))
                rest = rest[end...]
            }
        }
        let all = tokens.flatMap(\.units)
        // いつも抜ける言葉(紫)のところは、くらべる前に除いておく
        // (残すと、「利害関係者の利害対立」の前の「利害」と合ってしまい、書けている後ろの「利害」が赤くなる)
        let missed = AnkiMistakes.flags(all.map(\.key), phrases: mistakes)
        let (_, goodB) = match(units(typed).map(\.key), all.indices.map { missed[$0] ? nil : all[$0].key })
        let kinds = fillPlain(all.indices.map { i in
            missed[i] ? .mistake : (all[i].key == nil ? .plain : (goodB[i] ? .good : .missing))
        })

        var out = ""
        var index = 0
        for token in tokens {
            if token.isTag {
                out += token.raw
                continue
            }
            var run = "", runKind: Kind = .plain
            func flush() {
                guard !run.isEmpty else { return }
                switch runKind {
                case .good: out += "<mark class=\"ok\">\(run)</mark>"
                case .missing, .bad: out += "<mark class=\"ng\">\(run)</mark>"
                case .mistake: out += "<mark class=\"mk\">\(run)</mark>"
                case .plain: out += run
                }
                run = ""
            }
            for unit in token.units {
                let kind = kinds[index]
                index += 1
                if kind != runKind { flush(); runKind = kind }
                run += unit.text
            }
            flush()
        }
        return out
    }

    /// HTML の文字の部分を、1文字ずつに分ける(&amp; &nbsp; &#12354; などは1文字)
    static func htmlUnits(_ text: Substring) -> [Unit] {
        var result: [Unit] = []
        var rest = text
        while let c = rest.first {
            if c == "&", let semi = rest.prefix(10).firstIndex(of: ";"),
               rest[rest.index(after: rest.startIndex)..<semi].allSatisfy({ $0 == "#" || ($0.isASCII && ($0.isLetter || $0.isNumber)) }) {
                let entity = String(rest[...semi])
                result.append(Unit(text: entity, key: key(decode(entity))))
                rest = rest[rest.index(after: semi)...]
            } else {
                result.append(Unit(text: String(c), key: key(String(c))))
                rest = rest.dropFirst()
            }
        }
        return result
    }

    static func decode(_ entity: String) -> String {
        let named = ["&nbsp;": " ", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'", "&amp;": "&"]
        if let v = named[entity] { return v }
        let body = entity.dropFirst(2).dropLast()
        if entity.hasPrefix("&#x") || entity.hasPrefix("&#X"),
           let n = UInt32(body.dropFirst(), radix: 16), let s = Unicode.Scalar(n) {
            return String(Character(s))
        }
        if entity.hasPrefix("&#"), let n = UInt32(body), let s = Unicode.Scalar(n) {
            return String(Character(s))
        }
        return " "
    }

    // MARK: - 比べ方

    /// 2つの文字の並びで、合っている文字に true を付ける。
    /// いちばん長く同じところを見つけ、その左と右で、またいちばん長く同じところを探す(Python の difflib と同じ考え方)。
    /// 1文字だけ同じところは、たまたまなので数えない(どちらかがとても短いときは数える)
    static func match(_ a: [String?], _ b: [String?]) -> ([Bool], [Bool]) {
        let ia = a.indices.filter { a[$0] != nil }, ib = b.indices.filter { b[$0] != nil }
        let ka = ia.map { a[$0]! }, kb = ib.map { b[$0]! }
        var goodA = [Bool](repeating: false, count: a.count)
        var goodB = [Bool](repeating: false, count: b.count)
        let minLength = min(ka.count, kb.count) <= 2 ? 1 : 2

        func longest(_ alo: Int, _ ahi: Int, _ blo: Int, _ bhi: Int) -> (i: Int, j: Int, k: Int) {
            var best = (i: alo, j: blo, k: 0)
            guard alo < ahi, blo < bhi else { return best }
            var previous = [Int](repeating: 0, count: bhi - blo + 1)
            for i in alo..<ahi {
                var current = [Int](repeating: 0, count: bhi - blo + 1)
                for j in blo..<bhi where ka[i] == kb[j] {
                    let k = previous[j - blo] + 1
                    current[j - blo + 1] = k
                    if k > best.k { best = (i - k + 1, j - k + 1, k) }
                }
                previous = current
            }
            return best
        }

        // 再帰ではなく、やることの山で順番に調べる(長い答えでもあふれない)
        var stack = [(0, ka.count, 0, kb.count)]
        while let range = stack.popLast() {
            let (alo, ahi, blo, bhi) = range
            let m = longest(alo, ahi, blo, bhi)
            guard m.k >= minLength else { continue }
            for d in 0..<m.k {
                goodA[ia[m.i + d]] = true
                goodB[ib[m.j + d]] = true
            }
            stack.append((alo, m.i, blo, m.j))
            stack.append((m.i + m.k, ahi, m.j + m.k, bhi))
        }
        return (goodA, goodB)
    }

    /// 空白・句読点は、前後が同じ色ならその色にそろえる(「助長し、又は」の「、」だけ白くならないように)
    static func fillPlain(_ kinds: [Kind]) -> [Kind] {
        var result = kinds
        var i = 0
        while i < result.count {
            guard result[i] == .plain else { i += 1; continue }
            var j = i
            while j < result.count, result[j] == .plain { j += 1 }
            if i > 0, j < result.count, result[i - 1] == result[j] {
                for k in i..<j { result[k] = result[j] }
            }
            i = j
        }
        return result
    }

    private static func segments(_ units: [Unit], good: [Bool], otherwise: Kind) -> [Segment] {
        let kinds = fillPlain(units.indices.map { i in units[i].key == nil ? .plain : (good[i] ? .good : otherwise) })
        var result: [Segment] = []
        for (unit, kind) in zip(units, kinds) {
            if let last = result.last, last.kind == kind {
                result[result.count - 1].text += unit.text
            } else {
                result.append(Segment(text: unit.text, kind: kind))
            }
        }
        return result
    }
}
