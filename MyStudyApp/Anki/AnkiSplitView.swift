import SwiftUI
import UIKit

// 「子カードに分ける」画面。
//
// ・親の裏の答え(📝 メモより上だけ)を出す。指でなぞって範囲を選び、「選んだところを子カードにする」
//   続けて次の範囲も選べる(選んだところは黄色になる)
// ・子の表の初期値: 「親の表(1/3)」。2 枚目からは「前のカードの終わり: … → 続きは?」。作る前に直せる
//   親の表に「前提・条文」の枠があれば、同じ枠が子にもつく(文字だけの入力欄には出さない)
// ・子の裏: 選んだ文そのまま(太字・下線・色は残す)
// ・子のキーワード: 親のキーワードのうち、選んだ文に入っているもの
// ・前に分けたカード(12/12〜14 の下書き)があれば、それを子として使うこともできる
struct AnkiSplitView: View {
    let store: AnkiStore
    let parent: AnkiCard
    /// 作った・下書きを使ったあと(親が休みに入るので、勉強の画面は次のカードへ進む)
    var onDone: () -> Void = {}

    @Environment(\.dismiss) private var dismiss

    /// これから作る子 1 枚
    private struct Part: Identifiable {
        let id = UUID()
        var range: NSRange
        var backHTML: String
        var backPlain: String
        var front: String
        var frontEdited = false
    }

    @State private var answer = NSAttributedString()
    @State private var selection = NSRange(location: 0, length: 0)
    @State private var parts: [Part] = []
    @State private var confirmDrafts = false

