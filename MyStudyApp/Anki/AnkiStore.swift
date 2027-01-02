import Foundation
import Observation

/// Anki のデータの読み書き(本物は RemoteAPI。テストではニセモノに差しかえる)
protocol AnkiAPI: Sendable {
    /// base があれば、変わった分だけ読んで重ねる(nil なら全部読む)
    func fetchAnkiSnapshot(todayKey: String, base: AnkiFetchBase?) async throws -> AnkiFetched
    func submitAnkiReviews(_ reviews: [AnkiReviewUpload]) async throws -> [AnkiSubmitResult]
    /// 穴抜きの ★ を全部読む
    func fetchAnkiClozeMarks() async throws -> [AnkiClozeMark]
    /// ★ をつける・外す(anki_set_cloze_marks)
    func setAnkiClozeMarks(_ changes: [AnkiClozeMarkChange]) async throws
    /// 子カードを作る・下書きを子にする(anki_app_make_children / anki_app_use_drafts)
    func sendAnkiChildOp(_ op: AnkiChildOp) async throws
    /// 答えのハイライトを全部読む
    func fetchAnkiAnswerHighlights() async throws -> [AnkiClozeMark]
    /// ハイライトをつける・外す(anki_set_answer_highlights)
    func setAnkiAnswerHighlights(_ changes: [AnkiClozeMarkChange]) async throws
    /// カードごとの「よくある間違い」を全部読む
    func fetchAnkiMistakes() async throws -> [AnkiMistake]
    /// 「よくある間違い」を足す・直す・消す(anki_app_set_mistakes)
    func setAnkiMistakes(_ changes: [AnkiMistakeChange]) async throws
    /// 問題文(表)を直す(anki_app_edit_fronts)
    func editAnkiFronts(_ edits: [AnkiFrontEdit]) async throws
    /// 「あとで調べる」を全部読む
    func fetchAnkiLookupMarks() async throws -> [AnkiLookupMark]
    /// 「あとで調べる」をつける・外す(anki_set_lookup_marks)
    func setAnkiLookupMarks(_ changes: [AnkiLookupMarkChange]) async throws
}

/// サーバーから読んだ Anki のデータ全部(端末にも JSON で保存して、電波がなくても使えるようにする)
struct AnkiSnapshot: Codable, Equatable, Sendable {
    var presets: [AnkiPreset] = []
    var decks: [AnkiDeck] = []
    var notes: [AnkiNote] = []
    var cards: [AnkiCard] = []
    var keywords: [AnkiKeyword] = []
    var todayReviews: [AnkiTodayReview] = []
    /// 穴抜きの ★(苦手マーク)
    var clozeMarks: [AnkiClozeMark] = []
    /// 答えのハイライト(気をつけようと思ったところ。形は ★ と同じ: ノート・文字・何回目か)
    var answerHighlights: [AnkiClozeMark] = []
    /// 「あとで調べる」のしるし(答えを見て、あとで調べたいと思ったカード)
    var lookupMarks: [AnkiLookupMark] = []
    /// カードごとの「よくある間違い」(チャットの Claude か本人が決める。同じ間違いをしたら紫にする)
    var mistakes: [AnkiMistake] = []
}

extension AnkiSnapshot {
    /// 前の版のアプリが保存したデータ(★ が無い)も読めるように、無い項目は空にする
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        presets = try c.decodeIfPresent([AnkiPreset].self, forKey: .presets) ?? []
        decks = try c.decodeIfPresent([AnkiDeck].self, forKey: .decks) ?? []
        notes = try c.decodeIfPresent([AnkiNote].self, forKey: .notes) ?? []
        cards = try c.decodeIfPresent([AnkiCard].self, forKey: .cards) ?? []
        keywords = try c.decodeIfPresent([AnkiKeyword].self, forKey: .keywords) ?? []
        todayReviews = try c.decodeIfPresent([AnkiTodayReview].self, forKey: .todayReviews) ?? []
        clozeMarks = try c.decodeIfPresent([AnkiClozeMark].self, forKey: .clozeMarks) ?? []
        answerHighlights = try c.decodeIfPresent([AnkiClozeMark].self, forKey: .answerHighlights) ?? []
        lookupMarks = try c.decodeIfPresent([AnkiLookupMark].self, forKey: .lookupMarks) ?? []
        mistakes = try c.decodeIfPresent([AnkiMistake].self, forKey: .mistakes) ?? []
    }
}

/// 答えた記録 1 件(anki_submit_reviews に送る形)
struct AnkiReviewUpload: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    var cardId: UUID?
    var deckId: UUID?
    var reviewedAt: Date
    var frontSnapshot: String?
    var backSnapshot: String?
    var typedText: String?
    var keywordResults: [AnkiKeywordResult]?
    var missingKeywords: [String] = []
    var usedAi = false
    var autoRating: Int?
    var rating: Int
    var overridden = false
    var msToFirstInput: Int?
    var msToCheck: Int?
    var msAnswerShown: Int?
    var msTotal: Int?
    var msBackground: Int?
    var insertEvents: Int?
    var largestInsert: Int?
    var typedChars: Int?
    var finalChars: Int?
    var deletedChars: Int?
    var kind: String
    var before: AnkiCardState?
    var after: AnkiCardState?
    var device: String?
    var offline = false
    var appVersion: String?
    var note: String?
    var undoesReviewId: UUID?
    var addTags: [String]?
    /// この答えで変わった、ほかのカード(親・子)。サーバーの anki_submit_reviews が受け取る
    var family: [AnkiFamilyChange]?

    enum CodingKeys: String, CodingKey {
        case id, rating, overridden, kind, before, after, device, offline, note, family
        case cardId = "card_id"
        case deckId = "deck_id"
        case reviewedAt = "reviewed_at"
        case frontSnapshot = "front_snapshot"
        case backSnapshot = "back_snapshot"
        case typedText = "typed_text"
        case keywordResults = "keyword_results"
        case missingKeywords = "missing_keywords"
        case usedAi = "used_ai"
        case autoRating = "auto_rating"
        case msToFirstInput = "ms_to_first_input"
        case msToCheck = "ms_to_check"
        case msAnswerShown = "ms_answer_shown"
        case msTotal = "ms_total"
        case msBackground = "ms_background"
        case insertEvents = "insert_events"
        case largestInsert = "largest_insert"
        case typedChars = "typed_chars"
        case finalChars = "final_chars"
        case deletedChars = "deleted_chars"
        case appVersion = "app_version"
        case undoesReviewId = "undoes_review_id"
        case addTags = "add_tags"
    }
}

struct AnkiSubmitResult: Codable, Equatable, Sendable {
    var reviewId: UUID
    var inserted: Bool
    var applied: Bool

    enum CodingKeys: String, CodingKey {
        case reviewId = "review_id"
        case inserted, applied
    }
}

