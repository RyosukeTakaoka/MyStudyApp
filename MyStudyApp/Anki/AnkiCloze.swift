import Foundation

// 「今日覚えるカード」の穴の作り方と、カードを WebView で見せるときの 1 ページの作り方。
// (画面の部品を使わないので、Mac でテストできる)

/// カードの HTML を、文字の大きさ・色・ダークモードをそろえた 1 ページにする
enum AnkiHTMLPage {
    /// 文字の大きさ・色・ダークモードをそろえた 1 ページにする。
    /// 数式(\( … \) など)があるときだけ、KaTeX を入れて式の形で見せる。
    /// 前提・条文の枠(AnkiPremise)があるときは、覚えておいた開け閉めにそろえる
    static func page(_ body: String, fontSize: CGFloat? = nil) -> String {
        let hasMath = AnkiMath.contains(body)
        let premiseScript = AnkiPremise.contains(body)
            ? "<script>\(AnkiPremise.script(closed: AnkiPremise.closedKinds))</script>" : ""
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
          mark.mk { background: rgba(175,82,222,.38); color: inherit; border-radius: 3px; }
          .katex { font-size: 1.1em; }
          .katex-display { margin: 0.5em 0; overflow-x: auto; overflow-y: hidden; padding: 2px 0; }
          \(AnkiClozeHTML.css)
          \(AnkiAnswerHighlight.css)
          \(AnkiPremise.css)
        </style>\(hasMath ? AnkiMath.headHTML : "")</head><body><div id="ankiwrap">\(body)</div>\(premiseScript)\(hasMath ? AnkiMath.renderScript : "")<script>\(watchHeightJS)</script></body></html>
        """
    }

    /// 中身の高さを返す JavaScript(縮んだときも小さくなるように、中身の箱の下の端で測る)
    static let measureJS = """
    (function(){ var w = document.getElementById('ankiwrap');
      return w ? Math.ceil(w.getBoundingClientRect().bottom) + 4 : document.documentElement.scrollHeight; })()
    """

    static let heightMessageName = "ankiHeight"

    /// 中身の箱の大きさが変わるたびに(横幅が決まった・数式が形になったなど)、測り直した高さをアプリに知らせる JavaScript
    static let watchHeightJS = """
    (function(){ var w = document.getElementById('ankiwrap');
      var h = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.\(heightMessageName);
      if (!w || !h || !window.ResizeObserver) return;
      new ResizeObserver(function(){ h.postMessage(\(measureJS)); }).observe(w); })();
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
        /// ハイライトからできた穴か
        var isHighlight: Bool { (blank ?? 0) >= AnkiCloze.highlightBase }
        /// ハイライトの穴を作ったハイライト(重なったハイライトはつなげるので、2つ以上のこともある)。
        /// ハイライトの穴の ★ は、言葉ごとではなく、このハイライト(ひとまとまり)につける
        var highlightWords: [AnkiClozeWord] = []
        /// ハイライトの穴の中にある言葉(前の版で言葉ごとにつけた ★ を見つけて、外すときにいっしょに外すため)
        var innerWords: [AnkiClozeWord] = []

        /// この穴に ★ がついているか(ハイライトの穴は、ハイライトか、中の言葉に ★ があれば)
        func isMarked(in marked: Set<AnkiClozeWord>) -> Bool {
            guard blank != nil else { return false }
            if isHighlight { return !markedWords(in: marked).isEmpty }
            return marked.contains(clozeWord)
        }

        /// この穴の ★ のうち、ついているもの(★ を外すときは、これを全部外す)
        func markedWords(in marked: Set<AnkiClozeWord>) -> [AnkiClozeWord] {
            guard blank != nil else { return [] }
            if isHighlight { return (highlightWords + innerWords).filter { marked.contains($0) } }
            return marked.contains(clozeWord) ? [clozeWord] : []
        }

        /// ★ をつけるときに使う印(ハイライトの穴は、最初のハイライト。ふつうの穴は言葉)
        var markWord: AnkiClozeWord? {
            guard blank != nil else { return nil }
            return isHighlight ? highlightWords.first : clozeWord
        }
    }

    /// ハイライトの穴の番号の始まり(言葉の穴の番号とぶつからないように)
    static let highlightBase = 10000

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

