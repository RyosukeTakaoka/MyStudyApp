import Foundation
import Supabase

// Anki のテーブルを読む・答えを送る(Supabase との通信)。
// 読むのは「自分の行だけ」(RLS)。書くのは anki_submit_reviews などの関数だけで、テーブルに直接は書きません。
extension RemoteAPI: AnkiAPI {
    /// base があれば、変わった分だけ読んで base に重ねる。なければ全部読む(AnkiSync.swift)
    func fetchAnkiSnapshot(todayKey: String, base: AnkiFetchBase?) async throws -> AnkiFetched {
        let old = base?.snapshot, touched = base?.touched
        // プリセットとデッキは小さいので、いつも全部読む
        async let presets: [AnkiPreset] = fetchAllRows("anki_presets")
        async let decks: [AnkiDeck] = fetchAllRows("anki_decks", columns: "id, name, preset_id, new_limit, review_limit")
        async let notes: AnkiRead<AnkiNote> = readTable(
            "anki_notes", columns: "id, note_type, fields, tags", hasDeletedAt: true,
            base: old?.notes, since: base?.since, check: touched?.notes ?? [])
        async let cards: AnkiRead<AnkiCard> = readTable(
            "anki_cards", base: old?.cards, since: base?.since, check: touched?.cards ?? [])
        async let keywords: AnkiRead<AnkiKeyword> = readTable(
            "anki_card_keywords", base: old?.keywords, since: base?.since)
        async let today: [AnkiTodayReview] = supabase
            .from("anki_reviews")
            .select("id, card_id, deck_id, kind, rating, reviewed_at, ms_total, undoes_review_id, note, before_stage:before->>stage")
            .eq("anki_day", value: todayKey)
            .execute()
            .value
        let snapshot = try await AnkiSnapshot(presets: presets, decks: decks, notes: notes.rows, cards: cards.rows,
                                              keywords: keywords.rows, todayReviews: today)
        let times = try await [notes.readAt, cards.readAt, keywords.readAt]
        return AnkiFetched(snapshot: snapshot, readAt: times.contains(nil) ? nil : times.compactMap { $0 }.min())
    }

    func submitAnkiReviews(_ reviews: [AnkiReviewUpload]) async throws -> [AnkiSubmitResult] {
        guard !reviews.isEmpty else { return [] }
        return try await supabase
            .rpc("anki_submit_reviews", params: SubmitParams(p_reviews: reviews))
            .execute()
            .value
    }

    func fetchAnkiClozeMarks() async throws -> [AnkiClozeMark] {
        try await fetchAllRows("anki_cloze_marks", columns: "note_id, word, occurrence", orderBy: "note_id")
    }

    func setAnkiClozeMarks(_ changes: [AnkiClozeMarkChange]) async throws {
        guard !changes.isEmpty else { return }
        try await supabase
            .rpc("anki_set_cloze_marks", params: MarkParams(p_marks: changes))
            .execute()
    }

    func fetchAnkiAnswerHighlights() async throws -> [AnkiClozeMark] {
        try await fetchAllRows("anki_answer_highlights", columns: "note_id, word, occurrence", orderBy: "note_id")
    }

    func setAnkiAnswerHighlights(_ changes: [AnkiClozeMarkChange]) async throws {
        guard !changes.isEmpty else { return }
        try await supabase
            .rpc("anki_set_answer_highlights", params: MarkParams(p_marks: changes))
            .execute()
    }

    func fetchAnkiMistakes() async throws -> [AnkiMistake] {
        try await fetchAllRows("anki_card_mistakes",
                               columns: "id, card_id, kind, text, aliases, correct, note, sort_order")
    }

    func setAnkiMistakes(_ changes: [AnkiMistakeChange]) async throws {
        guard !changes.isEmpty else { return }
        try await supabase
            .rpc("anki_app_set_mistakes", params: MistakeParams(p_changes: changes))
            .execute()
    }

    func editAnkiFronts(_ edits: [AnkiFrontEdit]) async throws {
        guard !edits.isEmpty else { return }
        try await supabase
            .rpc("anki_app_edit_fronts", params: FrontParams(p_edits: edits))
            .execute()
    }

    private struct MistakeParams: Encodable, Sendable {
        let p_changes: [AnkiMistakeChange]
    }

    private struct FrontParams: Encodable, Sendable {
        let p_edits: [AnkiFrontEdit]
    }

