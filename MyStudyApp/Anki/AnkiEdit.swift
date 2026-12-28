import Foundation

// 本人がアプリの中で、カードの「問題文(表)」と「よくある間違い」を直すときの、データの形と決まり(12/28 本人の希望)。
// 画面は AnkiFrontEditorView(問題文)と AnkiMistakeEditorView(よくある間違い)。
//
// ・直すとすぐ端末のデータが変わり、裏でサーバーに送る(電波がなければ、あとで送る)
// ・問題文を直しても、裏・解説・キーワード・覚え具合・出る日は変わらない
// ・親カードと子カードは、問題文を別々に持っている(片方を直しても、もう片方は変わらない)

/// 問題文(表)を直した 1 回分(anki_app_edit_fronts に送る形)
struct AnkiFrontEdit: Codable, Equatable, Sendable {
    var noteId: UUID
    /// 直したあとの表(HTML 全部。条文などの枠もふくむ)
    var front: String
    var at: Date

    enum CodingKeys: String, CodingKey {
        case front, at
        case noteId = "note_id"
    }

    /// 直した表を、ノートにのせる(消えたノートの分はとばす)
    static func apply(_ edits: [AnkiFrontEdit], to notes: inout [AnkiNote]) {
        for edit in edits {
            guard let i = notes.firstIndex(where: { $0.id == edit.noteId }) else { continue }
            notes[i].fields["Front"] = edit.front
        }
    }
}

/// 「よくある間違い」を足す・直す・消す 1 回分(anki_app_set_mistakes に送る形)
struct AnkiMistakeChange: Codable, Equatable, Sendable {
    var mistake: AnkiMistake
    /// false = 消す
    var on: Bool
    var at: Date

    enum CodingKeys: String, CodingKey {
        case on, at, id, kind, text, aliases, correct, note
        case cardId = "card_id"
        case sortOrder = "sort_order"
    }

    init(mistake: AnkiMistake, on: Bool, at: Date) {
        self.mistake = mistake
        self.on = on
        self.at = at
    }

    // サーバーの関数が読みやすいように、間違いの中身と on を同じところにならべる
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        on = try c.decode(Bool.self, forKey: .on)
        at = try c.decode(Date.self, forKey: .at)
        mistake = try AnkiMistake(from: decoder)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(on, forKey: .on)
        try c.encode(at, forKey: .at)
        try c.encode(mistake.id, forKey: .id)
        try c.encode(mistake.cardId, forKey: .cardId)
        try c.encode(mistake.kind, forKey: .kind)
        try c.encode(mistake.text, forKey: .text)
        try c.encode(mistake.aliases, forKey: .aliases)
        try c.encodeIfPresent(mistake.correct, forKey: .correct)
        try c.encodeIfPresent(mistake.note, forKey: .note)
        try c.encode(mistake.sortOrder, forKey: .sortOrder)
    }

    /// 足した・直した・消した分を、読んだ「よくある間違い」の上にのせる
    static func apply(_ changes: [AnkiMistakeChange], to mistakes: inout [AnkiMistake]) {
        for change in changes {
            let i = mistakes.firstIndex { $0.id == change.mistake.id }
            switch (change.on, i) {
            case (true, let i?): mistakes[i] = change.mistake
            case (true, nil): mistakes.append(change.mistake)
            case (false, let i?): mistakes.remove(at: i)
            case (false, nil): break
            }
        }
    }
}

/// 「よくある間違い」の入力欄の中身と、入れてよいかの決まり
struct AnkiMistakeDraft: Equatable, Sendable {
    enum Kind: String, CaseIterable, Identifiable, Sendable {
        /// 言いまちがえる(まちがいの言葉 → 正しい言葉)
        case wrong
        /// いつも抜ける
        case missing
        var id: String { rawValue }
        var title: String { self == .wrong ? "言いまちがえる" : "いつも抜ける" }
    }

    /// 直しているもの(新しく足すなら nil)
    var editing: AnkiMistake?
    var kind: Kind = .wrong
    /// 自分がまちがえた言葉(言いまちがえるときだけ)
    var wrong = ""
    /// 正しい言葉(抜けるときは、抜ける言葉)
    var correct = ""

    static let maxLength = 200

    init(correct: String = "") { self.correct = Self.clean(correct) }

