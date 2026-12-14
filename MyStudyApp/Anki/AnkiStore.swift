import Foundation
import Observation

/// Anki のデータの読み書き(本物は RemoteAPI。テストではニセモノに差しかえる)
protocol AnkiAPI: Sendable {
    func fetchAnkiSnapshot(todayKey: String) async throws -> AnkiSnapshot
    func submitAnkiReviews(_ reviews: [AnkiReviewUpload]) async throws -> [AnkiSubmitResult]
    /// 穴抜きの ★ を全部読む
    func fetchAnkiClozeMarks() async throws -> [AnkiClozeMark]
    /// ★ をつける・外す(anki_set_cloze_marks)
    func setAnkiClozeMarks(_ changes: [AnkiClozeMarkChange]) async throws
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

    enum CodingKeys: String, CodingKey {
        case id, rating, overridden, kind, before, after, device, offline, note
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
}

extension AnkiCache {
    /// 前の版のアプリが保存したデータ(★ が無い)も読めるように
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        snapshot = try c.decodeIfPresent(AnkiSnapshot.self, forKey: .snapshot) ?? AnkiSnapshot()
        pending = try c.decodeIfPresent([AnkiReviewUpload].self, forKey: .pending) ?? []
        lastSyncedAt = try c.decodeIfPresent(Date.self, forKey: .lastSyncedAt)
        pendingMarks = try c.decodeIfPresent([AnkiClozeMarkChange].self, forKey: .pendingMarks) ?? []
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
        lastSyncedAt = cache.lastSyncedAt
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
            now: date)
    }

    func note(for card: AnkiCard) -> AnkiNote? { snapshot.notes.first { $0.id == card.noteId } }
    func deck(id: UUID) -> AnkiDeck? { snapshot.decks.first { $0.id == id } }
    func keywords(for card: AnkiCard) -> [AnkiKeyword] {
        snapshot.keywords.filter { $0.cardId == card.id }.sorted { $0.sortOrder < $1.sortOrder }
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

    /// カードの 4 つのボタンの結果
    func outcomes(for card: AnkiCard) -> [AnkiOutcome] {
        let q = queue()
        let preset = deck(id: card.deckId).map(q.preset(for:)) ?? .fallback
        return AnkiScheduler(preset: preset, now: now(), dueCounts: AnkiQueue.dueCounts(cards: snapshot.cards))
            .outcomes(for: card)
    }

    /// 「難しい」をすすめる目安(今日の答えの平均時間の 1.5 倍)。オフなら nil
    var slowThresholdMs: Int? {
        guard suggestHardWhenSlow else { return nil }
        let times = snapshot.todayReviews.compactMap(\.msTotal).filter { $0 > 0 }
        guard times.count >= 5 else { return nil }
        return Int(Double(times.reduce(0, +)) / Double(times.count) * 1.5)
    }

    // MARK: 答える・取り消す

    /// ボタンを押したとき。端末のカードをすぐ書きかえ、記録を送る列に入れる
    func answer(card: AnkiCard, outcome: AnkiOutcome, details: AnkiAnswerDetails) {
        guard let index = snapshot.cards.firstIndex(where: { $0.id == card.id }) else { return }
        let before = snapshot.cards[index].state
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
            kind: kind, before: before, after: outcome.state, device: deviceName, appVersion: appVersion)
        if outcome.leech {
            upload.addTags = ["leech"]
            if let n = snapshot.notes.firstIndex(where: { $0.id == card.noteId }),
               !snapshot.notes[n].tags.contains("leech") {
                snapshot.notes[n].tags.append("leech")
            }
        }
        snapshot.cards[index].state = outcome.state
        snapshot.todayReviews.append(AnkiTodayReview(
            id: upload.id, cardId: card.id, deckId: card.deckId, kind: kind, rating: outcome.rating,
            reviewedAt: date, msTotal: details.msTotal, beforeStage: before.stage, undoesReviewId: nil))
        pending.append(upload)
        undoStack.insert(upload.id, at: 0)
        save()
        Task { await push() }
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
        let upload = AnkiReviewUpload(
            id: UUID(), cardId: cardId, deckId: original.deckId, reviewedAt: date, rating: 0,
            kind: "undo", before: current, after: restored, device: deviceName, appVersion: appVersion,
            undoesReviewId: target)
        snapshot.cards[index].state = restored
        snapshot.todayReviews.append(AnkiTodayReview(
            id: upload.id, cardId: cardId, deckId: original.deckId, kind: "undo", rating: 0,
            reviewedAt: date, msTotal: nil, beforeStage: current.stage, undoesReviewId: target))
        pending.append(upload)
        save()
        Task { await push() }
        return snapshot.cards[index]
    }

    /// 送ったあとも取り消せるように、このアプリを開いているあいだは覚えておく
    private var lastSent: [UUID: AnkiReviewUpload] = [:]

    // MARK: 同期

    /// まだ送っていない答えを送ってから、サーバーの最新を読む
    func sync() async {
        guard !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }
        await push()
        do {
            var fresh = try await api.fetchAnkiSnapshot(todayKey: AnkiDay.key(of: now()))
            // ★ は別に読む(SQL をまだ実行していないなどで読めなくても、ほかのデータは使えるように)
            let marks = (try? await api.fetchAnkiClozeMarks()) ?? snapshot.clozeMarks
            fresh.clozeMarks = Self.applying(pendingMarks, to: marks)
            // 送れていない答えは、読んだデータの上にもう一度のせる(電波がないあいだの答えを消さない)
            for upload in pending {
                guard let cardId = upload.cardId, let after = upload.after,
                      let i = fresh.cards.firstIndex(where: { $0.id == cardId }) else { continue }
                fresh.cards[i].state = after
                if !fresh.todayReviews.contains(where: { $0.id == upload.id }) {
                    fresh.todayReviews.append(AnkiTodayReview(
                        id: upload.id, cardId: cardId, deckId: upload.deckId, kind: upload.kind, rating: upload.rating,
                        reviewedAt: upload.reviewedAt, msTotal: upload.msTotal, beforeStage: upload.before?.stage,
                        undoesReviewId: upload.undoesReviewId))
                }
            }
            snapshot = fresh
            lastSyncedAt = now()
            problem = markProblem
            save()
        } catch {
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
        while !pending.isEmpty {
            let batch = Array(pending.prefix(100))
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

    /// ログアウトしたとき
    func clear() {
        snapshot = AnkiSnapshot()
        pending = []
        pendingMarks = []
        markProblem = nil
        lastSyncedAt = nil
        undoStack = []
        lastSent = [:]
        if let fileURL { try? FileManager.default.removeItem(at: fileURL) }
    }

    private func save() {
        guard let fileURL else { return }
        let cache = AnkiCache(snapshot: snapshot, pending: pending, lastSyncedAt: lastSyncedAt, pendingMarks: pendingMarks)
        guard let data = try? JSONEncoder().encode(cache) else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }
}
