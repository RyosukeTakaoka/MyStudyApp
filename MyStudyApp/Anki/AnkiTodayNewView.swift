import SwiftUI

// 「今日覚えるカード」: その日に出るカード(新規・学習中・復習の全部)を、Anki を始める前にまとめて覚える画面。
// Anki タブのデッキ一覧のいちばん上から開く。
// 見せ方は 2 つで、上で切りかえる:
//   全文   … 裏の答えをそのまま読む(区切って何も見ずに言う、のインプット用)
//   穴抜き … 漢字・カタカナの言葉を穴にする。言ってから穴を押すと、その答えが見える(答え合わせ)
// 勉強の画面(全文を打って答える方)の「穴抜きで見る」からは、そのカード 1 枚の穴抜きだけを出す(focusCardId)
struct AnkiTodayRoute: Hashable {}

struct AnkiTodayNewView: View {
    let store: AnkiStore
    /// これがあると、そのカード 1 枚だけを穴抜きで出す(勉強の画面の「穴抜きで見る」から開いたとき)。
    /// ★ はノートにつくので、「今日覚えるカード」の一覧と同じ ★ が見える・つけられる
    var focusCardId: UUID? = nil
    /// これがあると、そのカードだけを出す(時間のデッキの「先に覚える」から開いたとき)
    var onlyCardIds: Set<UUID>? = nil

    enum Mode: String, CaseIterable, Identifiable {
        case full, cloze
        var id: String { rawValue }
        var title: String {
            switch self {
            case .full: "全文"
            case .cloze: "穴抜き"
            }
        }
    }

    struct Item: Identifiable {
        let id: UUID          // カードの id
        let noteId: UUID      // ★ はノートの言葉につける
        let deckPath: String  // 子デッキまでの名前(「論点 › 流れ › マスター問題集」)
        let front: String     // 表(文字だけ)
        let frontHTML: String // 表(HTML)。数式・表・画像があるときはこちらを WebView で出す
        let back: String      // 裏の答え(文字だけ。メモは入れない)
        let backHTML: String  // 文字にすると空になるとき(画像だけのカードなど)用
        /// 裏に数式があるカードだけ、WebView(KaTeX)の穴抜きにする。その HTML(穴の候補を全部入れたもの)
        let mathHTML: String?
        /// 解説(HTML)。子カードで自分の解説が無いときは親の解説。裏の下の別の枠に出すだけ(穴抜きには使わない)
        let explanation: String
        let kind: AnkiQueue.TodayKind
        let subject: String   // いちばん上のデッキの名前(鑑定評価基準・民法・経済・会計・論点 など)
        /// 字数(式は、見た目に近い短い形で数える)
        let length: Int
        var isLong: Bool { length >= 120 }
        var frontNeedsWeb: Bool { AnkiMath.needsWebView(frontHTML) }
    }

    @AppStorage("anki.today.mode") private var modeRaw = Mode.cloze.rawValue
    /// 穴の量 1 = 少なめ、2 = ふつう、3 = 全部、4 = ハイライト(勉強の画面でハイライトしたところだけ)
    @AppStorage("anki.today.clozeAmount") private var clozeAmount = 2

    @State private var items: [Item] = []
    @State private var dayKey = ""
    @State private var done: Set<UUID> = []
    @State private var revealed: [UUID: Set<Int>] = [:]
    @State private var showDone = false
    /// 「問題文を直す」で開いているカード
    @State private var editing: AnkiCard?
    // しぼり込みは、画面を閉じても、アプリを終わらせても残るように、この端末に記憶する(ほかの端末とは共有しない)
    /// nil = 全部、それ以外はその種類だけ出す
    @AppStorage("anki.today.kind") private var filter: AnkiQueue.TodayKind?
    /// nil = 全科目、それ以外はその科目(いちばん上のデッキ)だけ出す
    @AppStorage("anki.today.subject") private var subjectFilter: String?
    /// true なら、★(苦手マーク)のあるカードだけ出す
    @AppStorage("anki.today.onlyMarked") private var onlyMarked = false
    /// true なら、Anki で今日の分がもう終わったカード(今日答えて、今日はもう出ない)を出さない
    @AppStorage("anki.today.hideFinished") private var hideFinished = false
    /// Anki で今日の分がもう終わったカード(画面を開いたときに数える)
    @State private var finishedInAnki: Set<UUID> = []

