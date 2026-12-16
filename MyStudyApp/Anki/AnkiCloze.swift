import Foundation

// 「今日覚えるカード」の穴の作り方と、カードを WebView で見せるときの 1 ページの作り方。
// (画面の部品を使わないので、Mac でテストできる)

/// カードの HTML を、文字の大きさ・色・ダークモードをそろえた 1 ページにする
enum AnkiHTMLPage {
    /// 文字の大きさ・色・ダークモードをそろえた 1 ページにする。
    /// 数式(\( … \) など)があるときだけ、KaTeX を入れて式の形で見せる
    static func page(_ body: String, fontSize: CGFloat? = nil) -> String {
        let hasMath = AnkiMath.contains(body)
        let size = Int((fontSize ?? 18).rounded())
        return """
        <!doctype html><html><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1">
        <style>
          :root { color-scheme: light dark; --accent: #2F6BA8; }
          body { font: -apple-system-body; font-size: \(size)px; line-height: 1.6; margin: 0; padding: 4px 2px;
                 color: #1c1c1e; background: transparent; word-break: break-word; }
          @media (prefers-color-scheme: dark) { :root { --accent: #6FB0F0; } body { color: #f2f2f7; } }
          #ankiwrap { display: flow-root; }
          ol, ul { padding-left: 1.4em; margin: 0.3em 0; }
          hr { border: none; border-top: 1px solid rgba(128,128,128,.4); margin: 0.8em 0; }
          img { max-width: 100%; height: auto; }
          table { display: block; width: fit-content; max-width: 100%; overflow-x: auto;
                  border-collapse: collapse; margin: 0.5em auto; }
          td, th { border: 1px solid rgba(128,128,128,.6); padding: 3px 10px; text-align: center; }
          mark.ok { background: rgba(52,199,89,.28); color: inherit; border-radius: 3px; }
          mark.ng { background: rgba(255,59,48,.28); color: inherit; border-radius: 3px; }
          .katex { font-size: 1.1em; }
          .katex-display { margin: 0.5em 0; overflow-x: auto; overflow-y: hidden; padding: 2px 0; }
          \(AnkiClozeHTML.css)
        </style>\(hasMath ? AnkiMath.headHTML : "")</head><body><div id="ankiwrap">\(body)</div>\(hasMath ? AnkiMath.renderScript : "")</body></html>
        """
    }

    /// 中身の高さを返す JavaScript(縮んだときも小さくなるように、中身の箱の下の端で測る)
    static let measureJS = """
    (function(){ var w = document.getElementById('ankiwrap');
      return w ? Math.ceil(w.getBoundingClientRect().bottom) + 4 : document.documentElement.scrollHeight; })()
    """
}

// MARK: - 穴の作り方

/// 漢字・カタカナ(と数字)が 2 字以上続くところを「言葉」とみて、穴にする。
/// 数式(\( … \) など)は、まるごと 1 つの言葉として扱う(式の途中には穴を作らない。式そのものを穴にできる)
enum AnkiCloze {
    struct Piece {
        let text: String
        /// 穴の番号(穴でなければ nil)
        let blank: Int?
        /// その言葉が、裏の答えの中で何回目か(★ を覚えておくのに使う。穴でなければ 0)
        var occurrence = 0

        var clozeWord: AnkiClozeWord { AnkiClozeWord(word: text, occurrence: occurrence) }
        /// 数式 1 つの穴か
        var isMath: Bool { blank != nil && AnkiMath.isFormula(text) }
        /// ★ のボタンに出す文字(式は短く読みやすくする)
        var label: String { isMath ? AnkiMath.short(text) : text }
    }

    private static let word = try? NSRegularExpression(
        pattern: #"\\\(.*?\\\)|\\\[.*?\\\]|\$\$.*?\$\$|[\p{Han}\p{Katakana}ー々ヶ0-9０-９]{2,}"#,
        options: [.dotMatchesLineSeparators])

