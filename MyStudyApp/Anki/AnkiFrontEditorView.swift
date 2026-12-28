import SwiftUI
import WebKit

// 「問題文を直す」画面(12/28 本人の希望)。
//
// ・カードの表を、見た目のまま直す(問いの文も、条文・問題文の枠の中も、直したいところを押して打つだけ)
// ・親カード・子カード・ふつうのカードのどれでも同じ。直るのは開いたカードだけ
// ・覚え具合・出る日・裏・解説は変わらない
struct AnkiFrontEditorView: View {
    let store: AnkiStore
    let card: AnkiCard
    /// 保存したあと
    var onSaved: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    @State private var editor = AnkiFrontEditorModel()
    @State private var message: String?
    @State private var confirmDiscard = false

    private var note: AnkiNote? { store.note(for: card) }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 4) {
                    if let message {
                        Label(message, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.appRed)
                    }
                    Text(guide)
                        .foregroundStyle(.secondary)
                }
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal)
                .padding(.vertical, 8)
                Divider()
                if let note {
                    AnkiFrontEditorWeb(front: note.front, model: editor)
                        // キーボードの分は WebView が自分でよける
                        .ignoresSafeArea(.keyboard, edges: .bottom)
                } else {
                    ContentUnavailableView("カードが見つかりません", systemImage: "questionmark.square.dashed")
                }
            }
            .navigationTitle("問題文を直す")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル") { cancel() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("元にもどす", systemImage: "arrow.counterclockwise") {
                        message = nil
                        editor.reset()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }
                        .disabled(note == nil)
                }
            }
            .alert("直した内容を捨てますか?", isPresented: $confirmDiscard) {
                Button("捨てる", role: .destructive) { dismiss() }
                Button("続けて直す", role: .cancel) {}
            }
        }
        // 下に引っぱって閉じると、直した内容が消えてしまうため
        .interactiveDismissDisabled()
    }

    private var guide: String {
        var text = "直したいところを押して、そのまま打ちかえてください。"
        if card.isChild || !store.children(of: card.id).isEmpty {
            text += "直るのはこのカードだけです(親と子の問題文は別々です)。"
        }
        if AnkiMath.contains(note?.front ?? "") { text += "数式は \\( \\) の形で出ます。" }
        return text
    }

    private func save() {
        editor.value { value in
            guard let value else {
                message = "読み取れませんでした。もう一度「保存」を押してください"
                return
            }
            guard !value.question.isEmpty || value.html.range(of: "<img", options: .caseInsensitive) != nil else {
                message = "問題文が空です。枠の外に、問いの文を入れてください"
                return
            }
            if value.changed, let note {
                store.editFront(noteId: note.id, html: value.html)
                onSaved()
            }
            dismiss()
        }
    }

    private func cancel() {
        editor.value { value in
            if value?.changed == true { confirmDiscard = true } else { dismiss() }
        }
    }
}

/// 直している WebView とのやりとり
@MainActor
final class AnkiFrontEditorModel {
    weak var web: WKWebView?

    /// 今の中身を取り出す(読めなければ nil)
    func value(_ done: @escaping (AnkiFrontEditorPage.Value?) -> Void) {
        guard let web else { return done(nil) }
        web.evaluateJavaScript(AnkiFrontEditorPage.valueJS) { result, _ in
            done(AnkiFrontEditorPage.value(from: result))
        }
    }

    /// 直す前にもどす
    func reset() {
        web?.evaluateJavaScript(AnkiFrontEditorPage.resetJS, completionHandler: nil)
    }
}

private struct AnkiFrontEditorWeb: UIViewRepresentable {
    /// 開いたときの表。直しているあいだに変わっても、読みこみ直さない(打った分を消さないため)
    var front: String
    let model: AnkiFrontEditorModel

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.dataDetectorTypes = []
        let web = WKWebView(frame: .zero, configuration: config)
        web.isOpaque = false
        web.backgroundColor = .clear
        web.allowsLinkPreview = false
        web.scrollView.keyboardDismissMode = .interactive
        web.loadHTMLString(AnkiFrontEditorPage.page(front: front), baseURL: nil)
        model.web = web
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {}
}