    /// 1 枚だけの穴抜き(勉強の画面から開いた)か
    private var isFocus: Bool { focusCardId != nil }
    /// 1 枚だけのときは、いつも穴抜き(全文はいま勉強の画面で見たところなので)
    private var mode: Mode { isFocus ? .cloze : (Mode(rawValue: modeRaw) ?? .cloze) }
    private var shownItems: [Item] {
        // 1 枚だけのときは、しぼり込みをかけない(今日終わったカードでも出す)
        if isFocus || onlyCardIds != nil { return items }
        return items.filter { item in
            (filter.map { item.kind == $0 } ?? true) && (subjectFilter.map { item.subject == $0 } ?? true)
                && (!onlyMarked || !store.clozeMarks(noteId: item.noteId).isEmpty)
                && (!hideFinished || !finishedInAnki.contains(item.id))
        }
    }
    /// 「今日終わったカードを除く」だけをかけたカード(メニューの数字は、これで数える)
    private var baseItems: [Item] {
        hideFinished && onlyCardIds == nil ? items.filter { !finishedInAnki.contains($0.id) } : items
    }
    /// 科目の一覧(出てくる順)。記憶している科目は、今日のカードが無くても「0」で出す(何を選んでいるか分かるように)
    private var subjects: [String] {
        var seen = Set<String>()
        return (items.map(\.subject) + [subjectFilter].compactMap { $0 }).filter { seen.insert($0).inserted }
    }
    private var isFiltering: Bool { filter != nil || subjectFilter != nil || onlyMarked || hideFinished }