    func fetchAnkiLookupMarks() async throws -> [AnkiLookupMark] {
        try await fetchAllRows("anki_lookup_marks", columns: "card_id, created_at, explained_at", orderBy: "card_id")
    }

    func setAnkiLookupMarks(_ changes: [AnkiLookupMarkChange]) async throws {
        guard !changes.isEmpty else { return }
        try await supabase
            .rpc("anki_set_lookup_marks", params: LookupParams(p_marks: changes))
            .execute()
    }

    private struct LookupParams: Encodable, Sendable {
        let p_marks: [AnkiLookupMarkChange]
    }

    func sendAnkiChildOp(_ op: AnkiChildOp) async throws {
        switch op.kind {
        case .makeChildren:
            try await supabase
                .rpc("anki_app_make_children",
                     params: MakeChildrenParams(p_parent_card_id: op.parentCardId, p_parts: op.parts, p_at: op.at))
                .execute()
        case .useDrafts:
            try await supabase
                .rpc("anki_app_use_drafts", params: UseDraftsParams(p_parent_card_id: op.parentCardId, p_at: op.at))
                .execute()
        }
    }

    private struct MakeChildrenParams: Encodable, Sendable {
        let p_parent_card_id: UUID
        let p_parts: [AnkiChildPart]
        let p_at: Date
    }

    private struct UseDraftsParams: Encodable, Sendable {
        let p_parent_card_id: UUID
        let p_at: Date
    }

    private struct MarkParams: Encodable, Sendable {
        let p_marks: [AnkiClozeMarkChange]
    }

    private struct SubmitParams: Encodable, Sendable {
        let p_reviews: [AnkiReviewUpload]
    }

    private struct AnkiRead<Row: Sendable>: Sendable {
        var rows: [Row]
        /// 読み始めた時刻(サーバーの時計)
        var readAt: Date?
    }

    /// 1 つのテーブルを読む。base と since があれば、変わった行だけ読んで base に重ねる。
    /// 重ねたあとの数がサーバーとちがえば、そのテーブルは全部読み直す
    private func readTable<Row: Decodable & Identifiable & Sendable>(
        _ table: String, columns: String = "*", hasDeletedAt: Bool = false,
        base: [Row]?, since: Date?, check: Set<UUID> = []
    ) async throws -> AnkiRead<Row> where Row.ID == UUID {
        // 確かめる行が多いと URL が長くなりすぎるので、そのときは全部読む
        if let base, let since, check.count <= 100 {
            let changed: AnkiRead<AnkiChangedRow<Row>> = try await fetchPages(
                table, columns: hasDeletedAt ? columns + ", deleted_at" : columns,
                filter: AnkiMerge.filter(since: since, ids: check))
            let merged = AnkiMerge.merge(base, changed: changed.rows)
            if merged.count == (try await countRows(table, onlyAlive: hasDeletedAt)) {
                return AnkiRead(rows: merged, readAt: changed.readAt)
            }
        }
        return try await fetchPages(table, columns: columns, onlyAlive: hasDeletedAt)
    }

    /// 行の数だけを聞く(中身は送られてこない)
    private func countRows(_ table: String, onlyAlive: Bool) async throws -> Int? {
        var query = supabase.from(table).select("id", head: true, count: .exact)
        if onlyAlive { query = query.is("deleted_at", value: nil) }
        return try await query.execute().count
    }

    private func fetchAllRows<T: Decodable & Sendable>(_ table: String, columns: String = "*",
                                                       orderBy: String = "id") async throws -> [T] {
        try await fetchPages(table, columns: columns, orderBy: orderBy).rows
    }

    /// 1 回で読めるのは 1000 行までなので、1000 行ずつ全部読む
    private func fetchPages<T: Decodable & Sendable>(_ table: String, columns: String, onlyAlive: Bool = false,
                                                     filter: String? = nil, orderBy: String = "id") async throws -> AnkiRead<T> {
        var all: [T] = []
        var readAt: Date?
        let size = 1000
        var from = 0
        while true {
            var query = supabase.from(table).select(columns)
            if onlyAlive { query = query.is("deleted_at", value: nil) }
            if let filter { query = query.or(filter) }
            let page: PostgrestResponse<[T]> = try await query
                .order(orderBy)
                .range(from: from, to: from + size - 1)
                .execute()
            if from == 0 { readAt = AnkiMerge.serverDate(page.response.value(forHTTPHeaderField: "Date")) }
            all += page.value
            if page.value.count < size { return AnkiRead(rows: all, readAt: readAt) }
            from += size
        }
    }
}
