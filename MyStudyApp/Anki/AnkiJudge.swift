import Foundation

/// キーワード 1 つの判定結果(anki_reviews.keyword_results に、この形の配列で入れる)
struct AnkiKeywordResult: Codable, Equatable, Identifiable, Sendable {
    var keyword: String
    var found: Bool
    /// どうやって見つけたか: exact(字がそのまま)/ normalized(全角半角・カタカナひらがなをそろえて)/
    /// spelling(書き方だけのちがい。「関連付けて」と「関連づけて」など)/ alias(言いかえ)/ reading(読みがな)/
    /// ai(端末の AI)/ none(見つからない)
    var method: String
    var evidence: String?
    var required: Bool

    var id: String { keyword }
}

// 打ちこんだ答えに、キーワードが入っているかを調べる(入力式の自動判定)。
// 端末の中だけで計算するので、電波がなくても使えます(AI の判定だけは iOS 26 の端末の AI を使う)。
enum AnkiJudge {
    /// 比べるためにならした文字: 全角半角をそろえ、小文字にし、空白と句読点を消し、カタカナをひらがなにする
    /// (データベースの anki_norm と同じ考え方)
    static func normalize(_ text: String) -> String {
        let folded = text.precomposedStringWithCompatibilityMapping.lowercased()
        var out = String.UnicodeScalarView()
        for scalar in folded.unicodeScalars {
            if CharacterSet.whitespacesAndNewlines.contains(scalar) || CharacterSet.punctuationCharacters.contains(scalar) {
                continue
            }
            // カタカナ(ァ〜ヶ)→ ひらがな
            if (0x30A1...0x30F6).contains(scalar.value), let hira = Unicode.Scalar(scalar.value - 0x60) {
                out.append(hira)
            } else {
                out.append(scalar)
            }
        }
        return String(out)
    }

    /// キーワードを 1 つずつ調べる。reading は「漢字 → ひらがな」にする道具(iPhone だけ。無ければ読みでは探さない)
    static func judge(typed: String, keywords: [AnkiKeyword],
                      reading: ((String) -> String?)? = nil) -> [AnkiKeywordResult] {
        let typedNorm = normalize(typed)
        let typedSpelling = AnkiSpelling.unify(typedNorm)
        let typedReading = reading.flatMap { r in r(typed).map(normalize) }
        return keywords.sorted { $0.sortOrder < $1.sortOrder }.map { k in
            func result(_ method: String, _ evidence: String?) -> AnkiKeywordResult {
                AnkiKeywordResult(keyword: k.text, found: method != "none", method: method, evidence: evidence, required: k.required)
            }
            if !k.text.isEmpty, typed.contains(k.text) { return result("exact", k.text) }
            let norm = normalize(k.text)
            if !norm.isEmpty, typedNorm.contains(norm) { return result("normalized", k.text) }
            if k.match == "exact" { return result("none", nil) }
            let spelling = AnkiSpelling.unify(norm)
            if !spelling.isEmpty, typedSpelling.contains(spelling) { return result("spelling", k.text) }
            if let alias = k.aliases.first(where: { a in
                let n = normalize(a)
                return !n.isEmpty && (typedNorm.contains(n) || typedSpelling.contains(AnkiSpelling.unify(n)))
            }) {
                return result("alias", alias)
            }
            if let typedReading, let r = reading?(k.text).map(normalize), !r.isEmpty, typedReading.contains(r) {
                return result("reading", r)
            }
            return result("none", nil)
        }
    }

    /// 端末の AI に聞いてもよいくらい近いか。
    /// キーワードの漢字・カタカナ・英数字のうち、半分以上が、打った答えに同じ順番で入っているときだけ true。
    /// (AI は甘いので、ほとんど書けていない答えを「言いかえ」と判定しないように、先にここでしぼる)
    static let aiMinimumRatio = 0.5

    static func closeEnoughForAI(typed: String, keyword: String) -> Bool {
        var k = contentChars(keyword), t = contentChars(typed)
        if k.count < 2 {
            // ひらがなだけのキーワードなどは、全部の文字で比べる(少しきびしめ)
            k = Array(normalize(keyword)); t = Array(normalize(typed))
            guard !k.isEmpty else { return false }
            return Double(lcsLength(k, t)) / Double(k.count) >= 0.6
        }
        return Double(lcsLength(k, t)) / Double(k.count) >= aiMinimumRatio
    }

    /// 意味をもつ文字(漢字・カタカナ・英数字)だけを取り出す。ひらがな・空白・句読点は入れない
    static func contentChars(_ text: String) -> [Character] {
        let folded = text.precomposedStringWithCompatibilityMapping.lowercased()
        return folded.unicodeScalars.compactMap { scalar -> Character? in
            if (0x3040...0x309F).contains(scalar.value) { return nil }   // ひらがな
            if (0x30A1...0x30FA).contains(scalar.value) || scalar.properties.isAlphabetic || scalar.properties.numericType != nil {
                return Character(scalar)
            }
            return nil
        }
    }

    /// 同じ順番で出てくる文字の数(とびとびでもよい)
    static func lcsLength(_ a: [Character], _ b: [Character]) -> Int {
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        var previous = [Int](repeating: 0, count: b.count + 1)
        for x in a {
            var current = [Int](repeating: 0, count: b.count + 1)
            for (j, y) in b.enumerated() {
                current[j + 1] = x == y ? previous[j] + 1 : max(previous[j + 1], current[j])
            }
            previous = current
        }
        return previous[b.count]
    }

