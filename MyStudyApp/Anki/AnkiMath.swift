import Foundation

// カードの数式(Anki と同じ書き方)を、きれいな式で見せるための部品。
//
//   ・\( … \)  → 文の中の式(例: \(P = \frac{a}{R}\))
//   ・\[ … \]  → 1 行まるごとの式
//   ・$$ … $$  → 1 行まるごとの式
//
// 式の形にするのは KaTeX(MIT ライセンス)。電波がなくても出るように、アプリの中に入れてある
// (Anki/KaTeX フォルダ。フォントも CSS の中に入っている)。
enum AnkiMath {
    /// 数式の印があるか(無いカードには KaTeX を読みこまない。軽くするため)
    static func contains(_ html: String) -> Bool {
        html.contains(#"\("#) || html.contains(#"\["#) || html.contains("$$")
    }

    /// 式の部分(印もふくむ)を探す
    private static let pattern = try? NSRegularExpression(
        pattern: #"\\\(.*?\\\)|\\\[.*?\\\]|\$\$.*?\$\$"#,
        options: [.dotMatchesLineSeparators])

    /// 式の部分には手をふれずに、それ以外の HTML を transform で書きかえる。
    /// 答え合わせの色(<mark>)が式の途中に入ると、式として読めなくなるため。
    /// 式は、いったん中身の無いタグに置きかえ(色をつける処理はタグを書きかえない)、あとで元に戻す
    static func protecting(_ html: String, _ transform: (String) -> String) -> String {
        guard contains(html), let pattern else { return transform(html) }
        let ns = html as NSString
        let matches = pattern.matches(in: html, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return transform(html) }

        var masked = ""
        var formulas: [(token: String, text: String)] = []
        var last = 0
        for (i, match) in matches.enumerated() {
            masked += ns.substring(with: NSRange(location: last, length: match.range.location - last))
            let token = "<span data-ankimath=\"\(i)\"></span>"
            masked += token
            formulas.append((token, ns.substring(with: match.range)))
            last = match.range.location + match.range.length
        }
        masked += ns.substring(from: last)

        var result = transform(masked)
        for formula in formulas {
            result = result.replacingOccurrences(of: formula.token, with: formula.text)
        }
        return result
    }

    /// ページの <head> に入れる KaTeX(CSS と JavaScript)。読めなければ空(式はそのままの文字で出る)
    static let headHTML: String = {
        guard let css = resource("katex-inline.min", "css"),
              let js = resource("katex.min", "js"),
              let autoRender = resource("katex-auto-render.min", "js")
        else { return "" }
        return "<style>\(css)</style><script>\(js)</script><script>\(autoRender)</script>"
    }()

    /// <body> の最後に入れる、式を描く命令
    static let renderScript = #"""
    <script>
    if (window.renderMathInElement) {
      renderMathInElement(document.body, {
        delimiters: [
          {left: "$$", right: "$$", display: true},
          {left: "\\[", right: "\\]", display: true},
          {left: "\\(", right: "\\)", display: false}
        ],
        throwOnError: false,
        ignoredTags: ["script", "noscript", "style", "textarea", "pre", "code"]
      });
    }
    </script>
    """#

    private static func resource(_ name: String, _ ext: String) -> String? {
        guard let url = Bundle.main.url(forResource: name, withExtension: ext) else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }
}