    private func clearFilters() {
        filter = nil
        subjectFilter = nil
        onlyMarked = false
        hideFinished = false
    }
    private var pending: [Item] { shownItems.filter { !done.contains($0.id) } }
    private var finished: [Item] { shownItems.filter { done.contains($0.id) } }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if isFocus {
                    Text("穴に入る言葉を言ってから、穴を押して答え合わせ。苦手な穴は、開けたときに下に出る言葉を押すと ★ がつきます(「今日覚えるカード」と同じ ★ です)。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    header
                }
                if items.isEmpty, isFocus {
                    ContentUnavailableView("このカードは穴抜きにできません",
                                           systemImage: "rectangle.dashed",
                                           description: Text("答えに文字が無いカード(画像だけなど)です。"))
                } else if items.isEmpty {
                    ContentUnavailableView("今日出るカードはありません",
                                           systemImage: "checkmark.seal",
                                           description: Text("新規も復習も、今日の分はありません。"))
                } else if shownItems.isEmpty {
                    // 前に選んだしぼり込みが残っていて、今日は当てはまるカードが無いとき
                    ContentUnavailableView {
                        Label("当てはまるカードはありません", systemImage: "line.3.horizontal.decrease.circle")
                    } description: {
                        Text("しぼり込み「\(filterLabel)」に当てはまるカードは、今はありません。")
                    } actions: {
                        Button("しぼり込みを外す") { clearFilters() }
                            .buttonStyle(.bordered)
                    }
                }
                ForEach(pending) { item in cardView(item) }
                if !finished.isEmpty {
                    DisclosureGroup(isExpanded: $showDone) {
                        VStack(spacing: 12) {
                            ForEach(finished) { item in cardView(item) }
                        }
                        .padding(.top, 8)
                    } label: {
                        Label("覚えた \(finished.count)枚", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.appGreen)
                    }
                }
            }
            .padding()
        }
        .safeAreaInset(edge: .top) { controls }
        .navigationTitle(isFocus ? "穴抜き" : "今日覚えるカード")
        .navigationBarTitleDisplayMode(.inline)
        .environment(\.openURL, OpenURLAction { url in
            handleClozeURL(url) ? .handled : .systemAction
        })
        .onAppear { load() }
        .sheet(item: $editing) { card in
            AnkiFrontEditorView(store: store, card: card) { load() }
        }
    }

    // MARK: 上の切りかえ

    private var controls: some View {
        VStack(spacing: 6) {
            if !isFocus {
                Picker("見せ方", selection: $modeRaw) {
                    ForEach(Mode.allCases) { Text($0.title).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
            }
            if mode == .cloze {
                HStack(spacing: 8) {
                    Spacer()
                    Menu {
                        Picker("穴の量", selection: $clozeAmount) {
                            Text("少なめ").tag(1)
                            Text("ふつう").tag(2)
                            Text("全部").tag(3)
                            Text("ハイライト").tag(4)
                        }
                    } label: {
                        Label("穴の量: " + ["少なめ", "ふつう", "全部", "ハイライト"][min(max(clozeAmount, 1), 4) - 1],
                              systemImage: "slider.horizontal.3")
                            .font(.caption.weight(.semibold))
                    }
                }
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("今日出る \(shownItems.count)枚")
                    .font(.headline)
                Spacer()
                if onlyCardIds == nil {
                Menu {
                    Section("種類") {
                        Picker("種類", selection: $filter) {
                            Text("全部の種類").tag(AnkiQueue.TodayKind?.none)
                            ForEach([AnkiQueue.TodayKind.new, .learning, .review], id: \.self) { kind in
                                Text("\(kind.title) \(baseItems.filter { $0.kind == kind }.count)").tag(Optional(kind))
                            }
                        }
                    }
                    Section("Anki の進み") {
                        Toggle("今日終わったカードを除く(\(items.filter { finishedInAnki.contains($0.id) }.count)枚)",
                               isOn: $hideFinished)
                    }
                    Section("苦手マーク") {
                        Toggle("★ のあるカードだけ(\(baseItems.filter { !store.clozeMarks(noteId: $0.noteId).isEmpty }.count)枚)",
                               isOn: $onlyMarked)
                    }
                    Section("科目") {
                        Picker("科目", selection: $subjectFilter) {
                            Text("全部の科目").tag(String?.none)
                            ForEach(subjects, id: \.self) { subject in
                                Text("\(subject) \(baseItems.filter { $0.subject == subject }.count)").tag(Optional(subject))
                            }
                        }
                    }
                } label: {
                    Label(filterLabel, systemImage: isFiltering
                          ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                        .font(.subheadline.weight(.semibold))
                }
                }
            }
            HStack {
                Text(kindSummary)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer()
                Text("覚えた \(finished.count)/\(shownItems.count)")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            ProgressView(value: Double(finished.count), total: Double(max(shownItems.count, 1)))
                .tint(.appGreen)
            Text(tip)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    /// しぼりこみボタンの文字(「全部」「民法・復習」など)
    private var filterLabel: String {
        let parts = [hideFinished ? "終わった分を除く" : nil, onlyMarked ? "★" : nil, subjectFilter, filter?.title]
            .compactMap { $0 }
        return parts.isEmpty ? "全部" : parts.joined(separator: "・")
    }

    /// 「新規 5・学習中 3・復習 40」(しぼった科目の中で数える)
    private var kindSummary: String {
        // 時間のデッキから開いたときは、記憶しているしぼり込みをかけない
        let subject = onlyCardIds == nil ? subjectFilter : nil
        let shown = baseItems.filter { item in subject.map { item.subject == $0 } ?? true }
        return [AnkiQueue.TodayKind.new, .learning, .review]
            .map { kind in "\(kind.title) \(shown.filter { $0.kind == kind }.count)" }
            .joined(separator: "・")
    }

    private var tip: String {
        switch mode {
        case .full:
            "40〜60字ずつ区切って読み、目をはなして言う。つなげて言えたら全文を言う。長いカードが先です。"
        case .cloze:
            "穴に入る言葉を言ってから、穴を押して答え合わせ。もう一度押すと隠れます。苦手だと思った穴は、開けたときに下に出る言葉を押して ★ をつけると、次にこのカードが出たときも ★ つきの穴になります(★ を外すときも、その穴を開けてから押します)。"
        }
    }

    // MARK: カード 1 枚

    private func cardView(_ item: Item) -> some View {
        let isDone = done.contains(item.id)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(item.kind.title)
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Capsule().fill(Self.color(item.kind).opacity(0.18)))
                    .foregroundStyle(Self.color(item.kind))
                if item.isLong {
                    Text("長い")
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(Color.appOrange.opacity(0.2)))
                        .foregroundStyle(.appOrange)
                }
                Text("\(item.length)字")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                let markCount = store.clozeMarks(noteId: item.noteId).count
                if markCount > 0 {
                    Text("★\(markCount)")
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(Color.appOrange.opacity(0.2)))
                        .foregroundStyle(.appOrange)
                }
                Spacer()
                // 「覚えた」は「今日覚えるカード」の一覧のチェック。1 枚だけのときは出さない
                if !isFocus {
                    Button {
                        withAnimation { setDone(item.id, !isDone) }
                    } label: {
                        Label("覚えた", systemImage: isDone ? "checkmark.circle.fill" : "circle")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(isDone ? Color.appGreen : Color.secondary)
                    }
                    .buttonStyle(.borderless)
                }
            }
            // どのデッキのカードか(「論点 › 流れ › …」。長いので問題文のすぐ上に 1 行とる)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Label(item.deckPath, systemImage: "folder")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("直す", systemImage: "pencil") { editing = store.card(id: item.id) }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.borderless)
                    .fixedSize()
                    .accessibilityLabel("問題文を直す")
            }
            if item.frontNeedsWeb {
                // 数式・表・画像のある表は、HTML のまま(太字の見出しらしさは残す)
                AnkiCardHTML(html: "<div style=\"font-weight:600\">\(item.frontHTML)</div>", fontSize: Self.bodySize)
            } else {
                Text(item.front)
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            if item.back.isEmpty {
                AnkiCardHTML(html: item.backHTML)
            } else if let html = item.mathHTML {
                // 数式のあるカード: 全文も穴抜きも同じ WebView。切りかえ・穴の開け閉め・★ は JavaScript で見た目だけ変える
                VStack(alignment: .leading, spacing: 8) {
                    AnkiCardHTML(html: html, script: mathState(item), fontSize: Self.bodySize,
                                 onCloze: { url in handleClozeURL(url) })
                    if mode == .cloze {
                        clozeFooter(item)
                        noHighlightNote(item)
                    }
                }
            } else {
                switch mode {
                case .full:
                    Text(fullText(item))
                        .font(.body)
                        .lineSpacing(4)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                case .cloze:
                    clozeView(item)
                }
            }
            // 解説(出典・考え方など)。裏の下の別の枠。穴抜き・★ には使わない
            AnkiExplanationView(html: item.explanation)
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(.secondarySystemBackground)))
    }

    /// まわりの .body と同じ文字の大きさ(WebView 用)
    private static var bodySize: CGFloat { UIFont.preferredFont(forTextStyle: .body).pointSize }

    // MARK: 穴抜き

    /// 穴抜きの今の状態(どれが穴か・どれを開けたか・★)
    private struct ClozeInfo {
        var pieces: [AnkiCloze.Piece]
        var blanks: [Int]
        var shown: Set<Int>
        var marked: Set<AnkiClozeWord>
        /// 穴の量「ハイライト」で、このカードにハイライトが無い(全文のまま見せる)
        var noHighlights = false
    }

    /// 穴の量「ハイライト」か
    private var highlightMode: Bool { clozeAmount >= 4 }

    private func clozeInfo(_ item: Item) -> ClozeInfo {
        let marked = store.clozeMarks(noteId: item.noteId)
        let pieces: [AnkiCloze.Piece]
        var noHighlights = false
        if highlightMode {
            // 親カード・子カードでつけたハイライトもふくむ
            let highlights = store.answerHighlights(noteId: item.noteId)
            if item.mathHTML != nil {
                // 数式のあるカード: ハイライトと重なる言葉だけを穴にする(WebView の穴の番号は言葉の番号)
                let chosen = AnkiCloze.highlightWordBlanks(item.back, highlights: highlights, marked: marked)
                pieces = AnkiCloze.pieces(item.back, amount: 3).map { piece in
                    guard let n = piece.blank, !chosen.contains(n) else { return piece }
                    return AnkiCloze.Piece(text: piece.text, blank: nil)
                }
                noHighlights = !highlights.contains { AnkiHighlightMap.range(of: $0, in: item.back) != nil }
            } else {
                pieces = AnkiCloze.pieces(item.back, highlights: highlights, marked: marked)
                noHighlights = !pieces.contains { $0.isHighlight }
            }
        } else {
            pieces = AnkiCloze.pieces(item.back, amount: clozeAmount, marked: marked)
        }
        let blanks = noHighlights ? [] : pieces.compactMap(\.blank)
        let shown = (revealed[item.id] ?? []).intersection(blanks)
        return ClozeInfo(pieces: pieces, blanks: blanks, shown: shown, marked: marked, noHighlights: noHighlights)
    }

    /// 穴の量「ハイライト」で、ハイライトが無いカードの下に小さく出す
    @ViewBuilder
    private func noHighlightNote(_ item: Item) -> some View {
        if highlightMode && clozeInfo(item).noHighlights {
            Text("このカードにはハイライトがありません")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    /// 数式のあるカードの見た目(JavaScript)。全文なら穴なしで ★ の言葉だけ印
    private func mathState(_ item: Item) -> String {
        let info = clozeInfo(item)
        let markedIndexes = Set(AnkiCloze.pieces(item.back, amount: 3)
            .filter { $0.blank != nil && info.marked.contains($0.clozeWord) }
            .compactMap(\.blank))
        return AnkiClozeHTML.state(full: mode == .full || info.noHighlights, blanks: Set(info.blanks),
                                   open: info.shown, marked: markedIndexes)
    }

    private func clozeView(_ item: Item) -> some View {
        let info = clozeInfo(item)
        return VStack(alignment: .leading, spacing: 8) {
            if info.noHighlights {
                // 穴の量「ハイライト」で、ハイライトが無いカードは全文のまま
                Text(fullText(item))
                    .font(.body)
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
                noHighlightNote(item)
            } else {
                Text(clozeText(item, pieces: info.pieces, shown: info.shown, marked: info.marked))
                    .font(.body)
                    .lineSpacing(6)
                    .fixedSize(horizontal: false, vertical: true)
                clozeFooter(item)
            }
        }
    }

    /// 穴の下: ★ のボタンと「見た穴 n/m」「穴を戻す」
    private func clozeFooter(_ item: Item) -> some View {
        let info = clozeInfo(item)
        // ★ をつけ外しできる言葉: 答えを見た(開けた)穴だけ。
        // 閉じている穴の言葉はここに出さない(出すと答えが見えてしまうので)。
        // ★ をつけ外しできる穴: 答えを見た(開けた)穴だけ。
        // ふつうの穴は言葉に、ハイライトの穴はハイライトひとまとまりに ★ をつける
        var seen = Set<String>()
        let markable = info.pieces.filter { piece in
            guard let n = piece.blank, info.shown.contains(n), let word = piece.markWord else { return false }
            return seen.insert("\(word.word)#\(word.occurrence)").inserted
        }
        return VStack(alignment: .leading, spacing: 8) {
            if !markable.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("苦手な穴に ★(押すとつく・外れる)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    AnkiFlowLayout(spacing: 6) {
                        ForEach(markable, id: \.blank) { piece in
                            markChip(item, piece, marked: info.marked)
                        }
                    }
                }
            }
            if !info.blanks.isEmpty {
                HStack {
                    Text("見た穴 \(info.shown.count)/\(info.blanks.count)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Spacer()
                    if !info.shown.isEmpty {
                        Button("穴を戻す") { withAnimation { revealed[item.id] = [] } }
                            .font(.caption.weight(.semibold))
                            .buttonStyle(.borderless)
                    }
                }
            }
        }
    }

    /// ★ をつける・外すボタン(言葉 1 つ)
    private func markChip(_ item: Item, _ piece: AnkiCloze.Piece, marked: Set<AnkiClozeWord>) -> some View {
        let isMarked = piece.isMarked(in: marked)
        let label = piece.isHighlight ? Self.shortLabel(piece.text) : piece.label
        return Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            withAnimation(.easeOut(duration: 0.15)) {
                if isMarked {
                    // この穴についている ★ を全部外す(前の版で言葉ごとにつけた ★ も)
                    for word in piece.markedWords(in: marked) {
                        store.setClozeMark(noteId: item.noteId, word: word, on: false)
                    }
                } else if let word = piece.markWord {
                    store.setClozeMark(noteId: item.noteId, word: word, on: true)
                }
            }
        } label: {
            Label(label, systemImage: isMarked ? "star.fill" : "star")
                .font(.footnote.weight(isMarked ? .semibold : .regular))
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(Capsule().fill(isMarked ? Color.appOrange.opacity(0.22) : Color.secondary.opacity(0.12)))
                .foregroundStyle(isMarked ? Color.appOrange : Color.secondary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isMarked ? "\(label) の ★ を外す" : "\(label) に ★ をつける")
    }

    /// ★ のボタンに出す文字(長いハイライトは、前と後ろだけにする)
    private static func shortLabel(_ text: String) -> String {
        let t = text.replacingOccurrences(of: "\n", with: " ")
        guard t.count > 24 else { return t }
        return String(t.prefix(14)) + "…" + String(t.suffix(8))
    }

    /// 全文: ★ の言葉だけ色をつける
    private func fullText(_ item: Item) -> AttributedString {
        let marked = store.clozeMarks(noteId: item.noteId)
        guard !marked.isEmpty else { return AttributedString(item.back) }
        var out = AttributedString()
        for piece in AnkiCloze.pieces(item.back, amount: 3) {
            if piece.blank != nil, marked.contains(piece.clozeWord) {
                var part = AttributedString("★" + piece.text)
                part.backgroundColor = Color.appOrange.opacity(0.25)
                part.font = Font.body.weight(.semibold)
                out += part
            } else {
                out += AttributedString(piece.text)
            }
        }
        return out
    }

    private func clozeText(_ item: Item, pieces: [AnkiCloze.Piece], shown: Set<Int>,
                           marked: Set<AnkiClozeWord>) -> AttributedString {
        var out = AttributedString()
        for piece in pieces {
            guard let n = piece.blank else {
                out += AttributedString(piece.text)
                continue
            }
            let open = shown.contains(n)
            let isMarked = piece.isMarked(in: marked)
            let body = open ? piece.text : String(repeating: "＿", count: max(piece.text.count, 2))
            // ★ の穴は、オレンジで「★」を前につける(隠れているときも、苦手な穴だとわかるように)
            var part = AttributedString(isMarked ? "★" + body : body)
            if isMarked {
                part.backgroundColor = open ? Color.appOrange.opacity(0.35) : Color.appOrange.opacity(0.18)
                part.foregroundColor = open ? Color.primary : Color.appOrange
            } else {
                part.backgroundColor = open ? Color.appYellow.opacity(0.35) : Color.accentColor.opacity(0.12)
                part.foregroundColor = open ? Color.primary : Color.accentColor
            }
            part.font = Font.body.weight(.semibold)
            // 押すと openURL に来て、その穴だけ開け閉めする
            part.link = URL(string: "ankicloze://\(item.id.uuidString)/\(n)")
            out += part
        }
        return out
    }

    /// 穴(ankicloze://カードのid/穴の番号)を押したとき。文字の穴も、数式のカードの WebView の穴もここに来る
    @discardableResult
    private func handleClozeURL(_ url: URL) -> Bool {
        guard url.scheme == AnkiClozeHTML.scheme,
              let id = UUID(uuidString: url.host() ?? ""),
              let n = Int(url.lastPathComponent) else { return false }
        withAnimation(.easeOut(duration: 0.15)) { toggleBlank(id, n) }
        return true
    }

    private func toggleBlank(_ id: UUID, _ n: Int) {
        var set = revealed[id] ?? []
        if set.contains(n) { set.remove(n) } else { set.insert(n) }
        revealed[id] = set
    }

    // MARK: 読みこみと「覚えた」の保存

    private static let donePrefix = "anki.today.done."

    /// Anki のデッキ一覧と同じ色(新規 = 青、学習中 = 赤、復習 = 緑)
    static func color(_ kind: AnkiQueue.TodayKind) -> Color {
        switch kind {
        case .new: .appBlue
        case .learning: .appRed
        case .review: .appGreen
        }
    }

    private func load() {
        let queue = store.queue()
        let key = AnkiDay.key(of: queue.now)
        dayKey = key
        let notes = Dictionary(store.snapshot.notes.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let deckPaths = Dictionary(store.snapshot.decks.map { ($0.id, $0.pathText) }, uniquingKeysWith: { a, _ in a })
        let subjectOf = Dictionary(store.snapshot.decks.map { ($0.id, $0.name.components(separatedBy: "::").first ?? $0.name) },
                                  uniquingKeysWith: { a, _ in a })
        let makeItem = { (card: AnkiCard, kind: AnkiQueue.TodayKind) -> Item? in
            guard let note = notes[card.noteId] else { return nil }
            let answer = AnkiHTML.splitMemo(note.back).answer
            let back = AnkiHTML.plain(answer)
            // 数式のあるカードだけ、穴の候補を全部入れた HTML を先に作っておく(穴を押しても作り直さない)
            let mathHTML = AnkiMath.contains(back)
                ? AnkiClozeHTML.body(cardId: card.id, pieces: AnkiCloze.pieces(back, amount: 3))
                : nil
            return Item(id: card.id,
                        noteId: card.noteId,
                        deckPath: deckPaths[card.deckId] ?? "",
                        front: AnkiHTML.plain(note.front),
                        frontHTML: note.front,
                        back: back,
                        backHTML: answer,
                        mathHTML: mathHTML,
                        explanation: store.explanation(for: card),
                        kind: kind,
                        subject: subjectOf[card.deckId] ?? "",
                        length: Self.displayLength(back))
        }
        let todayCards = queue.todayCards()
        // 1 枚だけ(勉強の画面から開いた)。今日のカードに無くても出す。答えに文字が無ければ出さない
        if let focusCardId {
            dayKey = key
            let todayKind = todayCards.first(where: { $0.card.id == focusCardId })?.kind
            if let card = store.snapshot.cards.first(where: { $0.id == focusCardId }),
               let item = makeItem(card, todayKind ?? Self.kind(of: card)),
               !item.back.isEmpty {
                items = [item]
            } else {
                items = []
            }
            return
        }
        let list: [Item] = todayCards.filter { onlyCardIds?.contains($0.card.id) ?? true }.compactMap { makeItem($0.card, $0.kind) }
        // Anki で今日の分がもう終わったカード(しぼり込み「今日終わったカードを除く」用)
        finishedInAnki = queue.finishedToday()
        // 長いカード(120字以上)を先に。ほかは Anki に出る順のまま
        items = list.enumerated()
            .sorted { ($0.element.isLong ? 0 : 1, $0.offset) < ($1.element.isLong ? 0 : 1, $1.offset) }
            .map(\.element)
        let defaults = UserDefaults.standard
        done = Set((defaults.stringArray(forKey: Self.donePrefix + key) ?? []).compactMap(UUID.init(uuidString:)))
        // 前の日の「覚えた」は使わないので消す
        for old in defaults.dictionaryRepresentation().keys where old.hasPrefix(Self.donePrefix) && old != Self.donePrefix + key {
            defaults.removeObject(forKey: old)
        }
    }

    /// カードの今の段階から、新規・学習中・復習を決める(今日のカードに入っていないとき用)
    private static func kind(of card: AnkiCard) -> AnkiQueue.TodayKind {
        switch card.state.stage {
        case .new: .new
        case .learning, .relearning: .learning
        case .review: .review
        }
    }

    /// 字数(式は、見た目に近い短い形で数える)
    private static func displayLength(_ text: String) -> Int {
        guard AnkiMath.contains(text) else { return text.count }
        var total = 0
        for piece in AnkiCloze.pieces(text, amount: 3) {
            total += piece.isMath ? AnkiMath.short(piece.text, limit: .max).count : piece.text.count
        }
        return total
    }

    private func setDone(_ id: UUID, _ on: Bool) {
        if on { done.insert(id) } else { done.remove(id) }
        UserDefaults.standard.set(done.map(\.uuidString), forKey: Self.donePrefix + dayKey)
    }
}
