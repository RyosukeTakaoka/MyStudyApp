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
    /// その週の「週・月の計画」のやること(つなぎ先の選択肢)
    let weekGoals: [WeekGoal]
    /// Anki の、いちばん上のデッキの名前(種類の選択肢)
    let ankiDecks: [String]

    @Environment(\.dismiss) private var dismiss
    @State private var draft: ItemDraft
    @State private var errorMessage: String?
    /// 読みこんだタイマーの記録(nil = 読みこみ中)
    @State private var loadedSessions: [StudySession]?
    @State private var sessionDrafts: [SessionDraft] = []

    init(original: PlanItem?, date: String, weekGoals: [WeekGoal] = [], ankiDecks: [String] = [], sessionEditing: SessionEditing? = nil,
         onSave: @escaping (ItemDraft) -> Void) {
        self.original = original
        self.date = date
        self.weekGoals = weekGoals
        self.ankiDecks = ankiDecks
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

                // Anki の種類と枚数(終わったら自動で完了)
                ankiSection

                // 「週・月の計画」のどのやることにつなぐか
                goalSection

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
                        Text("Claude が入れた予定を直すと「自分で入れた予定」になり、Claude が予定を入れ直しても消えなくなります。時刻や科目を直しても、集中モードの時間は元の予定のまま変わりません。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(.appRed)
                    }
                }
            }
            .themedList()
            .navigationTitle(original == nil ? "予定を足す" : "予定を直す")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        if let problem = draft.problem ?? draft.breakProblem(original: original) ?? SessionDraft.problem(sessionDrafts) {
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

    // MARK: - Anki の種類と枚数

    private var ankiSection: some View {
        Section {
            ForEach($draft.ankiTargets) { $target in
                if let fixed = target.fixed {
                    Text("\(fixed.text)(出すカードが決まっています)")
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        Picker("種類", selection: $target.deck) {
                            Text("全部").tag("")
                            ForEach(deckChoices(including: target.deck), id: \.self) { name in
                                Text(AnkiPlanTarget(deck: name, count: nil).deckLabel).tag(name)
                            }
                        }
                        Toggle("残りが 0 になるまで", isOn: $target.untilZero)
                        if !target.untilZero {
                            HStack {
                                Text("枚数")
                                Spacer()
                                TextField("例 30", text: $target.countText)
                                    .keyboardType(.numberPad)
                                    .multilineTextAlignment(.trailing)
                                    .frame(maxWidth: 80)
                                Text("枚")
                            }
                        }
                    }
                }
            }
            .onDelete { draft.ankiTargets.remove(atOffsets: $0) }
            Button("種類と枚数を足す", systemImage: "plus") { draft.addAnkiTarget(decks: ankiDecks) }
        } header: {
            Text("Anki の枚数")
        } footer: {
            Text("この枚数に答え終わると、予定が自動で完了になります(同じカードは 1 回だけ数えます)。"
                 + "題名に「論点Anki 30枚」のように書けば、ここが空でも自動で入ります。左にスワイプすると消せます。")
        }
    }

    private func deckChoices(including current: String) -> [String] {
        current.isEmpty || ankiDecks.contains(current) ? ankiDecks : ankiDecks + [current]
    }

    // MARK: - 週・月の計画とつなぐ

    private var goalSection: some View {
        Section {
            Picker("やること", selection: $draft.goalTitle) {
                Text("つながない").tag("")
                ForEach(goalGroups) { group in
                    Section(group.name) {
                        ForEach(group.goals) { goal in
                            Text("\(goal.title)(\(goal.doneCount)/\(goal.targetCount))").tag(goal.title)
                        }
                    }
                }
                // 今つながっている題名が、端末にある今週のやることに無いとき(まだ読みこめていないなど)も、選べるように残す
                if !draft.goalTitle.isEmpty && selectedGoal == nil {
                    Text("\(draft.goalTitle)(計画に見つかりません)").tag(draft.goalTitle)
                }
            }
            .pickerStyle(.navigationLink)

            if let goal = selectedGoal, goal.targetCount > 1 {
                goalBoxPicker(goal)
            }
        } header: {
            Text("週・月の計画とつなぐ")
        } footer: {
            Text(goalFooter)
        }
        .onChange(of: draft.goalTitle) {
            // ほかのやることに変えたら、選んでいた箱はやめる(箱の番号はやることごとにちがうため)
            draft.goalBoxes = []
        }
    }

    /// どの箱を埋めるか(おまかせ、または箱を選ぶ)
    private func goalBoxPicker(_ goal: WeekGoal) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("チェックしたときに埋める箱")
                .font(.subheadline)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    goalChip("おまかせ", isOn: draft.goalBoxes.isEmpty, isDone: false) {
                        draft.goalBoxes = []
                    }
                    ForEach(1...goal.targetCount, id: \.self) { box in
                        let number = goal.boxNumber(box)
                        goalChip(goal.boxLabel(box, weekdays: true),
                                 isOn: draft.goalBoxes.contains(number),
                                 isDone: goal.doneBoxes.contains(box)) {
                            draft.toggleGoalBox(number)
                        }
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private func goalChip(_ text: String, isOn: Bool, isDone: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text)
                .font(.subheadline.monospacedDigit())
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .frame(minWidth: 36)
                .foregroundStyle(isOn ? Color.white : Color.primary)
                .background(isOn ? Color.accentColor : (isDone ? Color.appDone.opacity(0.25) : Color.secondary.opacity(0.12)),
                            in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(text + (isDone ? "(できた)" : ""))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    /// 選んでいるやること(この週の計画に無ければ nil)
    private var selectedGoal: WeekGoal? {
        guard !draft.goalTitle.isEmpty else { return nil }
        return weekGoals.first { $0.title == draft.goalTitle }
    }

    /// グループ(学校・鑑定士など)ごとにまとめたやること。グループは出てきた順
    private var goalGroups: [GoalGroup] {
        var names: [String] = []
        for goal in weekGoals where !names.contains(goal.groupName) { names.append(goal.groupName) }
        return names.map { name in GoalGroup(name: name, goals: weekGoals.filter { $0.groupName == name }) }
    }

    private var goalFooter: String {
        if weekGoals.isEmpty && draft.goalTitle.isEmpty {
            return "この週の「週・月の計画」のやることが、まだ端末にありません。「ふりかえり」タブを開くと読みこまれます。"
        }
        var text = "つなぐと、この予定をチェックしたときに、そのやることの箱が埋まります(外すと戻ります)。"
        if let selectedGoal, selectedGoal.targetCount > 1 {
            text += "「おまかせ」なら、その曜日の箱か、まだの箱のいちばん小さい番号を埋めます。緑の箱はもうできた箱です。"
        }
        if original?.done == true {
            text += "\nこの予定はチェック済みです。つなぎ先を変えると、前の箱を戻して、新しいつなぎ先の箱を埋めます。"
        }
        return text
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
