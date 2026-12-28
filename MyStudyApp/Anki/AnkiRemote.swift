import Foundation
import Supabase

// Anki のテーブルを読む・答えを送る(Supabase との通信)。
// 読むのは「自分の行だけ」(RLS)。書くのは anki_submit_reviews などの関数だけで、テーブルに直接は書きません。
extension RemoteAPI: AnkiAPI {
    func fetchAnkiSnapshot(todayKey: String) async throws -> AnkiSnapshot {
        async let presets: [AnkiPreset] = fetchAllRows("anki_presets")
        async let decks: [AnkiDeck] = fetchAllRows("anki_decks", columns: "id, name, preset_id, new_limit, review_limit")
        async let notes: [AnkiNote] = fetchAllRows("anki_notes", columns: "id, note_type, fields, tags", onlyAlive: true)
        async let cards: [AnkiCard] = fetchAllRows("anki_cards")
        async let keywords: [AnkiKeyword] = fetchAllRows("anki_card_keywords")
        async let today: [AnkiTodayReview] = supabase
            .from("anki_reviews")
            .select("id, card_id, deck_id, kind, rating, reviewed_at, ms_total, undoes_review_id, note, before_stage:before->>stage")
            .eq("anki_day", value: todayKey)
            .execute()
            .value
        return try await AnkiSnapshot(presets: presets, decks: decks, notes: notes, cards: cards,
                                      keywords: keywords, todayReviews: today)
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

    /// 1 回で読めるのは 1000 行までなので、1000 行ずつ全部読む
    private func fetchAllRows<T: Decodable & Sendable>(_ table: String, columns: String = "*",
                                                       onlyAlive: Bool = false, orderBy: String = "id") async throws -> [T] {
        var all: [T] = []
        let size = 1000
        var from = 0
        while true {
            var query = supabase.from(table).select(columns)
            if onlyAlive { query = query.is("deleted_at", value: nil) }
            let page: [T] = try await query
                .order(orderBy)
                .range(from: from, to: from + size - 1)
                .execute()
                .value
            all += page
            if page.count < size { return all }
            from += size
        }
    }
}