    private var note: AnkiNote? { store.note(for: parent) }
    private var existing: [AnkiCard] { store.children(of: parent.id) }
    private var drafts: [AnkiCard] { store.drafts(of: parent.id) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    if !drafts.isEmpty { draftsBox }
                    chooser
                    ForEach(Array(parts.enumerated()), id: \.element.id) { index, part in
                        partCard(index: index, part: part)
                    }
                }
                .padding()
            }
            .navigationTitle("子カードに分ける")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("\(parts.count) 枚作る") { create() }
                        .disabled(parts.isEmpty)
                }
            }
            .onAppear(perform: loadAnswer)
            .alert("前に分けたカードを子にしますか?", isPresented: $confirmDrafts) {
                Button("\(drafts.count) 枚を子にする") {
                    store.useDrafts(parent: parent)
                    dismiss()
                    onDone()
                }
                Button("キャンセル", role: .cancel) {}
            } message: {
                Text("一時停止をといて、今日から出します(前の記録はそのまま)。子を覚えるまで、このカードはお休みします。")
            }
        }
    }

    // MARK: 部品

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            if AnkiMath.needsWebView(note?.front ?? "") {
                // 数式・表があるときは HTML のまま(式の形で見せる)
                AnkiCardHTML(html: "<div style=\"font-weight:600\">\(note?.front ?? "")</div>",
                             fontSize: UIFont.preferredFont(forTextStyle: .body).pointSize)
            } else {
                Text(AnkiHTML.plain(note?.front ?? ""))
                    .font(.headline)
            }
            if let progress = store.childProgress(of: parent) {
                Label("子 \(progress.total) 枚: \(progress.learned) 枚覚えた(あと \(progress.remaining) 枚)",
                      systemImage: "square.split.2x1")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Text("子カードを作ると、子を覚えるまでこのカードはお休みします。子が全部「復習」になって次が "
                 + "\(store.preset(forCard: parent).childGraduateDays) 日以上あとになったら、このカードが次の日に戻ってきます。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var draftsBox: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("前に分けたカード(\(drafts.count) 枚)があります", systemImage: "tray.full")
                .font(.subheadline.weight(.semibold))
            ForEach(drafts) { draft in
                let back = store.note(for: draft)?.back ?? ""
                if AnkiMath.needsWebView(back) {
                    AnkiCardHTML(html: back, fontSize: UIFont.preferredFont(forTextStyle: .caption1).pointSize)
                } else {
                    Text(AnkiHTML.plain(back))
                        .font(.caption)
                        .lineLimit(2)
                        .foregroundStyle(.secondary)
                }
            }
            Button {
                confirmDrafts = true
            } label: {
                Label("この \(drafts.count) 枚を子として使う", systemImage: "arrow.triangle.branch")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
        }
        .padding()
        .background(Color.appOrange.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
    }

    private var chooser: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("答えの文をなぞって選び、「選んだところを子カードにする」を押します。続けて次のところも選べます。")
                .font(.caption)
                .foregroundStyle(.secondary)
            AnkiSelectableText(text: highlighted, selection: $selection)
                .padding(8)
                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            Button {
                addPart()
            } label: {
                Label("選んだところを子カードにする", systemImage: "plus.rectangle.on.rectangle")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(selectedPlain.isEmpty)
        }
    }

    private func partCard(index: Int, part: Part) -> some View {
        let number = existing.count + index + 1
        let keywords = AnkiFamily.keywords(from: parentKeywords, inBack: part.backHTML)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("子 \(number)").font(.subheadline.weight(.bold))
                Spacer()
                Button(role: .destructive) {
                    parts.remove(at: index)
                    refreshFronts()
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("子 \(number) を消す")
            }
            Text("表").font(.caption).foregroundStyle(.secondary)
            TextField("表", text: Binding(
                get: { parts.indices.contains(index) ? parts[index].front : "" },
                set: { value in
                    guard parts.indices.contains(index) else { return }
                    parts[index].front = value
                    parts[index].frontEdited = true
                }), axis: .vertical)
                .textFieldStyle(.roundedBorder)
            if !AnkiPremise.split(note?.front ?? "").premise.isEmpty {
                Text("前提・条文の枠は、このカードと同じものがつきます。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text("裏").font(.caption).foregroundStyle(.secondary)
            Text(part.backPlain)
                .font(.callout)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
                .background(Color.appYellow.opacity(0.15), in: RoundedRectangle(cornerRadius: 8))
            if !keywords.isEmpty {
                Text("キーワード: " + keywords.map(\.text).joined(separator: "・"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding()
        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
    }

    // MARK: 動き

    private var parentKeywords: [AnkiKeyword] { store.keywords(for: parent) }

    /// 選んだところ(前後の空白・改行はのぞく)
    private var selectedPlain: String {
        guard selection.length > 0, NSMaxRange(selection) <= answer.length else { return "" }
        return (answer.string as NSString).substring(with: selection).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 選んだところを黄色にした答え
    private var highlighted: NSAttributedString {
        let text = NSMutableAttributedString(attributedString: answer)
        for part in parts where NSMaxRange(part.range) <= text.length {
            text.addAttribute(.backgroundColor, value: UIColor.systemYellow.withAlphaComponent(0.35), range: part.range)
        }
        return text
    }

    private func loadAnswer() {
        guard answer.length == 0, let note else { return }
        answer = AnkiRichText.attributed(fromHTML: AnkiHTML.splitMemo(note.back).answer)
    }

    private func addPart() {
        let plain = selectedPlain
        guard !plain.isEmpty else { return }
        let range = AnkiRichText.trimmed(selection, in: answer)
        let html = AnkiRichText.html(from: answer, range: range)
        parts.append(Part(range: range, backHTML: html, backPlain: plain, front: ""))
        // 答えの中の順番にならべる
        parts.sort { $0.range.location < $1.range.location }
        refreshFronts()
        selection = NSRange(location: NSMaxRange(range), length: 0)
    }

    /// まだ直していない表を、番号と「前のカードの終わり」に合わせて作り直す
    private func refreshFronts() {
        let total = existing.count + parts.count
        let parentFront = note?.front ?? ""
        let lastExistingBack = existing.last.flatMap { store.note(for: $0)?.back }
        for i in parts.indices where !parts[i].frontEdited {
            let previous = i == 0 ? lastExistingBack : parts[i - 1].backHTML
            parts[i].front = AnkiFamily.defaultFront(parentFront: parentFront, number: existing.count + i + 1,
                                                     total: total, previousBack: previous)
        }
    }

    private func create() {
        let start = (existing.compactMap(\.childOrder).max() ?? existing.count)
        let made = parts.enumerated().map { i, part in
            AnkiChildPart(
                cardId: UUID(), noteId: UUID(), childOrder: start + i + 1,
                front: AnkiFamily.front(fromPlain: part.front, parentFront: note?.front ?? ""), back: part.backHTML,
                keywords: AnkiFamily.keywords(from: parentKeywords, inBack: part.backHTML).map {
                    AnkiChildKeyword(text: $0.text, aliases: $0.aliases, match: $0.match, required: $0.required)
                })
        }
        store.makeChildren(parent: parent, parts: made)
        dismiss()
        onDone()
    }
}

/// なぞって選べる文(UITextView。編集はできない)
struct AnkiSelectableText: UIViewRepresentable {
    var text: NSAttributedString
    @Binding var selection: NSRange

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.isSelectable = true
        view.isScrollEnabled = false
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.delegate = context.coordinator
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        if view.attributedText != text {
            let keep = view.selectedRange
            view.attributedText = text
            if NSMaxRange(keep) <= text.length { view.selectedRange = keep }
        }
        if view.selectedRange != selection, NSMaxRange(selection) <= text.length {
            view.selectedRange = selection
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        let width = proposal.width ?? 320
        let size = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: ceil(size.height))
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: AnkiSelectableText
        init(_ parent: AnkiSelectableText) { self.parent = parent }

        func textViewDidChangeSelection(_ textView: UITextView) {
            let range = textView.selectedRange
            if parent.selection != range {
                DispatchQueue.main.async { self.parent.selection = range }
            }
        }
    }
}

/// HTML ⇄ 文字の飾り(太字など)つきの文
enum AnkiRichText {
    /// HTML を、飾りつきの文にする(大きさは本文の大きさ、黒い文字はダークモードでも読める色に)
    @MainActor
    static func attributed(fromHTML html: String) -> NSAttributedString {
        let wrapped = "<meta charset=\"utf-8\"><div style=\"font-family: -apple-system; font-size: 17px\">\(html)</div>"
        guard let data = wrapped.data(using: .utf8),
              let parsed = try? NSMutableAttributedString(
                data: data,
                options: [.documentType: NSAttributedString.DocumentType.html,
                          .characterEncoding: String.Encoding.utf8.rawValue],
                documentAttributes: nil)
        else { return NSAttributedString(string: AnkiHTML.plain(html)) }
        let all = NSRange(location: 0, length: parsed.length)
        let body = UIFont.preferredFont(forTextStyle: .body)
        parsed.enumerateAttribute(.font, in: all) { value, range, _ in
            let traits = (value as? UIFont)?.fontDescriptor.symbolicTraits ?? []
            let descriptor = body.fontDescriptor.withSymbolicTraits(traits) ?? body.fontDescriptor
            parsed.addAttribute(.font, value: UIFont(descriptor: descriptor, size: body.pointSize), range: range)
        }
        parsed.enumerateAttribute(.foregroundColor, in: all) { value, range, _ in
            if value == nil || hex(value as? UIColor) == nil {
                parsed.addAttribute(.foregroundColor, value: UIColor.label, range: range)
            }
        }
        // 最後の改行は消す
        while parsed.length > 0, parsed.string.hasSuffix("\n") {
            parsed.deleteCharacters(in: NSRange(location: parsed.length - 1, length: 1))
        }
        return parsed
    }

    /// 前後の空白・改行をのぞいた範囲
    static func trimmed(_ range: NSRange, in text: NSAttributedString) -> NSRange {
        let ns = text.string as NSString
        var start = range.location
        var end = NSMaxRange(range)
        let blanks = CharacterSet.whitespacesAndNewlines
        while start < end, let s = Unicode.Scalar(ns.character(at: start)), blanks.contains(s) { start += 1 }
        while end > start, let s = Unicode.Scalar(ns.character(at: end - 1)), blanks.contains(s) { end -= 1 }
        return NSRange(location: start, length: end - start)
    }

    /// 文の一部を HTML にもどす(太字・斜体・下線・色を残す。改行は <br>)
    static func html(from text: NSAttributedString, range: NSRange) -> String {
        guard range.length > 0, NSMaxRange(range) <= text.length else { return "" }
        let sub = text.attributedSubstring(from: range)
        var out = ""
        sub.enumerateAttributes(in: NSRange(location: 0, length: sub.length)) { attrs, r, _ in
            var piece = AnkiFamily.escape((sub.string as NSString).substring(with: r))
                .replacingOccurrences(of: "\n", with: "<br>")
            let traits = (attrs[.font] as? UIFont)?.fontDescriptor.symbolicTraits ?? []
            if let color = hex(attrs[.foregroundColor] as? UIColor) {
                piece = "<span style=\"color:\(color)\">\(piece)</span>"
            }
            if let underline = attrs[.underlineStyle] as? Int, underline != 0 { piece = "<u>\(piece)</u>" }
            if traits.contains(.traitItalic) { piece = "<i>\(piece)</i>" }
            if traits.contains(.traitBold) { piece = "<b>\(piece)</b>" }
            out += piece
        }
        return out
    }

    /// 色を "#rrggbb" にする。黒・灰色(ふつうの文字の色)なら nil
    static func hex(_ color: UIColor?) -> String? {
        guard let color else { return nil }
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard color.getRed(&r, green: &g, blue: &b, alpha: &a) else { return nil }
        if max(r, g, b) - min(r, g, b) < 0.08 { return nil }
        return String(format: "#%02x%02x%02x", Int(r * 255), Int(g * 255), Int(b * 255))
    }
}
