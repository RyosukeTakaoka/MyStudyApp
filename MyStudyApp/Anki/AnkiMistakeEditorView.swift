import SwiftUI

// 「まちがいを登録」画面(12/28 本人の希望)。
//
// 打たずに空で言って答えると、アプリには間違いがわからない。
// そこで、自分がまちがえた言葉と、正しい言葉を、自分で入れておけるようにする。
// ・入れた分は、Claude が入れた「よくある間違い」と同じように働く(紫のマーカー・またした間違いを押す・くせ直し)
// ・まちがえた言葉と正しい言葉の 2 つを入れるだけ。正しい言葉は、答えをなぞっても入れられる
struct AnkiMistakeEditorView: View {
    let store: AnkiStore
    let card: AnkiCard
    /// 足した・直したあと
    var onSaved: (AnkiMistake) -> Void = { _ in }

    @Environment(\.dismiss) private var dismiss
    @State private var draft: AnkiMistakeDraft
    @State private var answer = NSAttributedString()
    @State private var selection = NSRange(location: 0, length: 0)
    @FocusState private var focused: Field?

    private enum Field { case wrong, correct }

    /// correct = 先に入れておく正しい言葉(答えをなぞってから開いたとき)
    init(store: AnkiStore, card: AnkiCard, correct: String = "", onSaved: @escaping (AnkiMistake) -> Void = { _ in }) {
        self.store = store
        self.card = card
        self.onSaved = onSaved
        _draft = State(initialValue: AnkiMistakeDraft(correct: correct))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    form
                    answerBox
                    existingList
                }
                .padding()
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(draft.editing == nil ? "まちがいを登録" : "まちがいを直す")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("閉じる") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }
                        .disabled(problem != nil)
                }
            }
            .onAppear {
                if answer.length == 0, let note = store.note(for: card) {
                    answer = AnkiRichText.attributed(fromHTML: AnkiHTML.splitMemo(note.back).answer)
                }
                focused = .wrong
            }
        }
    }

    // MARK: 部品

    private var form: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("まちがい方", selection: $draft.kind) {
                ForEach(AnkiMistakeDraft.Kind.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            if draft.kind == .wrong {
                field("まちがえた言葉", prompt: "例: 保護要件", text: $draft.wrong, field: .wrong)
                field("正しい言葉", prompt: "例: 対抗要件", text: $draft.correct, field: .correct)
            } else {
                field("いつも抜ける言葉(正しい答えのとおりに)", prompt: "例: 利害関係者の", text: $draft.correct, field: .correct)
            }
            if let warning = draft.warning(answer: plainAnswer) {
                Label(warning, systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if let problem, !draft.wrong.isEmpty || !draft.correct.isEmpty {
                Text(problem).font(.caption).foregroundStyle(.secondary)
            }
            Text("保存すると、今またしたことになります。「もう一度」を押すと、次は正しい言葉を見て答える「くせ直し」が始まります。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func field(_ title: String, prompt: String, text: Binding<String>, field: Field) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            TextField(prompt, text: text, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .focused($focused, equals: field)
                .autocorrectionDisabled()
                .accessibilityLabel(title)
        }
    }

    /// 正しい答え。なぞって選ぶと、正しい言葉に入れられる
    private var answerBox: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("正しい答え(なぞって選ぶと、下のボタンで入れられます)")
                .font(.caption)
                .foregroundStyle(.secondary)
            AnkiSelectableText(text: answer, selection: $selection)
                .padding(8)
                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            Button {
                draft.correct = selectedText
            } label: {
                Label(draft.kind == .wrong ? "選んだところを「正しい言葉」に入れる" : "選んだところを「抜ける言葉」に入れる",
                      systemImage: "text.insert")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .disabled(selectedText.isEmpty)
        }
    }

    /// もう入っているまちがい。押すと直せて、ゴミ箱で消せる
    @ViewBuilder
    private var existingList: some View {
        if !existing.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("このカードに入っているまちがい(押すと直せます)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(existing) { mistake in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Button {
                            draft = AnkiMistakeDraft(editing: mistake)
                        } label: {
                            Text(Self.text(mistake))
                                .font(.subheadline)
                                .foregroundStyle(Color.primary)
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Button(role: .destructive) {
                            if draft.editing?.id == mistake.id { draft = AnkiMistakeDraft() }
                            store.removeMistake(mistake)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("\(Self.text(mistake)) を消す")
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color.appPurple.opacity(draft.editing?.id == mistake.id ? 0.18 : 0.08),
                                in: RoundedRectangle(cornerRadius: 8))
                }
            }
        }
    }

    // MARK: 動き

    private var existing: [AnkiMistake] { store.mistakes(for: card) }

    private var plainAnswer: String {
        // 親カード・子カードに入っている分を直すときは、そのカードの答えとくらべる
        let owner = draft.editing.flatMap { store.card(id: $0.cardId) } ?? card
        return AnkiHTML.plain(AnkiHTML.splitMemo(store.note(for: owner)?.back ?? "").answer)
    }

    private var problem: String? { draft.problem(answer: plainAnswer) }

    private var selectedText: String {
        guard selection.length > 0, NSMaxRange(selection) <= answer.length else { return "" }
        return AnkiMistakeDraft.clean((answer.string as NSString).substring(with: selection))
    }

    private static func text(_ mistake: AnkiMistake) -> String {
        if mistake.kind == "missing" { return "「\(mistake.text)」が抜ける" }
        return "「\(mistake.text)」" + (mistake.correct.map { "→「\($0)」" } ?? "")
    }

    private func save() {
        guard problem == nil else { return }
        let mistake = draft.made(cardId: card.id, existing: existing)
        store.saveMistake(mistake)
        onSaved(mistake)
        dismiss()
    }
}