    /// 穴の量「ハイライト」: ハイライトしたところ(と ★ の言葉)だけを穴にする。
    /// ハイライトの穴の ★ は、ハイライトと同じ「言葉・何回目か」で anki_cloze_marks に入る(ハイライトひとまとまりに 1 つ)。
    /// ハイライトと ★ の言葉が重なったら、つなげて 1 つの穴にする(その穴はハイライトの穴として、番号は 10000 + 順番)
    static func pieces(_ text: String, highlights: [AnkiClozeWord], marked: Set<AnkiClozeWord> = []) -> [Piece] {
        let ns = text as NSString
        struct Span {
            var start: Int; var end: Int; var isHighlight: Bool; var k: Int; var occurrence: Int
            var highlights: [AnkiClozeWord] = []
        }
        var spans: [Span] = highlights.compactMap { mark in
            AnkiHighlightMap.range(of: mark, in: text).map {
                Span(start: $0.location, end: $0.location + $0.length, isHighlight: true, k: 0, occurrence: 0,
                     highlights: [mark])
            }
        }
        let allWords = words(in: text)
        for found in allWords where marked.contains(AnkiClozeWord(word: found.word, occurrence: found.occurrence)) {
            spans.append(Span(start: found.range.location, end: found.range.location + found.range.length,
                              isHighlight: false, k: found.k, occurrence: found.occurrence))
        }
        spans.sort { ($0.start, $0.end) < ($1.start, $1.end) }
        // 重なっているものをつなげる
        var merged: [Span] = []
        for span in spans {
            if var last = merged.last, span.start < last.end {
                last.end = max(last.end, span.end)
                last.isHighlight = last.isHighlight || span.isHighlight
                last.highlights += span.highlights
                merged[merged.count - 1] = last
            } else {
                merged.append(span)
            }
        }
        var pieces: [Piece] = []
        var cursor = 0
        var highlightCount = 0
        for span in merged {
            if span.start > cursor {
                pieces.append(Piece(text: ns.substring(with: NSRange(location: cursor, length: span.start - cursor)), blank: nil))
            }
            let part = ns.substring(with: NSRange(location: span.start, length: span.end - span.start))
            if span.isHighlight {
                // 穴の中の言葉(一部だけ重なる言葉も入れる)
                let inner = allWords.filter { $0.range.location < span.end && $0.range.location + $0.range.length > span.start }
                    .map { AnkiClozeWord(word: $0.word, occurrence: $0.occurrence) }
                pieces.append(Piece(text: part, blank: highlightBase + highlightCount,
                                    highlightWords: span.highlights, innerWords: inner))
                highlightCount += 1
            } else {
                pieces.append(Piece(text: part, blank: span.k, occurrence: span.occurrence))
            }
            cursor = span.end
        }
        if cursor < ns.length {
            pieces.append(Piece(text: ns.substring(from: cursor), blank: nil))
        }
        return pieces
    }

    /// 数式のあるカードの穴の量「ハイライト」: ハイライトと重なる言葉(と ★ の言葉)の番号
    static func highlightWordBlanks(_ text: String, highlights: [AnkiClozeWord], marked: Set<AnkiClozeWord> = []) -> Set<Int> {
        let ranges = highlights.compactMap { AnkiHighlightMap.range(of: $0, in: text) }
        var out: Set<Int> = []
        for found in words(in: text) {
            let overlaps = ranges.contains { NSIntersectionRange($0, found.range).length > 0 }
            if overlaps || marked.contains(AnkiClozeWord(word: found.word, occurrence: found.occurrence)) {
                out.insert(found.k)
            }
        }
        return out
    }

