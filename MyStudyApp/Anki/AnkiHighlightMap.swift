import Foundation

// 答えのハイライト(「言葉」と「その言葉の何回目か」で覚えている)を、答えの文字の中の位置に直す道具。
// ・「今日覚えるカード」の穴の量「ハイライト」で、ハイライトしたところを穴にするのに使う
// ・親カードと子カードで、ハイライトを両方に出すのに使う(子の答えは、たいてい親の答えの一部)
//
// 位置は、空白・改行を除いた文字で比べる。
// (ハイライトは勉強の画面(WebView)の文字で数えていて、改行の入り方が答えの文字と少しちがうため)
// 文字は UTF-16 で数える(WebView の JavaScript と同じ数え方)。画面の部品を使わないので、Mac でテストできる
enum AnkiHighlightMap {
    /// 空白・改行を除いた文字と、それぞれの元の位置(UTF-16)
    struct Squeezed {
        var units: [UInt16] = []
        var origin: [Int] = []
    }

    static func isSpace(_ u: UInt16) -> Bool {
        u == 0x20 || u == 0x09 || u == 0x0A || u == 0x0D || u == 0x3000 || u == 0xA0
    }

    static func squeeze(_ text: String) -> Squeezed {
        var out = Squeezed()
        for (i, u) in text.utf16.enumerated() where !isSpace(u) {
            out.units.append(u)
            out.origin.append(i)
        }
        return out
    }

    /// word が text の中で出てくる位置(前から順に、重ならないように。JavaScript の indexOf をくり返すのと同じ)
    static func positions(of word: [UInt16], in text: [UInt16]) -> [Int] {
        guard !word.isEmpty, word.count <= text.count else { return [] }
        var out: [Int] = []
        var i = 0
        while i + word.count <= text.count {
            if text[i] == word[0] && Array(text[i..<(i + word.count)]) == word {
                out.append(i)
                i += word.count
            } else {
                i += 1
            }
        }
        return out
    }

    /// ハイライトが、答えの文字(text)のどこにあるか(NSRange。UTF-16)。見つからなければ nil
    static func range(of mark: AnkiClozeWord, in text: String) -> NSRange? {
        let s = squeeze(text)
        let w = squeeze(mark.word).units
        let found = positions(of: w, in: s.units)
        guard !w.isEmpty, mark.occurrence >= 0, mark.occurrence < found.count else { return nil }
        let p = found[mark.occurrence]
        let start = s.origin[p]
        let end = s.origin[p + w.count - 1] + 1
        return NSRange(location: start, length: end - start)
    }

    /// source(ある答え)のハイライトを、target(親か子の答え)の中の「言葉の何回目か」に直す。出せなければ nil。
    /// ・子の答えが親の答えの中にあれば、そのずれを使って位置を直す(子の範囲の外のハイライトは出さない)
    /// ・見つからなければ、同じ言葉が相手の答えに1回だけあるときだけ、それにする
    static func map(_ mark: AnkiClozeWord, from source: String, to target: String) -> AnkiClozeWord? {
        let s = squeeze(source).units
        let t = squeeze(target).units
        let w = squeeze(mark.word).units
        guard !w.isEmpty, !s.isEmpty, !t.isEmpty else { return nil }
        let inSource = positions(of: w, in: s)
        guard mark.occurrence >= 0, mark.occurrence < inSource.count else { return nil }
        let p = inSource[mark.occurrence]
        let inTarget = positions(of: w, in: t)

        let targetPos: Int?
        if let o = firstIndex(of: t, in: s) {
            // 相手(子)が、この答え(親)の中にある
            let q = p - o
            targetPos = (q >= 0 && q + w.count <= t.count) ? q : nil
            guard targetPos != nil else { return nil }   // 子の範囲の外
        } else if let o = firstIndex(of: s, in: t) {
            // この答え(子)が、相手(親)の中にある
            targetPos = p + o
        } else {
            targetPos = inTarget.count == 1 ? inTarget[0] : nil
        }
        guard let targetPos, let occurrence = inTarget.firstIndex(of: targetPos) else { return nil }
        return AnkiClozeWord(word: mark.word, occurrence: occurrence)
    }

    /// needle が haystack の中で最初に出てくる位置
    static func firstIndex(of needle: [UInt16], in haystack: [UInt16]) -> Int? {
        guard !needle.isEmpty, needle.count <= haystack.count else { return nil }
        if needle.count == haystack.count { return needle == haystack ? 0 : nil }
        for i in 0...(haystack.count - needle.count) where haystack[i] == needle[0] {
            if Array(haystack[i..<(i + needle.count)]) == needle { return i }
        }
        return nil
    }
}