    init(editing mistake: AnkiMistake) {
        editing = mistake
        kind = Kind(rawValue: mistake.kind) ?? .wrong
        wrong = kind == .wrong ? mistake.text : ""
        correct = kind == .wrong ? mistake.correct ?? "" : mistake.text
    }

    /// 改行・前後の空白をのぞく(答えをなぞって入れたとき、改行が入ることがあるため)
    static func clean(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.joined()
    }

    /// まだ入れられない理由(入れてよければ nil)。answer = 正しい答え(ふつうの文)
    func problem(answer: String) -> String? {
        let w = AnkiJudge.normalize(wrong), c = AnkiJudge.normalize(correct)
        if kind == .wrong, w.isEmpty { return "まちがえた言葉を入れてください" }
        if c.isEmpty { return kind == .wrong ? "正しい言葉を入れてください" : "抜ける言葉を入れてください" }
        if max(wrong.count, correct.count) > Self.maxLength { return "長すぎます(\(Self.maxLength)文字まで)" }
        if kind == .wrong, w == c { return "まちがえた言葉と正しい言葉が同じです" }
        if kind == .missing, !AnkiJudge.normalize(answer).contains(c) {
            return "抜ける言葉は、正しい答えに書いてあるとおりに入れてください"
        }
        return nil
    }

    /// 入れてもよいが、知っておいてほしいこと
    func warning(answer: String) -> String? {
        let w = AnkiJudge.normalize(wrong)
        guard kind == .wrong, problem(answer: answer) == nil, AnkiJudge.normalize(answer).contains(w) else { return nil }
        return "「\(Self.clean(wrong))」は正しい答えにも出てくるので、打って答えたときは紫になりません"
            + "(打たずに答えたときに、自分で押すことはできます)。前後の言葉もつけると、紫になります。"
    }

    /// 入れるもの。同じ言葉がもう入っていれば、足さずにそれを直す(existing = このカードと親・子の分)
    func made(cardId: UUID, existing: [AnkiMistake]) -> AnkiMistake {
        let text = Self.clean(kind == .wrong ? wrong : correct)
        let same = existing.first { $0.kind == kind.rawValue && AnkiJudge.normalize($0.text) == AnkiJudge.normalize(text) }
        let base = editing ?? same
        return AnkiMistake(
            id: base?.id ?? UUID(), cardId: base?.cardId ?? cardId, kind: kind.rawValue, text: text,
            aliases: base?.kind == kind.rawValue ? base?.aliases ?? [] : [],
            correct: kind == .wrong ? Self.clean(correct) : nil,
            note: base?.note, sortOrder: base?.sortOrder ?? (existing.map(\.sortOrder).max() ?? 0) + 10)
    }
}

/// 問題文を、カードの見た目のまま直すページ(WebView)。
///
/// ・条文・問題文の枠(<details>)は、直しているあいだだけふつうの箱(div)にする
///   (そのままだと、見出しの文字を直そうとして押すと閉じてしまうため)。取り出すときに、元の枠にもどす
/// ・改行は <br>、貼り付けは文字だけ。数式は \( \) のまま出す(形にすると、元の式が消えてしまうため)
/// ・取り出すとき: 何も変えていなければ changed = false(引用符のちがいだけで「直した」ことにしない)
enum AnkiFrontEditorPage {
    /// 取り出した中身
    struct Value: Decodable, Equatable {
        var html: String
        /// 枠の外の文字(問い)
        var question: String
        var changed: Bool
    }

    static let valueJS = "ankiEditor.value()"
    static let resetJS = "ankiEditor.reset(); true"

    static func value(from result: Any?) -> Value? {
        guard let text = result as? String else { return nil }
        return try? JSONDecoder().decode(Value.self, from: Data(text.utf8))
    }