    /// 穴の候補の言葉(番号 k・何回目か・位置)
    private static func words(in text: String) -> [(k: Int, word: String, occurrence: Int, range: NSRange)] {
        guard let word else { return [] }
        let ns = text as NSString
        var seen: [String: Int] = [:]
        return word.matches(in: text, range: NSRange(location: 0, length: ns.length)).enumerated().map { k, match in
            let w = ns.substring(with: match.range)
            let occurrence = seen[w, default: 0]
            seen[w] = occurrence + 1
            return (k, w, occurrence, match.range)
        }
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

// MARK: - 答えのハイライト(気をつけようと思ったところ)

/// 勉強画面の「正しい答え」で、指でなぞって選んだところに黄色のハイライトをつける。
/// ハイライトは「答えの中の文字」と「その文字の何回目か」で覚える(anki_answer_highlights)。
/// 文字の数え方: 答えの部分(id="ankians" の中)の文字を、数式(KaTeX)の中を除いてつなげたもの。
/// 選ぶときも、ハイライトを描くときも、同じ数え方をする(JavaScript)。
/// 写真(img)は選べないようにして、選ぶ範囲に入らないようにする(文字だけをハイライトする)
enum AnkiAnswerHighlight {
    /// メッセージの名前(選んだところを Swift に知らせる)
    static let messageName = "ankiSelection"

    /// 答えの HTML を包んで、ハイライト用の JavaScript をつける(メモは包まない)
    static func wrap(_ answerHTML: String) -> String {
        "<div id=\"ankians\">" + answerHTML + "</div>" + defineScript
    }

    /// ハイライトを描く JavaScript(今あるハイライトは消して、描き直す)
    static func state(_ marks: [AnkiClozeWord]) -> String {
        let items = marks
            .sorted { ($0.word, $0.occurrence) < ($1.word, $1.occurrence) }
            .map { "[" + jsString($0.word) + "," + String($0.occurrence) + "]" }
        return "ankiHighlight([" + items.joined(separator: ",") + "])"
    }

    /// JavaScript の文字列にする(JSON と同じ書き方)
    static func jsString(_ text: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [text]),
              let json = String(data: data, encoding: .utf8) else { return "\"\"" }
        return String(json.dropFirst().dropLast())
    }

    static let css = """
    #ankians img { -webkit-user-select: none; user-select: none; -webkit-touch-callout: none; pointer-events: none; }
    mark.hl { background: rgba(255, 214, 10, .55); color: inherit; border-radius: 3px; padding: 0 1px; }
    @media (prefers-color-scheme: dark) { mark.hl { background: rgba(255, 214, 10, .38); } }
    mark.ok mark.hl { box-shadow: inset 0 -2px 0 rgba(52,199,89,.9); }
    mark.ng mark.hl { box-shadow: inset 0 -2px 0 rgba(255,59,48,.9); }
    mark.mk mark.hl { box-shadow: inset 0 -2px 0 rgba(175,82,222,.95); }
    """

    private static let defineScript = """
    <script>
    (function() {
      function root() { return document.getElementById('ankians'); }
      // 数える文字(数式の中・script を除く)
      function textNodes() {
        var r = root(); if (!r) return [];
        var w = document.createTreeWalker(r, NodeFilter.SHOW_TEXT, { acceptNode: function(n) {
          var p = n.parentElement;
          return p && p.closest('.katex, script, style') ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT;
        }});
        var list = [], n; while ((n = w.nextNode())) list.push(n); return list;
      }
      function positions(text, word) {
        var out = [], i = 0;
        if (!word) return out;
        while ((i = text.indexOf(word, i)) >= 0) { out.push(i); i += word.length; }
        return out;
      }
      function unwrap() {
        var r = root(); if (!r) return;
        r.querySelectorAll('mark.hl').forEach(function(m) {
          var p = m.parentNode; while (m.firstChild) p.insertBefore(m.firstChild, m); p.removeChild(m); p.normalize();
        });
      }
      function wrapRange(start, end) {
        var nodes = textNodes(), base = 0, parts = [];
        nodes.forEach(function(n) {
          var len = n.data.length, s = Math.max(start, base), e = Math.min(end, base + len);
          if (s < e) parts.push([n, s - base, e - base]);
          base += len;
        });
        parts.forEach(function(p) {
          var range = document.createRange();
          range.setStart(p[0], p[1]); range.setEnd(p[0], p[2]);
          var m = document.createElement('mark'); m.className = 'hl';
          try { range.surroundContents(m); } catch (e) {}
        });
      }
      function apply(marks) {
        unwrap();
        var text = textNodes().map(function(n) { return n.data; }).join('');
        var ranges = [];
        marks.forEach(function(m) {
          var pos = positions(text, m[0])[m[1]];
          if (pos !== undefined) ranges.push([pos, pos + m[0].length]);
        });
        // 後ろから包む(前の位置がずれないように)
        ranges.sort(function(a, b) { return b[0] - a[0]; }).forEach(function(r) { wrapRange(r[0], r[1]); });
      }
      // ハイライトは数式を描いたあとに(数式の文字を分けないように)
      window.ankiHighlight = function(marks) {
        function run() {
          apply(marks);
          // ハイライトをつけたら、選んでいたところは外す
          var s = window.getSelection(); if (s) s.removeAllRanges();
        }
        if (document.readyState === 'loading') {
          document.addEventListener('DOMContentLoaded', run);
        } else { run(); }
      };
      // 今選んでいるところ → {word, occurrence}(答えの外・空なら null)
      window.ankiSelectionInfo = function() {
        var sel = window.getSelection();
        if (!sel || sel.isCollapsed || sel.rangeCount === 0) return null;
        var range = sel.getRangeAt(0), nodes = textNodes(), base = 0, start = -1, end = -1;
        // 選んだところの端が写真(img)のそばにあると、端が「文字」ではなく「入れ物」になる。
        // そのときも文字の位置を正しく数えるように、文字ごとに「選んだところの前か・中か・後か」を比べる
        nodes.forEach(function(n) {
          var len = n.data.length, s, e;
          if (n === range.startContainer) { s = range.startOffset; }
          else { s = range.comparePoint(n, len) < 0 ? len : 0; }
          if (n === range.endContainer) { e = range.endOffset; }
          else { e = range.comparePoint(n, 0) > 0 ? 0 : len; }
          if (s < e) { if (start < 0) start = base + s; end = base + e; }
          base += len;
        });
        if (start < 0 || end <= start) return null;
        var text = nodes.map(function(n) { return n.data; }).join('');
        while (start < end && /\\s/.test(text[start])) start++;
        while (end > start && /\\s/.test(text[end - 1])) end--;
        var word = text.slice(start, end);
        if (!word || word.length > 500) return null;
        var occurrence = positions(text, word).filter(function(p) { return p < start; }).length;
        return { word: word, occurrence: occurrence };
      };
      var timer = null;
      document.addEventListener('selectionchange', function() {
        clearTimeout(timer);
        timer = setTimeout(function() {
          var h = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.\(messageName);
          if (h) h.postMessage(window.ankiSelectionInfo() || {});
        }, 150);
      });
    })();
    </script>
    """
}
