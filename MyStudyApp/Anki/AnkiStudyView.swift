import SwiftUI
import UIKit
import GameController

// 勉強の画面: 表を見る → 答えを打つ → 答え合わせ(キーワードの自動判定)→ 4 つのボタンで評価。
//
// ・自動判定のボタンは太い枠で目立たせ、ふつうに押せば決まる
// ・自動判定とちがうボタンは「長押し」で選ぶ(押しまちがいで判定を変えないため)
// ・キーワードが無いカードは自動判定なし。どのボタンもふつうに押せる
// ・よくある間違い(紫)をまたして「もう一度」を押すと、くせ直しが始まる(AnkiHabitDrill):
//   次は問題文の下に正しい言葉を見せて答える → 見て答えられたら、今日のうちに言葉なしでもう 1 回
// ・問題文の右上の「問題文を直す」で、カードの表をその場で直せる(AnkiFrontEditorView)
// ・答えの下の「まちがいを登録」で、自分のまちがいと正しい言葉を入れられる(AnkiMistakeEditorView)
// ・上に 1 枚ごとの時間(答えを打つ時間 + 答えを見る時間)を出す。3 分を過ぎたら赤くなるだけで、止めたり鳴らしたりはしない
// ・そのさらに上に、この画面を続けて開いている時間(連続記録)を出す。自己ベストを超えると金色になる
//   (ほかの画面へ移る・アプリを閉じる・3 分さわらない で、ゼロに戻る)
// ・キーボード(外づけ)の 1〜4 で答えを選べる(1 もう一度 / 2 難しい / 3 正解 / 4 簡単。Anki と同じ並び)
struct AnkiStudyView: View {
    let store: AnkiStore
    /// 開いたデッキ(時間のデッキを開いたときは nil)
    var deckId: UUID? = nil
    /// 開いた時間のデッキ(= 予定の id)
    var slotId: UUID? = nil

    /// 1 枚にかける時間の目安(答えを打つ時間と、答えを見る時間の合計)。過ぎたら時間の文字を赤くする
    static let timeLimitSeconds = 180

    private enum Phase { case question, checking, answer }

    @State private var card: AnkiCard?
    @State private var phase: Phase = .question
    @State private var typed = ""
    @State private var typing = AnkiTypingStats()
    @State private var results: [AnkiKeywordResult] = []
    /// よくある間違いのうち、今回の答えでまたしたもの(紫)
    @State private var mistakeHits: [AnkiMistakes.Hit] = []
    /// 打たずに答えを見たとき、「また同じ間違いをした」と自分で押したもの
    @State private var markedMistakes: Set<UUID> = []
    /// 今回、自分で登録したまちがい(打って答えたときも、「またした」の一覧に出す)
    @State private var addedMistakes: Set<UUID> = []
    /// 「問題文を直す」で開いているカード
    @State private var editingFront: AnkiCard?
    /// 「まちがいを登録」で開いているカードと、先に入れておく正しい言葉
    @State private var mistakeForm: MistakeForm?
    /// 問題文を直していた・まちがいを登録していた時間(カードにかけた時間に入れない)
    @State private var editingMs = 0
    @State private var editingSince: Date?
    /// くせ直しの途中なら、その続き(正しい言葉を見せる番・見せない番)
    @State private var drill: AnkiHabitDrill?
    @State private var usedAI = false
    @State private var autoRating: Int?
    @State private var outcomes: [AnkiOutcome] = []
    @State private var shownAt = Date()
    @State private var checkedAt: Date?
    @State private var backgroundMs = 0
    @State private var backgroundSince: Date?
    @State private var hint: String?
    @State private var finishedCheckTick = 0
    @FocusState private var editorFocused: Bool
    /// 連続記録(この画面を続けて開いている時間)
    @State private var streak = AnkiStreak.load()
    @State private var streakNow = Date()
    @State private var streakBounce = 0
    @State private var toast: Toast?
    /// この画面が見えているか(ほかのタブにいるあいだに、アプリの出入りで数え始めないように)
    @State private var isVisible = false
    /// 「子カードに分ける」画面を開いている親
    @State private var splitParent: AnkiCard?
    /// 「穴抜きで見る」で開いているカード(今の答えと同じカードの穴抜き)
    @State private var clozeCard: AnkiCard?
    /// 正しい答えの中で、いま指で選んでいるところ(ハイライト用)
    @State private var highlightSelection: AnkiClozeWord?
    /// 「もう一度」が続いたので、子カードを作るかたずねている親
    @State private var suggestion: Suggestion?

    private struct Suggestion: Identifiable {
        let id = UUID()
        var parent: AnkiCard
        var drafts: Int
    }

    private struct MistakeForm: Identifiable {
        let id = UUID()
        var card: AnkiCard
        var correct: String
    }

    private struct Toast: Equatable, Identifiable {
        let id = UUID()
        var text: String
        var systemImage: String
        var color: Color
    }
    @Environment(\.scenePhase) private var scenePhase