    static func page(front: String) -> String {
        // JSON にすると / が \/ になるので、カードに </script> があっても途中で切れない
        """
        <!doctype html><html><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1">
        <style>
          :root { color-scheme: light dark; }
          body { font: -apple-system-body; font-size: 18px; line-height: 1.6; margin: 0; padding: 12px 16px 40px;
                 color: #1c1c1e; background: transparent; word-break: break-word; }
          @media (prefers-color-scheme: dark) { body { color: #f2f2f7; } }
          #editor { outline: none; min-height: 60vh; -webkit-user-select: text; user-select: text; caret-color: #2F6BA8; }
          img { max-width: 100%; height: auto; }
          ol, ul { padding-left: 1.4em; margin: 0.3em 0; }
          table { border-collapse: collapse; margin: 0.5em auto; }
          td, th { border: 1px solid rgba(128,128,128,.6); padding: 3px 10px; text-align: center; }
        </style></head><body><div id="editor" contenteditable="true" autocorrect="off" autocapitalize="off" spellcheck="false"></div>
        <script>\(script)
        ankiEditor.load(\(AnkiAnswerHighlight.jsString(front)));</script></body></html>
        """
    }

    static let script = #"""
    var ankiEditor = (function(){
      var ed = document.getElementById('editor');
      var original = '', start = '';
      function each(list, f) { Array.prototype.slice.call(list).forEach(f); }
      // 枠(details・summary)を、直しているあいだだけ div にする。元の名前と属性は覚えておく
      function toDiv(el) {
        var d = document.createElement('div'), attrs = [];
        each(el.attributes, function(a){ attrs.push([a.name, a.value]); });
        d.setAttribute('data-anki-tag', el.tagName.toLowerCase());
        d.setAttribute('data-anki-attrs', JSON.stringify(attrs));
        if (el.getAttribute('style')) d.setAttribute('style', el.getAttribute('style'));
        while (el.firstChild) d.appendChild(el.firstChild);
        el.replaceWith(d);
      }
      function fromDiv(d) {
        var el = document.createElement(d.getAttribute('data-anki-tag'));
        JSON.parse(d.getAttribute('data-anki-attrs')).forEach(function(a){ el.setAttribute(a[0], a[1]); });
        while (d.firstChild) el.appendChild(d.firstChild);
        d.replaceWith(el);
      }
      function empty(el) { return !el.textContent.trim() && !el.querySelector('img'); }
      function read() {
        var c = ed.cloneNode(true);
        // 消したときに WebView が勝手につける span(見た目を保つためのもの)は、もとから無ければ外す
        if (!/<span/i.test(original)) each(c.querySelectorAll('span'), function(s){
          while (s.firstChild) s.parentNode.insertBefore(s.firstChild, s);
          s.remove(); });
        // 中の文字を全部消した枠は、枠ごと無くす
        each(c.querySelectorAll('[data-anki-tag=details]'), function(d){ if (empty(d)) d.remove(); });
        // 内がわから元にもどす
        Array.prototype.slice.call(c.querySelectorAll('[data-anki-tag]')).reverse().forEach(fromDiv);
        var html = c.innerHTML;
        // 続けて打った空白は &nbsp; になる。もとから無ければ、ふつうの空白にする
        if (!/&nbsp;|\u00a0/.test(original)) html = html.replace(/&nbsp;|\u00a0/g, ' ');
        each(c.querySelectorAll('details'), function(d){ d.remove(); });
        return { html: html, question: c.textContent.trim() };
      }
      function load(html) {
        original = html;
        var t = document.createElement('template');
        t.innerHTML = html;
        each(t.content.querySelectorAll('details, summary'), toDiv);
        ed.textContent = '';
        ed.appendChild(document.importNode(t.content, true));
        start = read().html;
      }
      function insertText(text) {
        text.replace(/\r\n?/g, '\n').split('\n').forEach(function(line, i){
          if (i > 0) document.execCommand('insertLineBreak');
          if (line) document.execCommand('insertText', false, line);
        });
      }
      ed.addEventListener('beforeinput', function(e){
        // 改行で箱が 2 つに分かれないように、いつも <br> にする
        if (e.inputType === 'insertParagraph') { e.preventDefault(); document.execCommand('insertLineBreak'); }
      });
      ed.addEventListener('paste', function(e){
        e.preventDefault();
        insertText(e.clipboardData.getData('text/plain'));
      });
      ed.addEventListener('drop', function(e){ e.preventDefault(); });
      return {
        load: load,
        reset: function(){ load(original); },
        value: function(){
          var v = read();
          v.changed = v.html !== start;
          if (!v.changed) v.html = original;
          return JSON.stringify(v);
        }
      };
    })();
    """#
}
