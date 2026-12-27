import FamilyControls
import SwiftUI

/// 設定画面で開く「1日の使用上限」の決まりを足す・直す画面
struct DailyLimitDraft: Identifiable {
    let id = UUID()
    var rule: DailyLimitRule
    var isNew: Bool
}

// 1日の使用上限の決まりを足す・直す画面。
// きびしくする変更(短くする・アプリやサイトを足す)はすぐ効き、ゆるめる変更(長くする・外す・消す)は明日の 0:00 から効く。
struct DailyLimitEditorView: View {
    let isNew: Bool
    /// ニコニコ動画の決まりで、いま数えているもの(常時ブロックの「1月5日から止めるアプリ・サイト」)
    let niconicoSelection: FamilyActivitySelection
    let onSave: (DailyLimitRule) -> Void
    let onRemove: () -> Void

    @State private var draft: DailyLimitRule
    @State private var showsPicker = false
    @State private var confirmsRemove = false
    @Environment(\.dismiss) private var dismiss

    init(draft: DailyLimitDraft, niconicoSelection: FamilyActivitySelection,
         onSave: @escaping (DailyLimitRule) -> Void, onRemove: @escaping () -> Void) {
        isNew = draft.isNew
        self.niconicoSelection = niconicoSelection
        self.onSave = onSave
        self.onRemove = onRemove
        _draft = State(initialValue: draft.rule)
    }

    private var title: String { draft.title.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSave: Bool {
        !title.isEmpty && (draft.isNiconico || !DailyLimitStore.isEmptySelection(draft.selection))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("名前(例: ゲーム)", text: $draft.title)
                } header: {
                    Text("名前")
                } footer: {
                    Text("このアプリからはアプリの名前が見えない仕組みなので、自分でわかる名前をつけてください。")
                }

                Section("1日に使ってよい時間") {
                    Stepper(value: $draft.minutes, in: DailyLimitRule.minMinutes...DailyLimitRule.maxMinutes,
                            step: DailyLimitRule.stepMinutes) {
                        Text("1日 \(draft.minutes)分").monospacedDigit()
                    }
                }

                Section("数えるアプリ・サイト") {
                    if draft.isNiconico {
                        Text("ニコニコ動画の決まりは、設定画面の「1月5日から止めるアプリ・サイトを足す(ニコニコ動画)」で選んだものを数えます。")
                            .font(.footnote)
                        LabeledContent("数えているもの", value: Self.countText(niconicoSelection))
                    } else {
                        Button("アプリやサイトを選ぶ") { showsPicker = true }
                        LabeledContent("選んだもの", value: Self.countText(draft.selection))
                    }
                }

                Section {
                    Text("短くする・アプリやサイトを足すのは、すぐ効きます。長くする・外す・消すのは、明日の 0:00 から効きます(今日はこのまま)。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                if !isNew {
                    Section {
                        Button("明日から消す", role: .destructive) { confirmsRemove = true }
                    }
                }
            }
            .sheet(isPresented: $showsPicker) {
                AppPickerSheet(title: "数えるアプリ・サイト", selection: draft.selection) { draft.selection = $0 }
            }
            .themedList()
            .navigationTitle(isNew ? "決まりを足す" : "決まりを直す")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        var rule = draft
                        rule.title = title
                        onSave(rule)
                        dismiss()
                    }
                    .disabled(!canSave)
                }
            }
            .alert("この決まりを明日から消しますか?", isPresented: $confirmsRemove) {
                Button("明日から消す", role: .destructive) {
                    onRemove()
                    dismiss()
                }
                Button("キャンセル", role: .cancel) {}
            } message: {
                Text("今日は今までどおり数えます。")
            }
        }
    }

    /// 「アプリ 2 個・サイト 1 個」(カテゴリがあれば「・カテゴリ 1 個」も)
    static func countText(_ selection: FamilyActivitySelection) -> String {
        var text = "アプリ \(selection.applicationTokens.count) 個・サイト \(selection.webDomainTokens.count) 個"
        if !selection.categoryTokens.isEmpty {
            text += "・カテゴリ \(selection.categoryTokens.count) 個"
        }
        return text
    }
}