    private var deck: AnkiDeck? { deckId.flatMap { store.deck(id: $0) } }
    private var slot: AnkiTimeSlot? { slotId.flatMap { store.timeSlot(id: $0) } }
    /// 円グラフの科目を決めるデッキ。時間のデッキでは、今のカードが入っているデッキ
    private var recordDeckId: UUID? { deckId ?? card?.deckId }

    var body: some View {
        Group {
            if let card, let note = store.note(for: card) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        countsHeader
                        planLabel
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            deckPathLabel(card)
                            Spacer(minLength: 0)
                            editFrontButton(card)
                        }
                        AnkiCardHTML(html: note.front)
                        if let drill { habitBox(drill) }
                        Divider()
                        if phase == .question {
                            questionArea
                        } else {
                            answerArea(note: note)
                        }
                    }
                    .padding()
                }
                .scrollDismissesKeyboard(.interactively)
                .safeAreaInset(edge: .bottom) {
                    if phase == .answer { buttons.padding(.horizontal).padding(.bottom, 6).background(.bar) }
                }
                .id(card.id)
            } else {
                finishedView
            }
        }
        .overlay(alignment: .top) {
            if let toast {
                AnkiStreakToast(text: toast.text, systemImage: toast.systemImage, color: toast.color)
                    .padding(.top, 8)
                    .allowsHitTesting(false)
                    .id(toast.id)
            }
        }
        // どこかをタップしたら「さわった」とみなす(ボタン・入力のじゃまはしない)
        .simultaneousGesture(TapGesture().onEnded { markActivity() })
        // 1 秒ごとに連続記録を進める(3 分さわっていなければゼロに戻す)
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard isVisible, !Task.isCancelled else { continue }
                let now = Date()
                handle(streak.tick(at: now))
                streakNow = now
                if streak.isRunning, Int(streak.seconds(at: now)) % 30 == 0 { streak.save() }
            }
        }
        // 今の答えと同じカードの穴抜き(「今日覚えるカード」の穴抜きと同じ。★ も同じ)
        .sheet(item: $clozeCard, onDismiss: { markActivity() }) { target in
            NavigationStack {
                AnkiTodayNewView(store: store, focusCardId: target.id)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("閉じる") { clozeCard = nil }
                        }
                    }
            }
        }
        .sheet(item: $editingFront, onDismiss: endEditing) { target in
            AnkiFrontEditorView(store: store, card: target) {
                showToast(Toast(text: "問題文を直しました", systemImage: "pencil.circle.fill", color: .appBlue))
            }
        }
        .sheet(item: $mistakeForm, onDismiss: endEditing) { form in
            AnkiMistakeEditorView(store: store, card: form.card, correct: form.correct) { mistake in
                addedMistakes.insert(mistake.id)
                markedMistakes.insert(mistake.id)
                showToast(Toast(text: "まちがいを登録しました", systemImage: "exclamationmark.bubble.fill", color: .appPurple))
            }
        }
        .sheet(item: $splitParent) { parent in
            AnkiSplitView(store: store, parent: parent) {
                // 親は休みに入るので、今のカードが親なら次へ進む
                if card?.id == parent.id { loadNext() }
            }
        }
        .alert("子カードに分けますか?", isPresented: Binding(
            get: { suggestion != nil }, set: { if !$0 { suggestion = nil } }), presenting: suggestion) { s in
            Button("子カードに分ける") { splitParent = s.parent }
            if s.drafts > 0 {
                Button("前に分けた \(s.drafts) 枚を子にする") {
                    store.useDrafts(parent: s.parent)
                    if card?.id == s.parent.id { loadNext() }
                    showToast(Toast(text: "子カード \(s.drafts) 枚を今日から出します", systemImage: "square.split.2x1",
                                    color: .appOrange))
                }
            }
            Button("キャンセル", role: .cancel) {}
        } message: { s in
            Text("「\(String(AnkiHTML.plain(store.note(for: s.parent)?.front ?? "").prefix(30)))」で「もう一度」が"
                 + "\(store.preset(forCard: s.parent).childAgainThreshold) 回続きました。小さいカードに分けて覚えると、"
                 + "覚えたあとでこのカードに戻ってきます。")
        }
        .navigationTitle(slot?.title ?? deck?.shortName ?? "Anki")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("取り消す", systemImage: "arrow.uturn.backward") { undo() }
                    .disabled(store.undoStack.isEmpty)
            }
        }
        .onAppear {
            if card == nil { loadNext() }
            // 開いているデッキを覚えておく(Anki タブの時間を円グラフに残すとき、科目を決めるのに使う)
            store.openDeckId = recordDeckId
            isVisible = true
            startStreak()
        }
        .onDisappear {
            if slotId != nil || store.openDeckId == deckId { store.openDeckId = nil }
            isVisible = false
            stopStreak()
        }
        .onChange(of: card?.id) { _, _ in
            highlightSelection = nil
            // 時間のデッキは、途中で科目が変わることがある(会計 → 民法)
            if slotId != nil, isVisible, let id = card?.deckId { store.openDeckId = id }
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active, let since = backgroundSince {
                backgroundMs += Int(Date().timeIntervalSince(since) * 1000)
                backgroundSince = nil
            } else if newPhase == .background {
                backgroundSince = Date()
            }
            // アプリを閉じたら連続記録はゼロに戻し、開き直したらまた数え始める
            guard isVisible else { return }
            // (離脱の記録は MainTabView がする。戻ったら .ankiAwayReturned が来る)
            if newPhase == .background {
                stopStreak()
            } else if newPhase == .active {
                if !streak.isRunning { startStreak() }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .ankiAwayReturned)) { note in
            guard isVisible, let away = note.userInfo?["seconds"] as? TimeInterval, away >= 60 else { return }
            showToast(Toast(text: "おかえりなさい(離脱 \(Int(away) / 60)分)", systemImage: "arrow.uturn.backward.circle",
                            color: .appOrange))
        }
    }

    // MARK: 部品

    private var countsHeader: some View {
        HStack {
            if let slot {
                AnkiCountsView(counts: AnkiQueue.counts(of: store.slotCards(slot)), current: currentKind)
            } else if let deck { AnkiCountsView(counts: store.queue().counts(for: deck), current: currentKind) }
            Spacer()
            if let card { familyLabel(card) }
            if let card, let note = store.note(for: card), note.tags.contains("leech") {
                Label("リーチ", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.appOrange)
            }
            // 3 分タイマーのすぐ上に、同じ見た目で「連続」と「自己ベスト」
            VStack(alignment: .trailing, spacing: 2) {
                AnkiStreakBar(streak: streak, now: streakNow, bounce: streakBounce)
                cardTimer
            }
        }
    }

    /// このデッキで進む予定の枚数(「予定: 論点 12/30枚」)。無ければ何も出さない
    @ViewBuilder
    private var planLabel: some View {
        if let slot {
            Label("予定: \(slot.progressText)", systemImage: "checklist")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        } else if let deckId, let line = store.planLine(forDeck: deckId) {
            Label("予定: \(line.part.text)", systemImage: "checklist")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .accessibilityLabel("予定 \(line.title) \(line.part.text)")
        }
    }

    /// このカードが入っているデッキ(「論点 › 流れ › マスター問題集」)。親デッキを選んで回していても、
    /// 「流れ」なのか「基準寄り」なのかが問題文の前にわかるように出す
    @ViewBuilder
    private func deckPathLabel(_ card: AnkiCard) -> some View {
        if let deck = store.deck(id: card.deckId) {
            Label(deck.pathText, systemImage: "folder")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel("デッキ \(deck.pathText)")
        }
    }

    /// 「問題文を直す」。答える前でも、答えを見たあとでも押せる
    private func editFrontButton(_ card: AnkiCard) -> some View {
        Button {
            editingSince = Date()
            editingFront = card
        } label: {
            Label("問題文を直す", systemImage: "pencil")
                .font(.caption.weight(.semibold))
        }
        .buttonStyle(.borderless)
        .fixedSize()
    }

    private func openMistakeForm(correct: String = "") {
        guard let card else { return }
        editingSince = Date()
        mistakeForm = MistakeForm(card: card, correct: correct)
    }

    /// 直す画面を閉じたとき。直していた時間をのぞき、まちがいを足した・消したあとの紫をつけ直す
    private func endEditing() {
        if let since = editingSince { editingMs += Int(Date().timeIntervalSince(since) * 1000) }
        editingSince = nil
        markActivity()
        if phase == .answer, let card, let note = store.note(for: card) {
            mistakeHits = findMistakes(card: card, note: note)
        }
    }

    /// 今出ているカードの種類(新規 = 青、学習中・再学習中 = 赤、復習 = 緑)。上の数のどれに下線を引くか
    private var currentKind: AnkiQueue.TodayKind? {
        guard let card else { return nil }
        switch card.state.stage {
        case .new: return .new
        case .learning, .relearning: return .learning
        case .review: return .review
        }
    }

    /// 子カードなら「子 2/3」、子のある親なら「子 3 枚: 2 枚覚えた」
    @ViewBuilder
    private func familyLabel(_ card: AnkiCard) -> some View {
        if let parentId = card.parentCardId {
            let total = store.children(of: parentId).count
            Label("子 \(card.childOrder.map { String($0) } ?? "?")/\(total)", systemImage: "square.split.2x1")
                .font(.caption).foregroundStyle(.appOrange)
        } else if let progress = store.childProgress(of: card) {
            Label("子 \(progress.total) 枚: \(progress.learned) 枚覚えた", systemImage: "square.split.2x1")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    /// このカードにかけている時間(表を出してから。アプリを閉じていた時間はのぞく)。3 分を過ぎたら赤
    private var cardTimer: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let seconds = activeMs(until: context.date) / 1000
            let over = seconds >= Self.timeLimitSeconds
            let limit = Self.timeLimitSeconds
            Label {
                Text(String(format: "%d:%02d / %d:%02d", seconds / 60, seconds % 60, limit / 60, limit % 60))
            } icon: {
                Image(systemName: over ? "timer.circle.fill" : "timer")
            }
            .font(.subheadline.monospacedDigit().weight(over ? .bold : .regular))
            .foregroundStyle(over ? Color.appRed : Color.secondary)
            .accessibilityLabel("このカードの時間 \(seconds / 60)分\(seconds % 60)秒。目安は\(limit / 60)分")
        }
    }

    private var questionArea: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("答えを打ちこんでください").font(.caption).foregroundStyle(.secondary)
            TextEditor(text: $typed)
                .focused($editorFocused)
                .frame(minHeight: 140)
                .padding(6)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.3)))
                .onChange(of: typed) { old, new in
                    typing.record(old: old, new: new, at: Date())
                    markActivity()
                }
            HStack {
                Button {
                    Task { await check() }
                } label: {
                    Label("答え合わせ", systemImage: "checkmark.circle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                Button("答えを見る") { Task { await check() } }
                    .buttonStyle(.bordered)
            }
        }
        .onAppear { editorFocused = true }
    }

    @ViewBuilder
    private func answerArea(note: AnkiNote) -> some View {
        if !typed.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("あなたの答え").font(.caption).foregroundStyle(.secondary)
                Group {
                    if phase == .answer {
                        // 正しい答えと 1 文字ずつ比べた色(緑 = 合っている、赤 = 正しい答えに無い)
                        // よくある間違いをまたしたところは紫
                        Text(Self.diffText(AnkiMistakes.mark(
                            AnkiDiff.compare(typed: typed, expected: AnkiHTML.plain(AnkiHTML.splitMemo(note.back).answer)).typed,
                            phrases: mistakeHits.filter { !$0.isMissing }.flatMap(\.phrases))))
                    } else {
                        Text(typed)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
                .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
            }
        }
        if phase == .checking {
            ProgressView("判定中…")
        }
        if phase == .answer, !mistakeHits.isEmpty {
            mistakeBox
        }
        if phase == .answer {
            let possible = possibleMistakes(note: note)
            if !possible.isEmpty { mistakeChooser(possible) }
        }
        if !results.isEmpty {
            AnkiFlowLayout(spacing: 6) {
                ForEach(results) { r in keywordChip(r) }
            }
        }
        if phase == .answer {
            // 📝 のメモは答えに出さない(下の「解説」の枠に出す。store.explanation)
            let parts = AnkiHTML.splitMemo(note.back)
            if typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                answerHeader("正しい答え")
                // 数式の中には色をつけない(式が読めなくなるため)
                answerHTML(note: note, AnkiMath.protecting(parts.answer, { html in
                    AnkiHighlight.html(
                        html,
                        found: results.filter(\.found).map(\.keyword),
                        missing: results.filter { !$0.found }.map(\.keyword))
                }))
            } else {
                // Anki の「入力して答える」と同じように、打てたところ = 緑、抜けたところ = 赤
                let missed = mistakeHits.filter(\.isMissing).flatMap(\.phrases)
                answerHeader(missed.isEmpty ? "正しい答え(緑 = 打てた / 赤 = 抜けた)"
                                            : "正しい答え(緑 = 打てた / 赤 = 抜けた / 紫 = いつも抜ける)")
                answerHTML(note: note, AnkiMath.protecting(parts.answer, { AnkiDiff.markHTML($0, typed: typed, mistakes: missed) }))
            }
            // 解説(出典・考え方など)。答えの下の別の枠。採点・色・ハイライトには使わない
            if let card {
                AnkiExplanationView(html: store.explanation(for: card))
            }
            highlightControls(note: note)
            // 小さい画面では入りきらないので、折り返す
            AnkiFlowLayout(spacing: 8) {
                Button {
                    openMistakeForm()
                } label: {
                    Label("まちがいを登録", systemImage: "exclamationmark.bubble")
                        .font(.subheadline)
                }
                .buttonStyle(.bordered)
                .tint(.appPurple)
                if let card {
                    lookupButton(card: card)
                }
                if store.supportsChildren, let card, !card.isChild {
                    Button {
                        splitParent = card
                    } label: {
                        Label("子カードに分ける", systemImage: "scissors")
                            .font(.subheadline)
                    }
                    .buttonStyle(.bordered)
                    .tint(.appOrange)
                }
            }
        }
    }

    // MARK: あとで調べる

    /// 「あとで調べる」のしるしをつける・外す(答えのボタンはいつもどおり押す)
    /// つけたカードは、説明が入るまで出ない。Anki タブの上の「あとで調べる」に並ぶ
    private func lookupButton(card: AnkiCard) -> some View {
        let marked = store.isWaitingForExplanation(cardId: card.id)
        return Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            store.setLookup(cardId: card.id, on: !marked)
            if !marked {
                showToast(Toast(text: "このあと、説明が入るまで出しません", systemImage: "bookmark.fill", color: .appBlue))
            }
        } label: {
            Label(marked ? "あとで調べる ✓" : "あとで調べる",
                  systemImage: marked ? "bookmark.fill" : "bookmark")
                .font(.subheadline)
        }
        .buttonStyle(.bordered)
        .tint(marked ? .appBlue : .secondary)
        .accessibilityLabel(marked ? "あとで調べるのしるしを外す" : "あとで調べるのしるしをつける")
    }

    // MARK: 答えのハイライト(気をつけようと思ったところ)

    /// 正しい答え。指でなぞって選ぶと、黄色のハイライトをつけられる(次にこのカードが出たときも残る)
    private func answerHTML(note: AnkiNote, _ answer: String) -> some View {
        AnkiCardHTML(html: AnkiAnswerHighlight.wrap(answer),
                     script: AnkiAnswerHighlight.state(store.answerHighlights(noteId: note.id)),
                     onSelection: { word in highlightSelection = word },
                     onHighlightMenu: { addHighlight(note: note) })
    }

    private func addHighlight(note: AnkiNote) {
        guard let word = highlightSelection else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        store.setAnswerHighlight(noteId: note.id, word: word, on: true)
        highlightSelection = nil
    }

    /// 「選んだところをハイライト」と、つけたハイライトの一覧(✕ で消す)
    @ViewBuilder
    private func highlightControls(note: AnkiNote) -> some View {
        let marks = store.answerHighlights(noteId: note.id)
        if let selection = highlightSelection {
            let already = marks.contains(selection)
            Button {
                if already {
                    store.setAnswerHighlight(noteId: note.id, word: selection, on: false)
                    highlightSelection = nil
                } else {
                    addHighlight(note: note)
                }
            } label: {
                Label(already ? "選んだところのハイライトを消す" : "選んだところをハイライト",
                      systemImage: "highlighter")
                    .font(.subheadline.weight(.semibold))
            }
            .buttonStyle(.borderedProminent)
            .tint(Color(hex: 0xFFC94D))
            .foregroundStyle(.black)
            Button {
                openMistakeForm(correct: selection.word)
            } label: {
                Label("選んだところをまちがえた(登録する)", systemImage: "exclamationmark.bubble")
                    .font(.subheadline)
            }
            .buttonStyle(.bordered)
            .tint(.appPurple)
        } else if marks.isEmpty {
            Text("気をつけたいところは、答えを指でなぞって選ぶとハイライトできます(次にこのカードが出たときも残ります)")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        if !marks.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("ハイライト(前に気をつけようと思ったところ。✕ で消す)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                AnkiFlowLayout(spacing: 6) {
                    ForEach(marks, id: \.self) { mark in
                        Button {
                            store.setAnswerHighlight(noteId: note.id, word: mark, on: false)
                        } label: {
                            Label(mark.word.count > 24 ? String(mark.word.prefix(24)) + "…" : mark.word,
                                  systemImage: "xmark")
                                .font(.footnote)
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(Capsule().fill(Color.appYellow.opacity(0.3)))
                                .foregroundStyle(.primary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(mark.word) のハイライトを消す")
                    }
                }
            }
        }
    }

    /// 「正しい答え」の見出し。右に「穴抜きで見る」(このカードの答えを穴抜きにして確かめる)
    private func answerHeader(_ title: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            if let card {
                Button {
                    clozeCard = card
                } label: {
                    Label("穴抜きで見る", systemImage: "rectangle.dashed")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderless)
                .accessibilityHint("このカードの答えを穴抜きにして、穴を押して答え合わせできます")
            }
        }
    }

    /// 比べた結果を、色つきの文にする
    static func diffText(_ segments: [AnkiDiff.Segment]) -> AttributedString {
        var result = AttributedString()
        for segment in segments {
            var piece = AttributedString(segment.text)
            switch segment.kind {
            case .good:
                piece.backgroundColor = Color.appGreen.opacity(0.28)
            case .bad, .missing:
                piece.backgroundColor = Color.appRed.opacity(0.28)
                piece.foregroundColor = .appRed
            case .mistake:
                piece.backgroundColor = Color.appPurple.opacity(0.38)
            case .plain:
                break
            }
            result += piece
        }
        return result
    }

    /// 「よくある間違い」をまたしたときの説明(紫の枠)。採点は変えない
    private var mistakeBox: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("よくある間違い(紫のところ)", systemImage: "exclamationmark.bubble.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.appPurple)
            ForEach(mistakeHits) { hit in
                VStack(alignment: .leading, spacing: 2) {
                    Text(Self.mistakeText(hit))
                        .font(.subheadline)
                    if let note = hit.mistake.note {
                        Text(note).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(Color.appPurple.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .combine)
    }

    private var isUntyped: Bool { typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private func possibleMistakes(note: AnkiNote) -> [AnkiMistake] {
        guard let card else { return [] }
        let possible = AnkiMistakes.possible(answer: AnkiHTML.plain(AnkiHTML.splitMemo(note.back).answer),
                                             mistakes: store.mistakes(for: card))
        if isUntyped { return possible }
        // 打って答えたときは、アプリが紫にしなかったもののうち、今自分で登録した分だけ
        let hits = Set(mistakeHits.map(\.id))
        return possible.filter { addedMistakes.contains($0.id) && !hits.contains($0.id) }
    }

    /// 打った答えの中の「よくある間違い」
    private func findMistakes(card: AnkiCard, note: AnkiNote) -> [AnkiMistakes.Hit] {
        AnkiMistakes.hits(typed: typed, answer: AnkiHTML.plain(AnkiHTML.splitMemo(note.back).answer),
                          mistakes: store.mistakes(for: card), reading: AnkiReading.hiragana)
    }

    /// 打たずに答えを見たときは、アプリには間違いがわからない。またした間違いを自分で押してもらう
    /// (打って答えたときは、今自分で登録した分だけが出る)
    private func mistakeChooser(_ mistakes: [AnkiMistake]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("よくある間違い。またしたら押してください", systemImage: "exclamationmark.bubble")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.appPurple)
            ForEach(mistakes) { mistake in
                let on = markedMistakes.contains(mistake.id)
                Button {
                    markActivity()
                    if on { markedMistakes.remove(mistake.id) } else { markedMistakes.insert(mistake.id) }
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: on ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(.appPurple)
                        Text(Self.choiceText(mistake))
                            .font(.subheadline)
                            .foregroundStyle(Color.primary)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(8)
        .background(Color.appPurple.opacity(markedMistakes.isEmpty ? 0.06 : 0.12), in: RoundedRectangle(cornerRadius: 8))
    }

    private static func choiceText(_ mistake: AnkiMistake) -> String {
        if mistake.kind == "missing" { return "「\(mistake.text)」が抜けた" }
        let correct = mistake.correct.map { "→ 正しくは「\($0)」" } ?? ""
        return "「\(mistake.text)」と答えた\(correct)"
    }

    /// くせ直し: 問題文の下に出す、正しい言葉(見せない番なら、そのことだけを知らせる)
    @ViewBuilder
    private func habitBox(_ drill: AnkiHabitDrill) -> some View {
        if drill.round == .show {
            VStack(alignment: .leading, spacing: 6) {
                Label("くせ直し。この言葉を使って答える", systemImage: "wand.and.stars")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.appPurple)
                // 答えに出てくる順(前の回の言葉に、今回の言葉を足していることがあるため、ここで並べる)
                let words = AnkiMistakes.inAnswerOrder(drill.words, answer: card.map(store.answerText(for:)) ?? "") { $0 }
                ForEach(words, id: \.self) { word in
                    Text(word).font(.title3.weight(.bold)).foregroundStyle(.appPurple)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(Color.appPurple.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            .accessibilityElement(children: .combine)
        } else {
            Label("くせ直し。今度は正しい言葉なしで答える", systemImage: "eye.slash")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.appPurple)
        }
    }

    private static func mistakeText(_ hit: AnkiMistakes.Hit) -> String {
        let words = hit.phrases.map { "「\($0)」" }.joined()
        if hit.isMissing { return "\(words)が抜けています" }
        return hit.mistake.correct.map { "\(words)→ 正しくは「\($0)」" } ?? "\(words)とは書いてありません"
    }

    private func keywordChip(_ r: AnkiKeywordResult) -> some View {
        let color: Color = r.found ? .appGreen : (r.required ? .appRed : .appGray)
        let icon = r.found ? "checkmark" : "xmark"
        let how: String = switch r.method {
        case "reading": "(読み)"
        case "spelling": "(表記)"
        case "alias": "(言いかえ)"
        case "ai": "(AI)"
        default: ""
        }
        return Label(r.keyword + how, systemImage: icon)
            .font(.footnote)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(color.opacity(0.18), in: Capsule())
            .foregroundStyle(color == .appGray ? Color.secondary : color)
    }

    private var buttons: some View {
        VStack(spacing: 4) {
            if let hint {
                Text(hint).font(.caption).foregroundStyle(.secondary)
            } else if autoRating != nil {
                Text("自動判定のボタンは太い枠。ほかのボタンは長押しで選べます")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                ForEach(outcomes, id: \.rating) { o in
                    ratingButton(o)
                }
            }
        }
        .background(keyboardShortcuts)
    }

    /// 外づけキーボードの 1〜4 で答える(見えないボタンに、数字のキーを割り当てる)。
    /// キーを押すのは押しまちがいになりにくいので、自動判定とちがうボタンも長押しなしで選べる
    private var keyboardShortcuts: some View {
        ZStack {
            ForEach(outcomes, id: \.rating) { o in
                Button("") { answerByKey(o) }
                    .keyboardShortcut(KeyEquivalent(Character(String(o.rating))), modifiers: [])
            }
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
    }

    /// 外づけキーボードがつながっているか(ボタンにキーの数字を出すかどうか)
    private var hasHardwareKeyboard: Bool { GCKeyboard.coalesced != nil }

    private func ratingButton(_ o: AnkiOutcome) -> some View {
        let names = ["もう一度", "難しい", "正解", "簡単"]
        let colors: [Color] = [.appRed, .appOrange, .appGreen, .appBlue]
        let isAuto = autoRating == o.rating
        return VStack(spacing: 2) {
            Text(o.label).font(.caption2).foregroundStyle(.secondary)
            Text(names[o.rating - 1]).font(.subheadline.weight(.semibold))
        }
        .frame(maxWidth: .infinity, minHeight: 52)
        .overlay(alignment: .topLeading) {
            if hasHardwareKeyboard {
                // キーボードのどの数字か
                Text("\(o.rating)")
                    .font(.caption2.monospacedDigit().weight(.bold))
                    .foregroundStyle(colors[o.rating - 1].opacity(0.7))
                    .padding(5)
            }
        }
        .foregroundStyle(colors[o.rating - 1])
        .background(colors[o.rating - 1].opacity(isAuto ? 0.22 : 0.1), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(colors[o.rating - 1], lineWidth: isAuto ? 3 : 0))
        .contentShape(Rectangle())
        .onTapGesture {
            if let autoRating, autoRating != o.rating {
                hint = "自動判定とちがうボタンは、長押しで選んでください"
            } else {
                answer(o)
            }
        }
        .onLongPressGesture(minimumDuration: 0.45) {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            answer(o)
        }
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("\(names[o.rating - 1])、\(o.label)")
    }

    private var finishedView: some View {
        let next = slot.map { store.queue().nextLearningDue(inSlot: $0.parts) }
            ?? deck.flatMap { store.queue().nextLearningDue(in: $0) }
        return ContentUnavailableView {
            Label(slotId == nil ? "今日はおしまい" : "この時間の分はおしまい", systemImage: "checkmark.seal")
        } description: {
            if slotId != nil, slot == nil {
                Text("予定が入れ直されました。前の画面にもどって、新しい時間のデッキを開いてください。")
            } else if let next {
                Text("学習中のカードが \(next.formatted(date: .omitted, time: .shortened)) にまた出ます。")
            } else if slotId != nil {
                Text("この予定のカードは終わりました。お疲れさまでした。")
            } else {
                Text("このデッキの今日の分は終わりました。お疲れさまでした。")
            }
        }
        // 学習中のカードの時刻が来たら、また出す
        .task(id: finishedCheckTick) {
            try? await Task.sleep(for: .seconds(15))
            if nextCard() != nil {
                loadNext()
            } else {
                finishedCheckTick += 1
            }
        }
    }

    // MARK: 動き

    private func loadNext() {
        show(nextCard())
    }

    private func nextCard() -> AnkiCard? {
        if let slotId { return store.nextSlotCard(slotId: slotId) }
        return deck.flatMap { store.queue().nextCard(in: $0) }
    }

    private func show(_ next: AnkiCard?) {
        card = next
        outcomes = next.map(store.outcomes(for:)) ?? []
        phase = .question
        typed = ""
        typing = AnkiTypingStats()
        results = []
        mistakeHits = []
        markedMistakes = []
        addedMistakes = []
        editingMs = 0
        editingSince = nil
        drill = next.flatMap(store.habitDrill(for:))
        usedAI = false
        autoRating = nil
        checkedAt = nil
        hint = nil
        backgroundMs = 0
        shownAt = Date()
    }

    private func check() async {
        guard let card, let note = store.note(for: card) else { return }
        markActivity()
        editorFocused = false
        checkedAt = Date()
        phase = .checking
        let keywords = store.keywords(for: card)
        var judged = AnkiJudge.judge(typed: typed, keywords: keywords, reading: AnkiReading.hiragana)
        // 見つからなかった「ふつう」のキーワードは、端末の AI にも聞く(3 秒まで)。
        // ただし、キーワードの字の半分以上が打てているときだけ(ほとんど書けていないのに「言いかえ」とされないように)
        let askAI: [Int] = judged.indices.filter { i in
            !judged[i].found
                && keywords.first { $0.text == judged[i].keyword }?.match != "exact"
                && AnkiJudge.closeEnoughForAI(typed: typed, keyword: judged[i].keyword)
        }
        if !askAI.isEmpty,
           let answers = await AnkiAIJudge.check(typed: typed, keywords: askAI.map { judged[$0].keyword },
                                                  back: AnkiHTML.splitMemo(note.back).answer) {
            usedAI = true
            for i in askAI where answers[judged[i].keyword] == true {
                judged[i].found = true
                judged[i].method = "ai"
            }
        }
        // 判定のあいだに別のカードへ移っていたら、何もしない
        guard self.card?.id == card.id else { return }
        results = judged
        mistakeHits = findMistakes(card: card, note: note)
        autoRating = AnkiJudge.autoRating(judged, elapsedMs: activeMs(until: checkedAt ?? Date()),
                                          slowMs: store.slowThresholdMs)
        phase = .answer
    }

    private func activeMs(until date: Date) -> Int {
        max(Int(date.timeIntervalSince(shownAt) * 1000) - backgroundMs - editingMs, 0)
    }

    private func answer(_ outcome: AnkiOutcome) {
        guard let card, phase == .answer else { return }
        let now = Date()
        markActivity(at: now)
        var details = AnkiAnswerDetails(typedText: typed, keywordResults: results, usedAI: usedAI, autoRating: autoRating)
        details.msToFirstInput = typing.firstInputAt.map { Int($0.timeIntervalSince(shownAt) * 1000) }
        details.msToCheck = checkedAt.map { Int($0.timeIntervalSince(shownAt) * 1000) }
        details.msAnswerShown = checkedAt.map { Int(now.timeIntervalSince($0) * 1000) }
        details.msTotal = activeMs(until: now)
        details.msBackground = backgroundMs
        details.typing = typing
        details.habitWords = AnkiHabitDrill.words(
            for: mistakeHits.map(\.mistake) + store.mistakes(for: card).filter { markedMistakes.contains($0.id) })
        let event = store.answer(card: card, outcome: outcome, details: details)
        let previousDrill = drill
        let nextDrill = store.card(id: card.id).flatMap(store.habitDrill(for:))
        loadNext()
        switch event {
        case .suggestChildren(let parentId, let drafts):
            if let parent = store.card(id: parentId) { suggestion = Suggestion(parent: parent, drafts: drafts) }
        case .childrenWoken(let count):
            showToast(Toast(text: "子カード \(count) 枚を今日だけもう1回出します(このカードは明日)",
                            systemImage: "square.split.2x1", color: .appOrange))
        case .parentReturns:
            showToast(Toast(text: "子を全部覚えました。元のカードが明日もどります", systemImage: "arrow.uturn.left.circle.fill",
                            color: .appGreen))
        case .recheckDone:
            showToast(Toast(text: "子をもう1回、全部言えました。明日は元のカードが出ます",
                            systemImage: "arrow.uturn.left.circle.fill", color: .appGreen))
        case nil:
            showHabitToast(from: previousDrill, to: nextDrill, rating: outcome.rating)
        }
    }

    /// くせ直しが進んだことを知らせる
    private func showHabitToast(from previous: AnkiHabitDrill?, to next: AnkiHabitDrill?, rating: Int) {
        if next?.round == .show, rating == 1 {
            showToast(Toast(text: "くせ直し: 次は正しい言葉を見て答えます", systemImage: "wand.and.stars", color: .appPurple))
        } else if next?.round == .hidden, previous?.round == .show {
            showToast(Toast(text: "くせ直し: 今日もう1回、言葉なしで出ます", systemImage: "eye.slash", color: .appPurple))
        } else if previous?.round == .hidden, next == nil {
            showToast(Toast(text: "くせ直し: 正しい言葉なしで言えました", systemImage: "checkmark.seal.fill", color: .appGreen))
        }
    }

    private func undo() {
        markActivity()
        if let restored = store.undo() {
            show(restored)
        }
    }

    /// キーボードの数字で答えた
    private func answerByKey(_ outcome: AnkiOutcome) {
        guard phase == .answer else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        answer(outcome)
    }

    // MARK: 連続記録

    private func startStreak(at now: Date = Date()) {
        streak = AnkiStreak.load(now: now)
        handle(streak.activity(at: now))
        streakNow = now
    }

    private func stopStreak(at now: Date = Date()) {
        streak.stop(at: now)
        streak.save()
        streakNow = now
    }

    /// さわった・打った・答えた(3 分さわらないとゼロに戻るので、そのたびに覚える)
    private func markActivity(at now: Date = Date()) {
        guard isVisible else { return }
        handle(streak.activity(at: now))
        streakNow = now
    }

    /// 節目・ベスト更新を、ふるえと知らせで伝える
    private func handle(_ events: [AnkiStreak.Event]) {
        guard let event = events.last(where: { if case .idleReset = $0 { return false } else { return true } })
                ?? events.last
        else { return }
        let notifier = UINotificationFeedbackGenerator()
        switch event {
        case .enteredGraph:
            notifier.notificationOccurred(.success)
            showToast(Toast(text: "円グラフ入り!", systemImage: "chart.pie.fill", color: .appBlue))
        case .milestone(let seconds):
            notifier.notificationOccurred(.success)
            showToast(Toast(text: "\(AnkiStreak.milestoneText(seconds)) 連続!", systemImage: "flame.fill",
                            color: AnkiStreakBar.color(level: AnkiStreak.level(seconds))))
        case .newBest:
            UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
            notifier.notificationOccurred(.success)
            showToast(Toast(text: "自己ベスト更新!", systemImage: "crown.fill", color: .appOrange))
        case .newTodayBest:
            notifier.notificationOccurred(.success)
            showToast(Toast(text: "今日のベスト更新!", systemImage: "star.fill", color: .appPurple))
        case .idleReset(let length):
            notifier.notificationOccurred(.warning)
            showToast(Toast(text: "3分さわらなかったのでリセット(\(AnkiStreak.clock(length)))",
                            systemImage: "arrow.counterclockwise", color: .appGray))
        }
        streakBounce += 1
        streak.save()
    }

    private func showToast(_ next: Toast) {
        withAnimation(.spring(duration: 0.4, bounce: 0.5)) { toast = next }
        let id = next.id
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.5))
            if toast?.id == id {
                withAnimation(.easeOut(duration: 0.3)) { toast = nil }
            }
        }
    }
}

/// 横にならべて、入りきらなければ次の行へ折り返す(キーワードのチップ用)
struct AnkiFlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0; y += rowHeight + spacing; rowHeight = 0
            }
            x += size.width + spacing
            maxX = max(maxX, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: proposal.width ?? maxX, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX; y += rowHeight + spacing; rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
