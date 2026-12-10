import SwiftUI

/// 実績の時刻(タイマーの記録)を読む・保存する道具。予定を直すときだけ渡す
struct SessionEditing {
    let load: () async -> [StudySession]
    let save: (_ original: [StudySession], _ edited: [StudySession]) -> Void
}

// 予定を足す・直す画面。
struct ItemEditorSheet: View {
    /// 直すときは元の予定、足すときは nil
    let original: PlanItem?
    /// 足すときの日付
    let date: String
    /// 保存ボタンが押されたとき(できあがった内容を渡す)
    let onSave: (ItemDraft) -> Void
    /// 実績の時刻を直す道具(直すときだけ)
    let sessionEditing: SessionEditing?

    @Environment(\.dismiss) private var dismiss
    @State private var draft: ItemDraft
    @State private var errorMessage: String?
    /// 読みこんだタイマーの記録(nil = 読みこみ中)
    @State private var loadedSessions: [StudySession]?
    @State private var sessionDrafts: [SessionDraft] = []

    init(original: PlanItem?, date: String, sessionEditing: SessionEditing? = nil,
         onSave: @escaping (ItemDraft) -> Void) {
        self.original = original
        self.date = date
        self.sessionEditing = sessionEditing
        self.onSave = onSave
        _draft = State(initialValue: original.map(ItemDraft.init(item:)) ?? ItemDraft(date: date))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("種類", selection: $draft.isBlock) {
                        Text("時間つきの予定").tag(true)
                        Text("やること").tag(false)
                    }
                    .pickerStyle(.segmented)
                }

                Section("内容") {
                    TextField("題名(例: 民法 物権 過去問)", text: $draft.title)
                    Picker("科目", selection: $draft.subject) {
                        ForEach(ItemDraft.subjects(including: draft.subject), id: \.self) { subject in
                            Text(subject).tag(subject)
                        }
                    }
                    TextField("メモ(任意)", text: $draft.note, axis: .vertical)
                        .lineLimit(1...4)
                }

                if draft.isBlock {
                    Section("時間") {
                        DatePicker("開始", selection: $draft.start, displayedComponents: .hourAndMinute)
                        Toggle("終わりの時刻を決める", isOn: $draft.hasEnd)
                        if draft.hasEnd {
                            DatePicker("終了", selection: $draft.end, displayedComponents: .hourAndMinute)
                        }
                    }
                }

                // 実績の時刻(タイマーの記録)。直すと円グラフ・勉強時間・実績に反映される
                if original != nil, sessionEditing != nil {
                    sessionSection
                }

                // 実績の手直し(タイマーの押し忘れなど)。直すときだけ出す
                if let original {
                    Section {
                        HStack {
                            Text("実際にかかった時間")
                            Spacer()
                            TextField("タイマーの記録", text: $draft.actualText)
                                .keyboardType(.numberPad)
                                .multilineTextAlignment(.trailing)
                                .frame(maxWidth: 120)
                            Text("分")
                        }
                        if !draft.actualText.isEmpty {
                            Button("タイマーの記録に戻す") { draft.actualText = "" }
                        }
                    } header: {
                        Text("実績(分だけで直す)")
                    } footer: {
                        Text(actualFooter(original))
                    }
                }

                if let original, original.source == "claude" {
                    Section {
                        Text("Claude が入れた予定を直すと「自分で入れた予定」になり、Claude が予定を入れ直しても消えなくなります。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle(original == nil ? "予定を足す" : "予定を直す")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        if let problem = draft.problem ?? SessionDraft.problem(sessionDrafts) {
                            errorMessage = problem
                        } else {
                            onSave(draft)
                            if let original, let sessionEditing, let loadedSessions {
                                sessionEditing.save(loadedSessions, sessionDrafts.map { $0.session(item: original) })
                            }
                            dismiss()
                        }
                    }
                }
            }
        }
    }

    private var sessionSection: some View {
        Section {
            if loadedSessions == nil {
                HStack {
                    ProgressView()
                    Text("タイマーの記録を読んでいます…").foregroundStyle(.secondary)
                }
            } else {
                if sessionDrafts.isEmpty {
                    Text("タイマーの記録はありません").foregroundStyle(.secondary)
                }
                ForEach($sessionDrafts) { $session in
                    VStack(alignment: .leading, spacing: 4) {
                        DatePicker("開始", selection: $session.start)
                        DatePicker("終了", selection: $session.end)
                    }
                }
                .onDelete { sessionDrafts.remove(atOffsets: $0) }
                Button("時刻を足す(タイマーを押し忘れたとき)", systemImage: "plus") {
                    let range = draft.newSessionRange()
                    sessionDrafts.append(SessionDraft(start: range.start, end: range.end))
                }
            }
        } header: {
            Text("実績の時刻")
        } footer: {
            Text(sessionFooter)
        }
        .task {
            guard loadedSessions == nil, let sessionEditing else { return }
            let sessions = await sessionEditing.load()
            loadedSessions = sessions
            sessionDrafts = sessions.map(SessionDraft.init(session:))
        }
    }

    /// 実績の時刻の欄の説明
    private var sessionFooter: String {
        var text = "タイマーの記録です。開始・終了を直すと、円グラフ・勉強時間・この予定の実績に反映されます。左にスワイプすると消せます。"
        if let original {
            let valid = sessionDrafts.filter { $0.end > $0.start }.map { $0.session(item: original) }
            if let minutes = StudySession.mergedMinutes(valid) {
                text += "\n合計: \(minutes)分"
            }
        }
        if !draft.actualText.isEmpty {
            text += "\n下の「分だけで直す」に数を入れているあいだは、予定の実績はそちらが優先されます(円グラフ・勉強時間は、ここの時刻を使います)。"
        }
        return text
    }

    /// 実績の欄の説明
    private func actualFooter(_ item: PlanItem) -> String {
        let recorded = item.actualOverride == nil ? (item.actualMinutes ?? 0) : nil
        var text = "タイマーを押し忘れたときなどに、実際にかかった時間を入れると、こちらが実績になります(空ならタイマーの記録)。"
        if let recorded {
            text += "\n今のタイマーの記録: \(recorded)分"
        }
        return text
    }
}
