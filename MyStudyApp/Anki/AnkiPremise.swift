import Foundation

// カードの表の「前提・条文」(問いを解くための問題文・モデル・条文など)を、
// 「解説」のように小さめの枠で出し、折りたためるようにするための部品(12/23 本人の希望。全科目)。
//
// カードの表(HTML)には、問いのあとに次の形で書いてある:
//   <div>問い</div><details class='zentei' data-kind='条文' open><summary>条文（95条）</summary>…</details>
//
// ・開け閉めは <details>(WebView のもとからの機能)なので、この部品が無い前の版でも、開いた形で読める
// ・開け閉めは種類(data-kind。条文・問題文・前提 など)ごとに、この端末に記憶する。
//   条文を閉じておけば、次のカードの条文も閉じて出る(問題文は開いたまま)
enum AnkiPremise {
    /// 表を、問いと「前提・条文」の枠に分ける(枠が無ければ premise は空)
    static func split(_ html: String) -> (question: String, premise: String) {
        guard contains(html), let pattern else { return (html, "") }
        let ns = html as NSString
        let all = NSRange(location: 0, length: ns.length)
        let premise = pattern.matches(in: html, range: all).map { ns.substring(with: $0.range) }.joined()
        let question = pattern.stringByReplacingMatches(in: html, range: all, withTemplate: "")
        return (question, premise)
    }

    /// 折りたためる枠があるか
    static func contains(_ html: String) -> Bool {
        html.range(of: "<details", options: .caseInsensitive) != nil
    }

    private static let pattern = try? NSRegularExpression(
        pattern: #"<details\b[^>]*\bzentei\b[^>]*>.*?</details>"#,
        options: [.caseInsensitive, .dotMatchesLineSeparators])

    // MARK: 開け閉めの記憶(この端末だけ)

    private static let closedKey = "anki.premise.closedKinds"

    /// 閉じておく種類
    static var closedKinds: [String] {
        UserDefaults.standard.stringArray(forKey: closedKey) ?? []
    }

    static func setClosed(_ closed: Bool, kind: String) {
        var kinds = closedKinds.filter { $0 != kind }
        if closed { kinds.append(kind) }
        UserDefaults.standard.set(kinds, forKey: closedKey)
    }

    // MARK: ページに入れるもの

    static let css = """
    details.zentei { font-size: 0.85em; font-weight: 400; line-height: 1.6; text-align: left;
                     background: rgba(128,128,128,.12); border-radius: 10px; padding: 4px 10px; margin: 10px 0 4px; }
    details.zentei > summary { font-weight: 600; opacity: .65; padding: 4px 0; cursor: pointer;
                               -webkit-user-select: none; user-select: none; -webkit-tap-highlight-color: transparent; }
    """

    static let messageName = "ankiPremise"

    /// 閉じておく種類の枠を閉じて、見出しを押したら、開け閉めをアプリに知らせる JavaScript
    static func script(closed: [String]) -> String {
        // JSONEncoder は / を \/ にするので、</script> が途中に入ることはない
        let list = (try? JSONEncoder().encode(closed)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
        return """
        (function(){ var closed = \(list);
          var h = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.\(messageName);
          document.querySelectorAll('details.zentei').forEach(function(d){
            var s = d.querySelector('summary');
            var kind = d.getAttribute('data-kind') || (s ? s.textContent.trim() : '');
            if (closed.indexOf(kind) >= 0) d.open = false;
            if (s && h) s.addEventListener('click', function(){
              setTimeout(function(){ h.postMessage({kind: kind, closed: !d.open}); }, 0); });
          }); })();
        """
    }
}