    /// amount: 1 = 3 つに 1 つ、2 = 2 つに 1 つ、3 = 全部。
    /// marked(★ をつけた言葉)は、穴の量にかかわらず必ず穴にする
    static func pieces(_ text: String, amount: Int, marked: Set<AnkiClozeWord> = []) -> [Piece] {
        guard let word else { return [Piece(text: text, blank: nil)] }
        let ns = text as NSString
        let matches = word.matches(in: text, range: NSRange(location: 0, length: ns.length))
        let step = amount >= 3 ? 1 : (amount == 2 ? 2 : 3)
        var pieces: [Piece] = []
        var cursor = 0
        var seen: [String: Int] = [:]
        for (k, match) in matches.enumerated() {
            let r = match.range
            let w = ns.substring(with: r)
            let occurrence = seen[w, default: 0]
            seen[w] = occurrence + 1
            guard k % step == 0 || marked.contains(AnkiClozeWord(word: w, occurrence: occurrence)) else { continue }
            if r.location > cursor {
                pieces.append(Piece(text: ns.substring(with: NSRange(location: cursor, length: r.location - cursor)), blank: nil))
            }
            pieces.append(Piece(text: w, blank: k, occurrence: occurrence))
            cursor = r.location + r.length
        }
        if cursor < ns.length {
            pieces.append(Piece(text: ns.substring(from: cursor), blank: nil))
        }
        return pieces
    }
}

// MARK: - 数式のあるカードの裏(WebView で KaTeX を使って見せる)

/// 裏の答え(文字)を、穴の候補ごとに <a> で包んだ HTML にする。
/// どれを穴にするか・開けるか・★ は、あとから JavaScript(state)で決める。
/// そのため、穴を押しても・★ をつけても・穴の量を変えても、ページは読みこみ直さない
enum AnkiClozeHTML {
    static let scheme = "ankicloze"

    /// pieces は amount: 3(全部の言葉が候補)で作ったもの
    static func body(cardId: UUID, pieces: [AnkiCloze.Piece]) -> String {
        var out = "<div class=\"czbody\">"
        for piece in pieces {
            guard let n = piece.blank else {
                out += escape(piece.text)
                continue
            }
            let hole = piece.isMath ? "＿＿＿＿" : String(repeating: "＿", count: max(piece.text.count, 2))
            out += "<a class=\"cz\" id=\"cz\(n)\" href=\"\(scheme)://\(cardId.uuidString)/\(n)\">"
                + "<span class=\"c\">\(hole)</span><span class=\"o\">\(escape(piece.text))</span></a>"
        }
        return out + "</div>" + defineScript
    }

    /// 見た目を決める JavaScript。full = 全文(穴なし。★ の言葉だけ印)
    static func state(full: Bool, blanks: Set<Int>, open: Set<Int>, marked: Set<Int>) -> String {
        func list(_ set: Set<Int>) -> String { "[" + set.sorted().map(String.init).joined(separator: ",") + "]" }
        return "czApply(\(full),\(list(blanks)),\(list(open)),\(list(marked)))"
    }

    /// 文字を HTML に(式もこのまま。KaTeX が文字から式を探して描く)
    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "\n", with: "<br>")
    }

    private static let defineScript = """
    <script>
    window.czApply = function(full, blanks, open, marked) {
      var b = new Set(blanks), o = new Set(open), m = new Set(marked);
      document.body.classList.toggle('czfull', full);
      document.querySelectorAll('a.cz').forEach(function(a) {
        var n = +a.id.slice(2);
        a.classList.toggle('blank', !full && b.has(n));
        a.classList.toggle('open', o.has(n));
        a.classList.toggle('mk', m.has(n));
      });
    };
    </script>
    """

    /// 色は「今日覚えるカード」の文字の穴と同じ(閉じた穴 = アクセント色、開けた穴 = 黄色、★ = オレンジ)
    static let css = """
    .czbody { line-height: 1.75; }
    a.cz { color: inherit; text-decoration: none; -webkit-tap-highlight-color: transparent; -webkit-touch-callout: none;
           pointer-events: none; }
    a.cz .c { display: none; }
    a.cz.blank { pointer-events: auto; font-weight: 600; border-radius: 4px; padding: 0 1px; }
    a.cz.blank:not(.open) .c { display: inline; }
    a.cz.blank:not(.open) .o { display: none; }
    a.cz.blank:not(.open) { color: var(--accent); background: rgba(47,107,168,.14); }
    a.cz.blank.open { background: rgba(255,204,0,.35); }
    a.cz.blank.mk:not(.open) { color: #ff9500; background: rgba(255,149,0,.18); }
    a.cz.blank.mk.open { background: rgba(255,149,0,.35); }
    a.cz.mk::before { content: "★"; }
    body.czfull a.cz.mk { background: rgba(255,149,0,.25); font-weight: 600; border-radius: 4px; }
    """
}