/// 端末に保存しておく中身
struct AnkiCache: Codable, Equatable {
    var snapshot = AnkiSnapshot()
    /// まだサーバーに送っていない答え(古い順)
    var pending: [AnkiReviewUpload] = []
    var lastSyncedAt: Date?
    /// まだサーバーに送っていない ★ のつけ外し(古い順)
    var pendingMarks: [AnkiClozeMarkChange] = []
    /// まだサーバーに送っていない「子カードを作る」「下書きを子にする」(古い順)
    var pendingOps: [AnkiChildOp] = []
    /// まだサーバーに送っていないハイライトのつけ外し(古い順)
    var pendingHighlights: [AnkiClozeMarkChange] = []
    /// まだサーバーに送っていない「あとで調べる」のつけ外し(古い順)
    var pendingLookups: [AnkiLookupMarkChange] = []
    /// まだサーバーに送っていない「よくある間違い」の変更(古い順)
    var pendingMistakes: [AnkiMistakeChange] = []
    /// まだサーバーに送っていない問題文の直し(古い順)
    var pendingFronts: [AnkiFrontEdit] = []
    /// 前に読んだときのしるし(無ければ、次は全部読む)
    var syncMark: AnkiSyncMark?
    /// 端末で先に変えて、まだサーバーの行と確かめていないもの
    var touched = AnkiTouched()
}

extension AnkiCache {
    /// 前の版のアプリが保存したデータ(★ が無い)も読めるように
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        snapshot = try c.decodeIfPresent(AnkiSnapshot.self, forKey: .snapshot) ?? AnkiSnapshot()
        pending = try c.decodeIfPresent([AnkiReviewUpload].self, forKey: .pending) ?? []
        lastSyncedAt = try c.decodeIfPresent(Date.self, forKey: .lastSyncedAt)
        pendingMarks = try c.decodeIfPresent([AnkiClozeMarkChange].self, forKey: .pendingMarks) ?? []
        pendingOps = try c.decodeIfPresent([AnkiChildOp].self, forKey: .pendingOps) ?? []
        pendingHighlights = try c.decodeIfPresent([AnkiClozeMarkChange].self, forKey: .pendingHighlights) ?? []
        pendingLookups = try c.decodeIfPresent([AnkiLookupMarkChange].self, forKey: .pendingLookups) ?? []
        pendingMistakes = try c.decodeIfPresent([AnkiMistakeChange].self, forKey: .pendingMistakes) ?? []
        pendingFronts = try c.decodeIfPresent([AnkiFrontEdit].self, forKey: .pendingFronts) ?? []
        syncMark = try c.decodeIfPresent(AnkiSyncMark.self, forKey: .syncMark)
        touched = try c.decodeIfPresent(AnkiTouched.self, forKey: .touched) ?? AnkiTouched()
    }
}

/// 答えるときに、画面から渡す細かい記録
struct AnkiAnswerDetails: Sendable {
    var typedText: String = ""
    var keywordResults: [AnkiKeywordResult] = []
    var usedAI = false
    var autoRating: Int?
    var msToFirstInput: Int?
    var msToCheck: Int?
    var msAnswerShown: Int?
    var msTotal: Int?
    var msBackground: Int?
    var typing = AnkiTypingStats()
    /// 今回またした「よくある間違い」の、正しい言葉(「もう一度」なら、くせ直しを始める)
    var habitWords: [String] = []
}

// 「Anki」タブのデータを持つ場所。
// ・端末に保存した内容で、すぐに勉強できる(電波がなくても OK)
// ・答えは、まず端末に記録してから、裏でサーバーに送る(送れなかったら、次に電波があるときに送り直す)
// ・同じ答えを 2 回送っても、サーバーでは 1 回分になる(id を端末で作っているため)
@MainActor
@Observable
final class AnkiStore {
    private(set) var snapshot: AnkiSnapshot
    private(set) var pending: [AnkiReviewUpload]
    /// まだ送っていない ★ のつけ外し
    private(set) var pendingMarks: [AnkiClozeMarkChange]
    /// まだ送っていない「子カードを作る」「下書きを子にする」
    private(set) var pendingOps: [AnkiChildOp]
    /// まだ送っていないハイライトのつけ外し
    private(set) var pendingHighlights: [AnkiClozeMarkChange]
    /// まだ送っていない「あとで調べる」のつけ外し
    private(set) var pendingLookups: [AnkiLookupMarkChange]
    /// まだ送っていない「よくある間違い」の変更
    private(set) var pendingMistakes: [AnkiMistakeChange]
    /// まだ送っていない問題文の直し
    private(set) var pendingFronts: [AnkiFrontEdit]
    private(set) var lastSyncedAt: Date?
    private(set) var isSyncing = false
    private(set) var problem: String?
    /// 取り消せる答え(このアプリを開いているあいだ。新しい順)
    private(set) var undoStack: [UUID] = []

    var deviceName = "iPhone"
    var appVersion: String?
    /// 「時間がかかったら『難しい』をすすめる」(初期設定ではオフ)
    var suggestHardWhenSlow = false
    /// 勉強の画面で開いているデッキ(開いていなければ nil)。Anki タブの時間を円グラフに残すとき、科目を決めるのに使う
    var openDeckId: UUID?
    /// 今日の Anki の予定(種類と枚数)の進み具合。予定の行に出す(MainTabView が計算して入れる)
    private(set) var planProgress: [UUID: AnkiPlanProgress] = [:]
    /// まだ終わっていない Anki の予定(早い順)。勉強の画面に「予定 論点 12/30枚」と出す
    private(set) var planLines: [AnkiPlanLine] = []
    /// 今日の時間のデッキ(Anki の予定 1 つにつき 1 つ。早い順)
    private(set) var timeSlots: [AnkiTimeSlot] = []
    /// 進み具合を計算したときの予定(答えた直後に、計算し直すため)
    private var planItems: [PlanItem] = []

    /// 前にサーバーから読んだときのしるし
    private var syncMark: AnkiSyncMark?
    /// 端末で先に変えたカード・ノート(次の同期で、サーバーの行を読んで確かめる)
    private var touched = AnkiTouched()
    /// 今の同期で確かめている分(同期に失敗したら touched にもどす)
    private var checking = AnkiTouched()

    private let api: AnkiAPI
    private let fileURL: URL?
    private let now: () -> Date

    init(api: AnkiAPI? = nil, fileURL: URL? = AnkiStore.defaultFileURL, now: @escaping () -> Date = Date.init) {
        self.api = api ?? RemoteAPI()
        self.fileURL = fileURL
        self.now = now
        var cache = AnkiCache()
        if let fileURL, let data = try? Data(contentsOf: fileURL),
           let saved = try? JSONDecoder().decode(AnkiCache.self, from: data) {
            cache = saved
        }
        snapshot = cache.snapshot
        pending = cache.pending
        pendingMarks = cache.pendingMarks
        pendingOps = cache.pendingOps
        pendingHighlights = cache.pendingHighlights
        pendingLookups = cache.pendingLookups
        pendingMistakes = cache.pendingMistakes
        pendingFronts = cache.pendingFronts
        lastSyncedAt = cache.lastSyncedAt
        syncMark = cache.syncMark
        touched = cache.touched
    }