    /// 自動でつける評価。キーワードが無いカードは nil(自分でボタンを選ぶ)。
    /// 必須のキーワードが 1 つでも抜けたら「もう一度」(1)、全部あれば「正解」(3)。
    /// slowMs を渡したときだけ、それより時間がかかったら「難しい」(2)をすすめる(初期設定では使わない)
    static func autoRating(_ results: [AnkiKeywordResult], elapsedMs: Int? = nil, slowMs: Int? = nil) -> Int? {
        guard !results.isEmpty else { return nil }
        if results.contains(where: { $0.required && !$0.found }) { return 1 }
        if let elapsedMs, let slowMs, slowMs > 0, elapsedMs > slowMs { return 2 }
        return 3
    }
}

/// 打ちこみ方の記録(音声入力・貼り付けで一度にたくさん入ったか、など)
struct AnkiTypingStats: Equatable, Sendable {
    /// 一度にこれ以上の文字が入ったら「まとめて入った」と数える
    static let chunkThreshold = 8

    var insertEvents = 0
    var largestInsert = 0
    var typedChars = 0
    var deletedChars = 0
    var firstInputAt: Date?

    /// 文字が old から new に変わったときに呼ぶ
    mutating func record(old: String, new: String, at date: Date) {
        let (inserted, deleted) = AnkiTypingStats.diff(old: old, new: new)
        if inserted > 0 || deleted > 0, firstInputAt == nil { firstInputAt = date }
        typedChars += inserted
        deletedChars += deleted
        if inserted >= AnkiTypingStats.chunkThreshold { insertEvents += 1 }
        largestInsert = max(largestInsert, inserted)
    }

    /// 前と後ろの同じ部分をのぞいて、入った文字数と消えた文字数を出す
    static func diff(old: String, new: String) -> (inserted: Int, deleted: Int) {
        let a = Array(old), b = Array(new)
        var start = 0
        while start < a.count, start < b.count, a[start] == b[start] { start += 1 }
        var endA = a.count, endB = b.count
        while endA > start, endB > start, a[endA - 1] == b[endB - 1] { endA -= 1; endB -= 1 }
        return (endB - start, endA - start)
    }
}

/// カードの HTML を、ふつうの文にする(データベースの anki_plain と同じ考え方)
enum AnkiHTML {
    /// 裏に書いてあるメモの目印(📝・【間違いメモ】)。12/30 から、メモは「解説」に書く。ここは前の書き方で残っているもの用
    static let memoMarks = ["📝", "【間違いメモ】"]

    /// 裏を「答え」と「メモ」に分ける。メモは、線(<hr>)のあとに目印をつけて書いた部分(答練でまちがえた記録など)。
    /// メモは採点(色・AI)に使わず、答えにも出さない(「解説」の枠に出す)
    static func splitMemo(_ html: String) -> (answer: String, memo: String) {
        var searchStart = html.startIndex
        while let hr = html.range(of: "<hr", options: .caseInsensitive, range: searchStart..<html.endIndex) {
            let rest = html[hr.lowerBound...]
            if memoMarks.contains(where: { rest.contains($0) }) {
                return (String(html[..<hr.lowerBound]), String(html[hr.lowerBound...]))
            }
            searchStart = hr.upperBound
        }
        return (html, "")
    }

    /// 裏に残っているメモを、「解説」の枠に出す形にする(先頭の線は外す)。メモが無ければ空
    static func memoForExplanation(_ back: String) -> String {
        let memo = splitMemo(back).memo
            .replacingOccurrences(of: "^<hr[^>]*>", with: "", options: [.regularExpression, .caseInsensitive])
        return memo.isEmpty ? "" : "<div style=\"margin:0 0 1em\">\(memo)</div>"
    }

    static func plain(_ html: String) -> String {
        var s = html
        for tag in ["<br>", "<br/>", "<br />", "</div>", "</p>", "</li>", "<hr>", "</summary>", "</details>"] {
            s = s.replacingOccurrences(of: tag, with: "\n", options: .caseInsensitive)
        }
        s = s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        let entities = ["&nbsp;": " ", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'", "&amp;": "&"]
        for (k, v) in entities { s = s.replacingOccurrences(of: k, with: v) }
        return s.split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .joined(separator: "\n")
            .replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// 裏の答え(HTML)の中のキーワードに色をつける(あった = 緑、抜けた = 赤)。タグの中は書きかえない
enum AnkiHighlight {
    static func html(_ html: String, found: [String], missing: [String]) -> String {
        let marks = (found.map { ($0, "ok") } + missing.map { ($0, "ng") })
            .filter { !$0.0.isEmpty }
            .sorted { $0.0.count > $1.0.count }          // 長い言葉から(短い言葉が長い言葉の一部のとき用)
        guard !marks.isEmpty else { return html }
        var out = ""
        var rest = Substring(html)
        while !rest.isEmpty {
            if let open = rest.firstIndex(of: "<") {
                out += mark(String(rest[..<open]), marks)
                let close = rest[open...].firstIndex(of: ">").map { rest.index(after: $0) } ?? rest.endIndex
                out += rest[open..<close]
                rest = rest[close...]
            } else {
                out += mark(String(rest), marks)
                rest = ""
            }
        }
        return out
    }

    private static func mark(_ text: String, _ marks: [(String, String)]) -> String {
        guard !text.isEmpty else { return text }
        // 一度つけた印の中を、もう一度さわらないように、目印に置きかえてから戻す
        var result = text
        var placeholders: [(String, String)] = []
        for (i, (word, cls)) in marks.enumerated() where result.contains(word) {
            let token = "\u{E000}\(i)\u{E001}"
            result = result.replacingOccurrences(of: word, with: token)
            placeholders.append((token, "<mark class=\"\(cls)\">\(word)</mark>"))
        }
        for (token, replacement) in placeholders {
            result = result.replacingOccurrences(of: token, with: replacement)
        }
        return result
    }
}