    nonisolated static var defaultFileURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("anki.json")
    }

    nonisolated static func clearSaved() {
        if let url = defaultFileURL { try? FileManager.default.removeItem(at: url) }
    }

    var hasData: Bool { !snapshot.cards.isEmpty }

    // MARK: 読む

    func queue(at date: Date? = nil) -> AnkiQueue {
        let date = date ?? now()
        let today = AnkiDay.key(of: date)
        return AnkiQueue(
            decks: snapshot.decks,
            presets: Dictionary(uniqueKeysWithValues: snapshot.presets.map { ($0.id, $0) }),
            cards: snapshot.cards,
            todayReviews: snapshot.todayReviews.filter { AnkiDay.key(of: $0.reviewedAt) == today },
            waitingIds: Set(snapshot.lookupMarks.filter(\.isWaiting).map(\.cardId)),
            now: date)
    }

    func note(for card: AnkiCard) -> AnkiNote? { snapshot.notes.first { $0.id == card.noteId } }

    /// カードの解説(HTML)。裏の線の下に間違いメモが残っていたら、答えの下ではなく、ここ(解説のいちばん上)に出す
    func explanation(for card: AnkiCard) -> String {
        AnkiHTML.memoForExplanation(note(for: card)?.back ?? "") + ownOrParentExplanation(for: card)
    }

    /// 子カードで自分の解説が空なら、親カードのノートの解説を使う
    private func ownOrParentExplanation(for card: AnkiCard) -> String {
        let own = note(for: card)?.explanation ?? ""
        if !AnkiExplanationView.isBlank(own) { return own }
        guard let parentId = card.parentCardId, let parent = self.card(id: parentId) else { return own }
        return note(for: parent)?.explanation ?? ""
    }
    func deck(id: UUID) -> AnkiDeck? { snapshot.decks.first { $0.id == id } }
    func keywords(for card: AnkiCard) -> [AnkiKeyword] {
        snapshot.keywords.filter { $0.cardId == card.id }.sorted { $0.sortOrder < $1.sortOrder }
    }

    /// カードの「よくある間違い」。親カードと子カードの分もふくむ(同じ言葉は 1 つだけ)。このカードの答えに出てくる順
    func mistakes(for card: AnkiCard) -> [AnkiMistake] {
        guard !snapshot.mistakes.isEmpty else { return [] }
        let family = Set(snapshot.cards.filter { $0.parentCardId == card.id || $0.id == card.parentCardId }.map(\.id))
        let own = snapshot.mistakes.filter { $0.cardId == card.id }.sorted { $0.sortOrder < $1.sortOrder }
        let others = snapshot.mistakes.filter { family.contains($0.cardId) }.sorted { $0.sortOrder < $1.sortOrder }
        var seen = Set<String>()
        let unique = (own + others).filter { seen.insert($0.kind + AnkiJudge.normalize($0.text)).inserted }
        return AnkiMistakes.inAnswerOrder(unique, answer: answerText(for: card))
    }

    /// 裏の答えを、ふつうの文にしたもの(メモは入れない)
    func answerText(for card: AnkiCard) -> String {
        AnkiHTML.plain(AnkiHTML.splitMemo(note(for: card)?.back ?? "").answer)
    }

    // MARK: 本人が直す(問題文・よくある間違い)

    /// 問題文(表)を直す。端末ですぐ変えて、裏でサーバーに送る(電波がなければ、あとで送る)。
    /// 変わるのはこのカードの表だけ(裏・覚え具合・出る日・親や子のカードはそのまま)
    func editFront(noteId: UUID, html: String) {
        guard let note = snapshot.notes.first(where: { $0.id == noteId }), note.front != html else { return }
        let edit = AnkiFrontEdit(noteId: noteId, front: html, at: now())
        AnkiFrontEdit.apply([edit], to: &snapshot.notes)
        pendingFronts.removeAll { $0.noteId == noteId }
        pendingFronts.append(edit)
        touched.notes.insert(noteId)
        if isSyncing { frontsDuringSync.append(edit) }
        save()
        Task { await push() }
    }

    /// 「よくある間違い」を足す・直す
    func saveMistake(_ mistake: AnkiMistake) { changeMistake(mistake, on: true) }

    /// 「よくある間違い」を消す(Claude が入れた分も消せる)
    func removeMistake(_ mistake: AnkiMistake) { changeMistake(mistake, on: false) }

    private func changeMistake(_ mistake: AnkiMistake, on: Bool) {
        let change = AnkiMistakeChange(mistake: mistake, on: on, at: now())
        AnkiMistakeChange.apply([change], to: &snapshot.mistakes)
        pendingMistakes.removeAll { $0.mistake.id == mistake.id }
        pendingMistakes.append(change)
        if isSyncing { mistakesDuringSync.append(change) }
        save()
        Task { await push() }
    }

    /// サーバーから読んでいるあいだに直した分。読んだデータが直す前のものでも、直した内容を消さないため
    private var frontsDuringSync: [AnkiFrontEdit] = []
    private var mistakesDuringSync: [AnkiMistakeChange] = []

    // MARK: 予定の枚数

    /// 今日の Anki の予定の進み具合を計算し直す(画面のむだな描き直しをしないように、変わったときだけ入れる)
    func updatePlanProgress(items: [PlanItem], at date: Date) {
        planItems = items
        let queue = queue(at: date)
        let progress = AnkiPlanProgress.compute(
            items: items, reviews: queue.validToday, cards: snapshot.cards, decks: snapshot.decks,
            remaining: { target, hidden in
                if let ids = target.cards { return queue.firstPass(of: ids).count }
                var queue = queue
                queue.waitingIds.formUnion(hidden)
                if let name = target.deck {
                    return self.snapshot.decks.first { $0.name == name }.map { queue.counts(for: $0).total }
                }
                let roots = self.snapshot.decks.filter { $0.depth == 0 }
                return roots.isEmpty ? nil : roots.reduce(0) { $0 + queue.counts(for: $1).total }
            },
            again: { target, hidden in queue.againToday(target, hidden: hidden).count })
        let lines = PlanItem.sortedForDisplay(items).filter { !$0.done }.flatMap { item in
            (progress[item.id]?.parts ?? []).filter { !$0.isDone }
                .map { AnkiPlanLine(itemId: item.id, title: item.title, part: $0) }
        }
        if progress != planProgress { planProgress = progress }
        if lines != planLines { planLines = lines }
        let slots = AnkiTimeSlot.make(items: items, progress: progress, cards: snapshot.cards)
        if slots != timeSlots { timeSlots = slots }
    }

    // MARK: 時間のデッキ

    func timeSlot(id: UUID) -> AnkiTimeSlot? { timeSlots.first { $0.id == id } }

    /// 時間のデッキの、これから出るカード(先頭が次のカード)
    func slotCards(_ slot: AnkiTimeSlot) -> [AnkiCard] { queue().slotCards(slot.parts, hidden: slot.hidden) }

    /// 時間のデッキで次に出すカード。今の答えを枚数に入れてから決める(「30枚」を 31 枚にしないため)
    func nextSlotCard(slotId: UUID) -> AnkiCard? {
        updatePlanProgress(items: planItems, at: now())
        return timeSlot(id: slotId).flatMap { slotCards($0).first }
    }

    /// そのデッキを勉強しているときに進む予定(いちばん早いもの)
    func planLine(forDeck deckId: UUID) -> AnkiPlanLine? {
        guard let deck = deck(id: deckId) else { return nil }
        return planLines.first { $0.part.target.includes(deckNamed: deck.name) }
    }

    // MARK: 穴抜きの ★(苦手マーク)

    /// そのノートの ★ がついた言葉
    func clozeMarks(noteId: UUID) -> Set<AnkiClozeWord> {
        Set(snapshot.clozeMarks.filter { $0.noteId == noteId }.map(\.clozeWord))
    }

    /// ★ をつける・外す。端末ですぐ変えて、裏でサーバーに送る(電波がなければ、あとで送る)
    func setClozeMark(noteId: UUID, word: AnkiClozeWord, on: Bool) {
        let mark = AnkiClozeMark(noteId: noteId, word: word.word, occurrence: word.occurrence)
        let has = snapshot.clozeMarks.contains(mark)
        guard has != on else { return }
        if on {
            snapshot.clozeMarks.append(mark)
        } else {
            snapshot.clozeMarks.removeAll { $0 == mark }
        }
        pendingMarks.removeAll { $0.mark == mark }
        pendingMarks.append(AnkiClozeMarkChange(mark: mark, on: on))
        save()
        Task { await push() }
    }

    /// まだ送っていない ★ のつけ外しを、読んだ ★ の上にのせる
    static func applying(_ changes: [AnkiClozeMarkChange], to marks: [AnkiClozeMark]) -> [AnkiClozeMark] {
        var result = marks
        for change in changes {
            result.removeAll { $0 == change.mark }
            if change.on { result.append(change.mark) }
        }
        return result
    }

    // MARK: 答えのハイライト(気をつけようと思ったところ)

    /// そのノートのハイライト。自分のノートの分に、家族(親カード・子カード)のノートの分を、
    /// このノートの答えの中の位置に直して足したもの(同じ位置は 1 つにまとめる)。
    /// データは書き足さず、見せるときに合わせる(今あるハイライトも、そのまま両方に出る)
    func answerHighlights(noteId: UUID) -> [AnkiClozeWord] {
        var out = snapshot.answerHighlights.filter { $0.noteId == noteId }.map(\.clozeWord)
        var seen = Set(out)
        for item in familyHighlights(noteId: noteId) where seen.insert(item.mapped).inserted {
            out.append(item.mapped)
        }
        return out
    }

    /// ハイライトをつける・外す。端末ですぐ変えて、裏でサーバーに送る(電波がなければ、あとで送る)。
    /// つけるときは、今見ているノートにだけ保存する(見せるときに家族にも出るので)。
    /// 外すときは、家族から来たハイライトなら、元のノートのハイライトも消す
    func setAnswerHighlight(noteId: UUID, word: AnkiClozeWord, on: Bool) {
        let mark = AnkiClozeMark(noteId: noteId, word: word.word, occurrence: word.occurrence)
        var changed: [AnkiClozeMark] = []
        if on {
            guard !snapshot.answerHighlights.contains(mark) else { return }
            snapshot.answerHighlights.append(mark)
            changed = [mark]
        } else {
            let fromFamily = familyHighlights(noteId: noteId).filter { $0.mapped == word }.map(\.source)
            changed = ([mark] + fromFamily).filter { snapshot.answerHighlights.contains($0) }
            guard !changed.isEmpty else { return }
            snapshot.answerHighlights.removeAll { changed.contains($0) }
        }
        for item in changed {
            pendingHighlights.removeAll { $0.mark == item }
            pendingHighlights.append(AnkiClozeMarkChange(mark: item, on: on))
        }
        save()
        Task { await push() }
    }

    /// 家族(このノートのカードの親カードと、このノートのカードを親に持つ子カード。休止中もふくむ)の
    /// ハイライトを、このノートの答えの位置に直したもの。source は元のハイライト
    private func familyHighlights(noteId: UUID) -> [(source: AnkiClozeMark, mapped: AnkiClozeWord)] {
        let family = familyNoteIds(of: noteId)
        guard !family.isEmpty, let target = answerText(noteId: noteId) else { return [] }
        var texts: [UUID: String] = [:]
        var out: [(source: AnkiClozeMark, mapped: AnkiClozeWord)] = []
        for mark in snapshot.answerHighlights where family.contains(mark.noteId) {
            if texts[mark.noteId] == nil { texts[mark.noteId] = answerText(noteId: mark.noteId) ?? "" }
            guard let source = texts[mark.noteId], !source.isEmpty,
                  let mapped = AnkiHighlightMap.map(mark.clozeWord, from: source, to: target) else { continue }
            out.append((mark, mapped))
        }
        return out
    }

    /// 家族のノート(自分のノートはふくまない)
    private func familyNoteIds(of noteId: UUID) -> Set<UUID> {
        let mine = snapshot.cards.filter { $0.noteId == noteId }
        let mineIds = Set(mine.map(\.id))
        var ids = Set<UUID>()
        for card in mine {
            if let parentId = card.parentCardId, let parent = self.card(id: parentId) { ids.insert(parent.noteId) }
        }
        for card in snapshot.cards {
            if let parentId = card.parentCardId, mineIds.contains(parentId) { ids.insert(card.noteId) }
        }
        ids.remove(noteId)
        return ids
    }

    /// ノートの答えの文字(メモを除く)。ハイライトの位置を比べるのに使う
    private func answerText(noteId: UUID) -> String? {
        snapshot.notes.first { $0.id == noteId }.map { AnkiHTML.plain(AnkiHTML.splitMemo($0.back).answer) }
    }

    // MARK: 子カード

    /// サーバーが子カードに対応しているか(SQL 20261215010000_anki_child_cards.sql を実行したか)
    var supportsChildren: Bool { snapshot.presets.contains { $0.childSuggestAgainStreak != nil } }

    /// カードのデッキのプリセット
    func preset(forCard card: AnkiCard) -> AnkiPreset {
        deck(id: card.deckId).map { queue().preset(for: $0) } ?? .fallback
    }

    func card(id: UUID) -> AnkiCard? { snapshot.cards.first { $0.id == id } }

    /// その親の子カード(順番どおり)
    func children(of parentId: UUID) -> [AnkiCard] {
        snapshot.cards.filter { $0.parentCardId == parentId }
            .sorted { ($0.childOrder ?? Int.max, $0.id.uuidString) < ($1.childOrder ?? Int.max, $1.id.uuidString) }
    }

    /// その親の、まだ子にしていない下書き(12/12〜14 に分けた小さいカード。順番どおり)
    func drafts(of parentId: UUID) -> [AnkiCard] {
        snapshot.cards.filter { $0.draftParentCardId == parentId && $0.parentCardId == nil }
            .sorted { ($0.childOrder ?? Int.max, $0.id.uuidString) < ($1.childOrder ?? Int.max, $1.id.uuidString) }
    }

    /// 戻った親をまたまちがえて、子を「その日だけ」もう一度出しているところか
    func isRechecking(_ parent: AnkiCard) -> Bool {
        AnkiFamily.isRechecking(parent: parent.state, now: now())
            && !AnkiFamily.activeChildren(of: parent.id, in: snapshot.cards).isEmpty
    }

    /// その子がもう終わっているか。ふだん = 復習になり、間隔がプリセットの日数以上。
    /// 「その日だけ」もう一度出しているとき = 今日もう言えた(休みになった)
    func isChildDone(_ child: AnkiCard, of parent: AnkiCard) -> Bool {
        if isRechecking(parent) { return child.state.childState == AnkiCardState.childResting }
        return child.state.stage == .review && child.state.intervalDays >= preset(forCard: parent).childGraduateDays
    }

    /// 子の進み具合(「子 3 枚: 2 枚覚えた」)
    struct ChildProgress: Equatable {
        var total: Int
        var learned: Int
        var remaining: Int { max(total - learned, 0) }
    }

    func childProgress(of parent: AnkiCard) -> ChildProgress? {
        let kids = children(of: parent.id).filter { !$0.state.suspended }
        guard !kids.isEmpty else { return nil }
        return ChildProgress(total: kids.count, learned: kids.filter { isChildDone($0, of: parent) }.count)
    }

    /// 子を覚えているあいだ休んでいる親と、子を「その日だけ」もう一度出している親
    var pausedParents: [AnkiCard] {
        let active = Set(snapshot.cards.filter {
            !$0.state.suspended && $0.state.childState == AnkiCardState.childActive
        }.compactMap(\.parentCardId))
        let date = now()
        return snapshot.cards.filter {
            guard !$0.state.suspended else { return false }
            return $0.state.parentPaused
                || (active.contains($0.id) && AnkiFamily.isRechecking(parent: $0.state, now: date))
        }
    }

    /// 子カードを作る。端末ですぐ作って(親は休む)、裏でサーバーに送る(電波がなければ、あとで送る)
    func makeChildren(parent: AnkiCard, parts: [AnkiChildPart]) {
        guard !parts.isEmpty, snapshot.cards.contains(where: { $0.id == parent.id }) else { return }
        let op = AnkiChildOp(id: UUID(), kind: .makeChildren, at: now(), parentCardId: parent.id, parts: parts)
        touched.insert(op, in: snapshot)
        Self.applyLocally(op, to: &snapshot)
        pendingOps.append(op)
        save()
        Task { await push() }
    }

    /// 前に分けたカード(下書き)を子にする
    func useDrafts(parent: AnkiCard) {
        guard !drafts(of: parent.id).isEmpty else { return }
        let op = AnkiChildOp(id: UUID(), kind: .useDrafts, at: now(), parentCardId: parent.id)
        touched.insert(op, in: snapshot)
        Self.applyLocally(op, to: &snapshot)
        pendingOps.append(op)
        save()
        Task { await push() }
    }

    /// 「子カードを作る」「下書きを子にする」を、端末のデータにのせる(サーバーの anki_children_add /
    /// anki_drafts_attach と同じ結果になるように)。同じものを 2 回のせても 1 回分
    static func applyLocally(_ op: AnkiChildOp, to snap: inout AnkiSnapshot) {
        guard let p = snap.cards.firstIndex(where: { $0.id == op.parentCardId }) else { return }
        let parent = snap.cards[p]
        var changed = false
        switch op.kind {
        case .makeChildren:
            let parentNote = snap.notes.first { $0.id == parent.noteId }
            let tags = Array(Set((parentNote?.tags ?? []) + ["子カード"]).subtracting(["leech"])).sorted()
            for part in op.parts where !snap.cards.contains(where: { $0.id == part.cardId }) {
                snap.notes.append(AnkiNote(id: part.noteId, noteType: "Basic+++",
                                           fields: ["Front": part.front, "Back": part.back], tags: tags))
                var state = AnkiCardState(stage: .new)
                state.childState = AnkiCardState.childActive
                snap.cards.append(AnkiCard(id: part.cardId, noteId: part.noteId, deckId: parent.deckId,
                                           newPosition: parent.newPosition, version: 1, state: state,
                                           parentCardId: parent.id, childOrder: part.childOrder))
                for (i, k) in part.keywords.enumerated() {
                    snap.keywords.append(AnkiKeyword(id: UUID(), cardId: part.cardId, text: k.text, aliases: k.aliases,
                                                     match: k.match, required: k.required, sortOrder: (i + 1) * 10))
                }
                changed = true
            }
        case .useDrafts:
            let today = AnkiDay.key(of: op.at)
            for i in snap.cards.indices where snap.cards[i].draftParentCardId == parent.id && snap.cards[i].parentCardId == nil {
                snap.cards[i].parentCardId = parent.id
                var s = snap.cards[i].state
                s.suspended = false
                s.childState = AnkiCardState.childActive
                s.buriedUntil = nil
                switch s.stage {
                case .review: s.dueDay = min(s.dueDay ?? today, today)
                case .learning, .relearning: s.dueAt = min(s.dueAt ?? op.at, op.at)
                case .new: break
                }
                snap.cards[i].state = s
                changed = true
            }
        }
        if changed {
            snap.cards[p].state.parentPaused = true
            snap.cards[p].state.againStreak = 0
        }
    }

    /// カードの 4 つのボタンの結果
    func outcomes(for card: AnkiCard) -> [AnkiOutcome] {
        let q = queue()
        let preset = deck(id: card.deckId).map(q.preset(for:)) ?? .fallback
        let date = now()
        let outcomes = AnkiScheduler(preset: preset, now: date, dueCounts: AnkiQueue.dueCounts(cards: snapshot.cards))
            .outcomes(for: card)
        return AnkiHabitDrill.adjust(outcomes, card: card, drill: habitDrill(for: card), preset: preset, now: date)
    }

    /// このカードが「くせ直し」の途中なら、その続き(正しい言葉を見せる番か、見せない番か)
    func habitDrill(for card: AnkiCard) -> AnkiHabitDrill? {
        AnkiHabitDrill.current(for: card, validToday: queue().validToday)
    }

    /// 「難しい」をすすめる目安(今日の答えの平均時間の 1.5 倍)。オフなら nil
    var slowThresholdMs: Int? {
        guard suggestHardWhenSlow else { return nil }
        let times = snapshot.todayReviews.compactMap(\.msTotal).filter { $0 > 0 }
        guard times.count >= 5 else { return nil }
        return Int(Double(times.reduce(0, +)) / Double(times.count) * 1.5)
    }

    // MARK: 答える・取り消す

    /// ボタンを押したとき。端末のカードをすぐ書きかえ、記録を送る列に入れる。
    /// 子カードのしくみで知らせることがあれば返す(「子カードを作りますか?」など)
    @discardableResult
    func answer(card: AnkiCard, outcome: AnkiOutcome, details: AnkiAnswerDetails) -> AnkiAnswerEvent? {
        guard let index = snapshot.cards.firstIndex(where: { $0.id == card.id }) else { return nil }
        let before = snapshot.cards[index].state
        let drill = habitDrill(for: snapshot.cards[index])
        // 子カードのしくみ: もう一度の回数・親の休み・子の状態(サーバーの列が無いあいだは、何もしない)
        var family: AnkiFamily.Result = supportsChildren
            ? AnkiFamily.afterAnswer(card: snapshot.cards[index], state: outcome.state, rating: outcome.rating,
                                     cards: snapshot.cards, preset: preset(forCard: snapshot.cards[index]), now: now())
            : AnkiFamily.Result(state: outcome.state)
        // 正しい言葉を見て答えた分では、「もう一度」が続いた回数を 0 にもどさない
        // (なしで何度もまちがえるカードに、「子カードに分けますか?」を出せるように)
        if drill?.round == .show, outcome.rating > 1 { family.state.againStreak = before.againStreak }
        let habit = AnkiHabitDrill.next(current: drill, rating: outcome.rating, marked: details.habitWords,
                                        after: family.state)
        let note = self.note(for: card)
        let date = now()
        let missing = details.keywordResults.filter { !$0.found }.map(\.keyword)
        let kind: String = switch before.stage {
        case .new, .learning: "learn"
        case .review: "review"
        case .relearning: "relearn"
        }
        var upload = AnkiReviewUpload(
            id: UUID(), cardId: card.id, deckId: card.deckId, reviewedAt: date,
            frontSnapshot: note?.front, backSnapshot: note?.back,
            typedText: details.typedText.isEmpty ? nil : details.typedText,
            keywordResults: details.keywordResults.isEmpty ? nil : details.keywordResults,
            missingKeywords: missing, usedAi: details.usedAI, autoRating: details.autoRating,
            rating: outcome.rating,
            overridden: details.autoRating.map { $0 != outcome.rating } ?? false,
            msToFirstInput: details.msToFirstInput, msToCheck: details.msToCheck,
            msAnswerShown: details.msAnswerShown, msTotal: details.msTotal, msBackground: details.msBackground,
            insertEvents: details.typing.insertEvents, largestInsert: details.typing.largestInsert,
            typedChars: details.typing.typedChars, finalChars: details.typedText.count,
            deletedChars: details.typing.deletedChars,
            kind: kind, before: before, after: family.state, device: deviceName, appVersion: appVersion)
        upload.note = habit?.note
        if !family.changes.isEmpty { upload.family = family.changes }
        if outcome.leech {
            upload.addTags = ["leech"]
            if let n = snapshot.notes.firstIndex(where: { $0.id == card.noteId }),
               !snapshot.notes[n].tags.contains("leech") {
                snapshot.notes[n].tags.append("leech")
                touched.notes.insert(card.noteId)
            }
        }
        snapshot.cards[index].state = family.state
        applyFamily(family.changes)
        snapshot.todayReviews.append(AnkiTodayReview(
            id: upload.id, cardId: card.id, deckId: card.deckId, kind: kind, rating: outcome.rating,
            reviewedAt: date, msTotal: details.msTotal, beforeStage: before.stage, undoesReviewId: nil,
            note: upload.note))
        pending.append(upload)
        touched.insert(upload)
        undoStack.insert(upload.id, at: 0)
        save()
        Task { await push() }
        return family.event
    }

    /// 親・子の変化を、端末のカードにのせる(休み・子の状態・もう一度の回数・出る日時だけ)
    private func applyFamily(_ changes: [AnkiFamilyChange], to target: inout AnkiSnapshot) {
        for change in changes {
            guard let i = target.cards.firstIndex(where: { $0.id == change.cardId }) else { continue }
            target.cards[i].state.takeFamilyFields(from: change.after)
        }
    }

    private func applyFamily(_ changes: [AnkiFamilyChange]) {
        applyFamily(changes, to: &snapshot)
    }

    /// いちばん最近の答えを取り消す(記録は消さず、「取り消し」の記録を足す)。取り消したカードを返す
    @discardableResult
    func undo() -> AnkiCard? {
        guard let target = undoStack.first,
              let original = pending.first(where: { $0.id == target }) ?? lastSent[target],
              let cardId = original.cardId,
              let index = snapshot.cards.firstIndex(where: { $0.id == cardId }),
              let restored = original.before else { return nil }
        undoStack.removeFirst()
        let date = now()
        let current = snapshot.cards[index].state
        var upload = AnkiReviewUpload(
            id: UUID(), cardId: cardId, deckId: original.deckId, reviewedAt: date, rating: 0,
            kind: "undo", before: current, after: restored, device: deviceName, appVersion: appVersion,
            undoesReviewId: target)
        // その答えで変わった親・子も、もとにもどす
        if let family = original.family, !family.isEmpty {
            upload.family = family.map(\.reversed)
            applyFamily(upload.family ?? [])
        }
        snapshot.cards[index].state = restored
        snapshot.todayReviews.append(AnkiTodayReview(
            id: upload.id, cardId: cardId, deckId: original.deckId, kind: "undo", rating: 0,
            reviewedAt: date, msTotal: nil, beforeStage: current.stage, undoesReviewId: target))
        pending.append(upload)
        touched.insert(upload)
        save()
        Task { await push() }
        return snapshot.cards[index]
    }

    // MARK: あとで調べる(答えを見て、あとで調べたいと思ったカード)

    /// そのカードの「あとで調べる」のしるし(なければ nil)
    func lookupMark(cardId: UUID) -> AnkiLookupMark? {
        snapshot.lookupMarks.first { $0.cardId == cardId }
    }

    /// 「あとで調べる」を押して、説明を待っているか(このあいだは出ない)
    func isWaitingForExplanation(cardId: UUID) -> Bool {
        lookupMark(cardId: cardId)?.isWaiting ?? false
    }

    /// 「あとで調べる」がついているカード(新しくつけた順)。カードが消えたものは出さない
    var lookupCards: [AnkiLookupEntry] {
        let cards = Dictionary(snapshot.cards.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return snapshot.lookupMarks
            .sorted { $0.createdAt > $1.createdAt }
            .compactMap { mark in
                cards[mark.cardId].map { AnkiLookupEntry(card: $0, markedAt: mark.createdAt, isWaiting: mark.isWaiting) }
            }
    }

    /// 「あとで調べる」をつける・外す。端末ですぐ変えて、裏でサーバーに送る(電波がなければ、あとで送る)
    /// (答えの記録や FSRS には何もしない。つけると、説明が入るまでカードが出なくなる。外すとすぐ出る)
    /// 説明が入ったカードにもう一度つけると、また説明待ちになる
    func setLookup(cardId: UUID, on: Bool) {
        if on, isWaitingForExplanation(cardId: cardId) { return }
        if !on, lookupMark(cardId: cardId) == nil { return }
        let at = now()
        snapshot.lookupMarks.removeAll { $0.cardId == cardId }
        if on { snapshot.lookupMarks.append(AnkiLookupMark(cardId: cardId, createdAt: at)) }
        pendingLookups.removeAll { $0.cardId == cardId }
        pendingLookups.append(AnkiLookupMarkChange(cardId: cardId, on: on, at: at))
        save()
        Task { await push() }
    }

    /// サーバーから読んだしるしに、まだ送っていないつけ外しをのせる
    nonisolated static func applying(_ changes: [AnkiLookupMarkChange], to marks: [AnkiLookupMark]) -> [AnkiLookupMark] {
        var result = marks
        for change in changes {
            // 送れたかわからないまま残っている分より、あとに説明が入っていたら、説明待ちにもどさない(サーバーと同じ)
            if change.on, result.contains(where: { $0.cardId == change.cardId && ($0.explainedAt ?? .distantPast) >= change.at }) {
                continue
            }
            result.removeAll { $0.cardId == change.cardId }
            if change.on { result.append(AnkiLookupMark(cardId: change.cardId, createdAt: change.at)) }
        }
        return result
    }

    /// 送ったあとも取り消せるように、このアプリを開いているあいだは覚えておく
    private var lastSent: [UUID: AnkiReviewUpload] = [:]

    // MARK: 同期

    /// まだ送っていない答えを送ってから、サーバーの最新を読む。
    /// ふだんは前に読んだときから変わった分だけ。full = true なら、カードを全部読み直す
    func sync(full: Bool = false) async {
        guard !isSyncing else { return }
        isSyncing = true
        frontsDuringSync = []
        mistakesDuringSync = []
        defer { isSyncing = false }
        await push()
        // まだ送れていない分は、サーバーの行がこのあと変わるので、次の同期でも確かめる
        var unsent = AnkiTouched()
        for upload in pending { unsent.insert(upload) }
        for op in pendingOps { unsent.insert(op, in: snapshot) }
        unsent.notes.formUnion(pendingFronts.map(\.noteId))
        checking = touched
        touched = unsent
        do {
            var base: AnkiFetchBase?
            if !full, hasData, let mark = syncMark, mark.canReadChanges(at: now(), build: appVersion) {
                base = AnkiFetchBase(snapshot: snapshot, since: mark.since, touched: checking)
            }
            let fetched = try await api.fetchAnkiSnapshot(todayKey: AnkiDay.key(of: now()), base: base)
            var fresh = fetched.snapshot
            // ★ は別に読む(SQL をまだ実行していないなどで読めなくても、ほかのデータは使えるように)
            let marks = (try? await api.fetchAnkiClozeMarks()) ?? snapshot.clozeMarks
            fresh.clozeMarks = Self.applying(pendingMarks, to: marks)
            let highlights = (try? await api.fetchAnkiAnswerHighlights()) ?? snapshot.answerHighlights
            fresh.answerHighlights = Self.applying(pendingHighlights, to: highlights)
            let lookups = (try? await api.fetchAnkiLookupMarks()) ?? snapshot.lookupMarks
            fresh.lookupMarks = Self.applying(pendingLookups, to: lookups)
            fresh.mistakes = (try? await api.fetchAnkiMistakes()) ?? snapshot.mistakes
            // 送れていない「子カードを作る」と答えは、読んだデータの上にもう一度のせる
            // (電波がないあいだに作った子カード・答えを消さない)。古い順に
            var opIndex = 0
            for upload in pending {
                while opIndex < pendingOps.count, pendingOps[opIndex].at <= upload.reviewedAt {
                    Self.applyLocally(pendingOps[opIndex], to: &fresh)
                    opIndex += 1
                }
                guard let cardId = upload.cardId, let after = upload.after,
                      let i = fresh.cards.firstIndex(where: { $0.id == cardId }) else { continue }
                fresh.cards[i].state = after
                applyFamily(upload.family ?? [], to: &fresh)
                if !fresh.todayReviews.contains(where: { $0.id == upload.id }) {
                    fresh.todayReviews.append(AnkiTodayReview(
                        id: upload.id, cardId: cardId, deckId: upload.deckId, kind: upload.kind, rating: upload.rating,
                        reviewedAt: upload.reviewedAt, msTotal: upload.msTotal, beforeStage: upload.before?.stage,
                        undoesReviewId: upload.undoesReviewId, note: upload.note))
                }
            }
            while opIndex < pendingOps.count {
                Self.applyLocally(pendingOps[opIndex], to: &fresh)
                opIndex += 1
            }
            // まだ送れていない直しと、読んでいるあいだに直した分をのせる(子カードを作ったあとに)
            AnkiMistakeChange.apply(pendingMistakes + mistakesDuringSync, to: &fresh.mistakes)
            AnkiFrontEdit.apply(pendingFronts + frontsDuringSync, to: &fresh.notes)
            snapshot = fresh
            lastSyncedAt = now()
            syncMark = fetched.readAt.map {
                AnkiSyncMark(since: $0.addingTimeInterval(-AnkiSyncMark.overlap),
                             fullAt: base == nil ? now() : syncMark?.fullAt ?? now(), build: appVersion)
            }
            checking = AnkiTouched()
            problem = markProblem ?? highlightProblem ?? lookupProblem ?? editProblem
            save()
        } catch {
            touched.formUnion(checking)
            checking = AnkiTouched()
            if !ErrorText.isNetworkError(error) { problem = ErrorText.message(for: error) }
        }
    }

    private var isPushing = false

    /// 送る列にある答えを、古い順にまとめて送る
    func push() async {
        guard !isPushing else { return }
        isPushing = true
        defer { isPushing = false }
        var needsRefresh = false
        await pushMarks()
        await pushHighlights()
        await pushLookups()
        while !pending.isEmpty || !pendingOps.isEmpty {
            // 「子カードを作る」は、それより前の答えを送ってから送る(順番どおりに)
            if let op = pendingOps.first, pending.first.map({ $0.reviewedAt >= op.at }) ?? true {
                do {
                    try await api.sendAnkiChildOp(op)
                    pendingOps.removeAll { $0.id == op.id }
                    needsRefresh = true
                    save()
                    continue
                } catch {
                    if !ErrorText.isNetworkError(error) {
                        problem = "子カードをサーバーに送れませんでした(この端末には残っています)。"
                            + "SQL(20261215010000_anki_child_cards.sql)を実行したか確かめてください。"
                            + "(\(ErrorText.message(for: error)))"
                    }
                    return
                }
            }
            let limit = pendingOps.first?.at
            let batch = Array(pending.prefix { limit == nil || $0.reviewedAt < limit! }.prefix(100))
            do {
                let results = try await api.submitAnkiReviews(batch)
                let done = Set(results.map(\.reviewId))
                for upload in batch where done.contains(upload.id) { lastSent[upload.id] = upload }
                pending.removeAll { done.contains($0.id) }
                // サーバーのほうが新しい状態だった(ほかの端末・Claude が先に変えた)ときは、あとで読み直す
                if results.contains(where: { $0.inserted && !$0.applied }) { needsRefresh = true }
                save()
                if done.isEmpty { break }
            } catch {
                if ErrorText.isNetworkError(error) {
                    // 電波がないときに答えたしるし
                    let ids = Set(batch.map(\.id))
                    for i in pending.indices where ids.contains(pending[i].id) { pending[i].offline = true }
                    save()
                } else {
                    problem = ErrorText.message(for: error)
                }
                return
            }
        }
        // 子カードは、作ったことを先に送ってから(作ったばかりの子の問題文を直したときのため)
        await pushEdits()
        if needsRefresh {
            Task { await self.sync() }
        }
    }

    /// ★ を送れなかった理由(電波のせい以外)。読みこみがうまくいっても消さずに見せる
    private var markProblem: String?

    /// ★ のつけ外しを送る
    private func pushMarks() async {
        guard !pendingMarks.isEmpty else { markProblem = nil; return }
        let batch = pendingMarks
        do {
            try await api.setAnkiClozeMarks(batch)
            pendingMarks.removeAll { batch.contains($0) }
            markProblem = nil
            save()
        } catch {
            if !ErrorText.isNetworkError(error) {
                markProblem = "苦手マーク(★)をサーバーに送れませんでした(この端末には残っています)。"
                    + "SQL(20261214000000_anki_cloze_marks.sql)を実行したか確かめてください。"
                problem = markProblem
            }
        }
    }

    /// ハイライトを送れなかった理由(電波のせい以外)
    private var highlightProblem: String?

    /// ハイライトのつけ外しを送る
    private func pushHighlights() async {
        guard !pendingHighlights.isEmpty else { highlightProblem = nil; return }
        let batch = pendingHighlights
        do {
            try await api.setAnkiAnswerHighlights(batch)
            pendingHighlights.removeAll { batch.contains($0) }
            highlightProblem = nil
            save()
        } catch {
            if !ErrorText.isNetworkError(error) {
                highlightProblem = "ハイライトをサーバーに送れませんでした(この端末には残っています)。"
                    + "SQL(20261217000000_anki_answer_highlights.sql)を実行したか確かめてください。"
                problem = highlightProblem
            }
        }
    }

    /// 「あとで調べる」を送れなかった理由(電波のせい以外)
    private var lookupProblem: String?

    /// 「あとで調べる」のつけ外しを送る
    private func pushLookups() async {
        guard !pendingLookups.isEmpty else { lookupProblem = nil; return }
        let batch = pendingLookups
        do {
            try await api.setAnkiLookupMarks(batch)
            pendingLookups.removeAll { batch.contains($0) }
            lookupProblem = nil
            save()
        } catch {
            if !ErrorText.isNetworkError(error) {
                lookupProblem = "「あとで調べる」をサーバーに送れませんでした(この端末には残っています)。"
                    + "SQL(20261218000000_idle_time.sql)を実行したか確かめてください。"
                problem = lookupProblem
            }
        }
    }

    /// 問題文・よくある間違いを送れなかった理由(電波のせい以外)
    private var editProblem: String?

    /// 問題文の直しと「よくある間違い」の変更を送る
    private func pushEdits() async {
        guard !pendingFronts.isEmpty || !pendingMistakes.isEmpty else { editProblem = nil; return }
        let fronts = pendingFronts, mistakes = pendingMistakes
        do {
            try await api.editAnkiFronts(fronts)
            pendingFronts.removeAll { fronts.contains($0) }
            save()
            try await api.setAnkiMistakes(mistakes)
            pendingMistakes.removeAll { mistakes.contains($0) }
            editProblem = nil
            save()
            // 送っているあいだに、また直していたら続けて送る
            if !pendingFronts.isEmpty || !pendingMistakes.isEmpty { await pushEdits() }
        } catch {
            if !ErrorText.isNetworkError(error) {
                editProblem = "直した問題文・よくある間違いをサーバーに送れませんでした(この端末には残っています)。"
                    + "SQL(20261228100000_anki_app_edit.sql)を実行したか確かめてください。"
                problem = editProblem
            }
        }
    }

    /// ログアウトしたとき
    func clear() {
        snapshot = AnkiSnapshot()
        pending = []
        pendingMarks = []
        pendingOps = []
        pendingHighlights = []
        pendingLookups = []
        pendingMistakes = []
        pendingFronts = []
        editProblem = nil
        markProblem = nil
        highlightProblem = nil
        lookupProblem = nil
        lastSyncedAt = nil
        syncMark = nil
        touched = AnkiTouched()
        checking = AnkiTouched()
        undoStack = []
        planProgress = [:]
        planLines = []
        lastSent = [:]
        if let fileURL { try? FileManager.default.removeItem(at: fileURL) }
    }

    private func save() {
        guard let fileURL else { return }
        // 同期の途中でアプリが終わっても、確かめている分を忘れないように、いっしょに残す
        var unchecked = touched
        unchecked.formUnion(checking)
        let cache = AnkiCache(snapshot: snapshot, pending: pending, lastSyncedAt: lastSyncedAt, pendingMarks: pendingMarks,
                              pendingOps: pendingOps, pendingHighlights: pendingHighlights, pendingLookups: pendingLookups,
                              pendingMistakes: pendingMistakes, pendingFronts: pendingFronts,
                              syncMark: syncMark, touched: unchecked)
        guard let data = try? JSONEncoder().encode(cache) else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }
}
