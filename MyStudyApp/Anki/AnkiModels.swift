import Foundation

// Anki のデータの形(Supabase の anki_* テーブルと同じ形)。
// 列の名前は snake_case(due_day など)、Swift では camelCase(dueDay)なので、CodingKeys で対応させています。

/// Anki の「1 日」。日本時間の 4:00 で日付が変わる(夜中の 3:59 は前の日)。
/// "2026-12-09" のような文字で表し、データベースの date 型と同じ形にしています。
enum AnkiDay {
    /// 4:00 で切りかえるために、日本時間(+9 時間)から 4 時間引く = +5 時間
    private static let shiftSeconds: Double = 5 * 3600

    /// 1970-01-01 から数えて何日目か(Anki の日)
    static func number(of date: Date) -> Int {
        Int(floor((date.timeIntervalSince1970 + shiftSeconds) / 86400))
    }

    static func key(of date: Date) -> String { key(number: number(of: date)) }

    static func key(number: Int) -> String {
        let date = Date(timeIntervalSince1970: Double(number) * 86400)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 1970, c.month ?? 1, c.day ?? 1)
    }

    static func number(of key: String) -> Int? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        guard let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else { return nil }
        return Int((date.timeIntervalSince1970 / 86400).rounded())
    }

    static func add(_ key: String, days: Int) -> String {
        guard let n = number(of: key) else { return key }
        return self.key(number: n + days)
    }
}

/// カードの段階
enum AnkiStage: String, Codable, Sendable {
    case new, learning, review, relearning
}

/// プリセット(Anki の「オプション」)
struct AnkiPreset: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    var name: String
    var newPerDay: Int
    var reviewsPerDay: Int
    var learnSteps: [Double]       // 分
    var relearnSteps: [Double]     // 分
    var desiredRetention: Double
    var fsrsParams: [Double]       // 空なら FSRS-6 の既定の値
    var maxInterval: Int
    var leechThreshold: Int
    var leechAction: Int           // 0 = 一時停止、1 = タグだけ
    var newGatherPriority: Int     // 0 = デッキ順、1 = 位置の小さい順
    var reviewOrder: Int
    var newMix: Int                // 0 = 混ぜる、1 = 復習のあと、2 = 復習の前
    /// その日の 1 周目(今日の復習と新規をすべて 1 回ずつ出し終えるまで)は、学習中のカードを出さない。
    /// 「もう一度」を押したカードは 1 周目の最後にまとめて出る。2 周目からは再学習ステップ(10 分など)どおり
    var againAfterFirstPass: Bool = false
    /// 子カード: 「もう一度」が何回続いたら子カードをすすめるか(子があれば、子をもう一度出す)。
    /// nil = サーバーに列がまだ無い(SQL 20261215010000_anki_child_cards.sql を実行していない)
    var childSuggestAgainStreak: Int?
    /// 子カード: 子が全部「復習」になり、間隔がこの日数以上になったら、親が次の日に戻る
    var childGraduateIntervalDays: Int?

    /// 子カードをすすめる「もう一度」の回数(初期値 2)
    var childAgainThreshold: Int { max(childSuggestAgainStreak ?? 2, 1) }
    /// 親が戻る、子の間隔の日数(初期値 2)
    var childGraduateDays: Int { max(childGraduateIntervalDays ?? 2, 1) }

    enum CodingKeys: String, CodingKey {
        case id, name
        case newPerDay = "new_per_day"
        case reviewsPerDay = "reviews_per_day"
        case learnSteps = "learn_steps"
        case relearnSteps = "relearn_steps"
        case desiredRetention = "desired_retention"
        case fsrsParams = "fsrs_params"
        case maxInterval = "max_interval"
        case leechThreshold = "leech_threshold"
        case leechAction = "leech_action"
        case newGatherPriority = "new_gather_priority"
        case reviewOrder = "review_order"
        case newMix = "new_mix"
        case againAfterFirstPass = "again_after_first_pass"
        case childSuggestAgainStreak = "child_suggest_again_streak"
        case childGraduateIntervalDays = "child_graduate_interval_days"
    }

    /// プリセットが無いデッキに使う値(Anki の初期設定と同じ)
    static let fallback = AnkiPreset(
        id: UUID(uuidString: "00000000-0000-0000-0000-000000000000")!, name: "既定",
        newPerDay: 20, reviewsPerDay: 200, learnSteps: [1, 10], relearnSteps: [10], desiredRetention: 0.9,
        fsrsParams: [], maxInterval: 36500, leechThreshold: 8, leechAction: 1, newGatherPriority: 0,
        reviewOrder: 0, newMix: 0)
}

extension AnkiPreset {
    // 列が無いとき(端末に残っている前の読みこみ・まだ列を足していないデータベース)は false として読む
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        newPerDay = try c.decode(Int.self, forKey: .newPerDay)
        reviewsPerDay = try c.decode(Int.self, forKey: .reviewsPerDay)
        learnSteps = try c.decode([Double].self, forKey: .learnSteps)
        relearnSteps = try c.decode([Double].self, forKey: .relearnSteps)
        desiredRetention = try c.decode(Double.self, forKey: .desiredRetention)
        fsrsParams = try c.decode([Double].self, forKey: .fsrsParams)
        maxInterval = try c.decode(Int.self, forKey: .maxInterval)
        leechThreshold = try c.decode(Int.self, forKey: .leechThreshold)
        leechAction = try c.decode(Int.self, forKey: .leechAction)
        newGatherPriority = try c.decode(Int.self, forKey: .newGatherPriority)
        reviewOrder = try c.decode(Int.self, forKey: .reviewOrder)
        newMix = try c.decode(Int.self, forKey: .newMix)
        againAfterFirstPass = try c.decodeIfPresent(Bool.self, forKey: .againAfterFirstPass) ?? false
        childSuggestAgainStreak = try c.decodeIfPresent(Int.self, forKey: .childSuggestAgainStreak)
        childGraduateIntervalDays = try c.decodeIfPresent(Int.self, forKey: .childGraduateIntervalDays)
    }
}

struct AnkiDeck: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    var name: String               // "鑑定評価基準::完璧に覚える系::総論5章"
    var presetId: UUID?
    var newLimit: Int?             // このデッキだけの上限(nil = プリセットどおり)
    var reviewLimit: Int?

    enum CodingKeys: String, CodingKey {
        case id, name
        case presetId = "preset_id"
        case newLimit = "new_limit"
        case reviewLimit = "review_limit"
    }

    /// 名前の最後の部分(画面に出す名前)
    var shortName: String { name.components(separatedBy: "::").last ?? name }
    /// 上のデッキから子デッキまでの名前(「論点 › 流れ › マスター問題集」)。カードがどこに入っているかを出すとき
    var pathText: String { name.components(separatedBy: "::").joined(separator: " › ") }
    /// 親デッキの名前(いちばん上なら nil)
    var parentName: String? {
        let parts = name.components(separatedBy: "::")
        return parts.count > 1 ? parts.dropLast().joined(separator: "::") : nil
    }
    var depth: Int { name.components(separatedBy: "::").count - 1 }

    /// other がこのデッキ自身か、その子・孫か
    func contains(_ other: AnkiDeck) -> Bool {
        other.name == name || other.name.hasPrefix(name + "::")
    }
}

struct AnkiNote: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    var noteType: String
    var fields: [String: String]
    var tags: [String]

    enum CodingKeys: String, CodingKey {
        case id, fields, tags
        case noteType = "note_type"
    }

    var front: String { fields["Front"] ?? fields.sorted { $0.key < $1.key }.first?.value ?? "" }
    var back: String { fields["Back"] ?? "" }
    /// 解説(出典・たとえ・考え方など、答えそのものでないもの)。HTML。
    /// 答えを見たあとに答えの下の別の枠で出すだけで、採点・色づけ・ハイライト・穴抜きには使わない
    var explanation: String { fields["解説"] ?? "" }
}

/// カードの「状態」(いつ出すか・どれくらい覚えているか)。
/// 答えたときの「前」と「後」(anki_reviews の before / after)にも、この形で入れます。
struct AnkiCardState: Codable, Equatable, Sendable {
    var stage: AnkiStage
    var suspended: Bool = false
    var buriedUntil: String?
    var dueAt: Date?               // 学習中: この時刻から出す
    var dueDay: String?            // 復習: この日(Anki の日)から出す
    var intervalDays: Int = 0
    var stability: Double?         // FSRS の安定性(日)
    var difficulty: Double?        // FSRS の難しさ(1〜10)
    var lastReviewAt: Date?
    var reps: Int = 0
    var lapses: Int = 0
    var learningStep: Int = 0
    /// 親カード: 子を覚えているあいだの休み(ユーザーの一時停止とは別)
    var parentPaused = false
    /// 子カード: "active"(出す)/ "resting"(親に戻ったので休み)。子でなければ nil
    var childState: String?
    /// 「もう一度」が何回続いているか(ほかのボタンで 0 にもどる)
    var againStreak = 0

    static let childActive = "active"
    static let childResting = "resting"

    enum CodingKeys: String, CodingKey {
        case stage, suspended, reps, lapses, stability, difficulty
        case buriedUntil = "buried_until"
        case dueAt = "due_at"
        case dueDay = "due_day"
        case intervalDays = "interval_days"
        case lastReviewAt = "last_review_at"
        case learningStep = "learning_step"
        case parentPaused = "parent_paused"
        case childState = "child_state"
        case againStreak = "again_streak"
    }

    init(stage: AnkiStage) { self.stage = stage }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        stage = try c.decodeIfPresent(AnkiStage.self, forKey: .stage) ?? .new
        suspended = try c.decodeIfPresent(Bool.self, forKey: .suspended) ?? false
        buriedUntil = try c.decodeIfPresent(String.self, forKey: .buriedUntil)
        dueAt = try c.decodeIfPresent(Date.self, forKey: .dueAt)
        dueDay = try c.decodeIfPresent(String.self, forKey: .dueDay)
        intervalDays = try c.decodeIfPresent(Int.self, forKey: .intervalDays) ?? 0
        stability = try c.decodeIfPresent(Double.self, forKey: .stability)
        difficulty = try c.decodeIfPresent(Double.self, forKey: .difficulty)
        lastReviewAt = try c.decodeIfPresent(Date.self, forKey: .lastReviewAt)
        reps = try c.decodeIfPresent(Int.self, forKey: .reps) ?? 0
        lapses = try c.decodeIfPresent(Int.self, forKey: .lapses) ?? 0
        learningStep = try c.decodeIfPresent(Int.self, forKey: .learningStep) ?? 0
        parentPaused = try c.decodeIfPresent(Bool.self, forKey: .parentPaused) ?? false
        childState = try c.decodeIfPresent(String.self, forKey: .childState)
        againStreak = try c.decodeIfPresent(Int.self, forKey: .againStreak) ?? 0
    }

    // null の列も書く(サーバーで「期日なし」にするため)
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(stage, forKey: .stage)
        try c.encode(suspended, forKey: .suspended)
        try c.encode(buriedUntil, forKey: .buriedUntil)
        try c.encode(dueAt, forKey: .dueAt)
        try c.encode(dueDay, forKey: .dueDay)
        try c.encode(intervalDays, forKey: .intervalDays)
        try c.encode(stability, forKey: .stability)
        try c.encode(difficulty, forKey: .difficulty)
        try c.encode(lastReviewAt, forKey: .lastReviewAt)
        try c.encode(reps, forKey: .reps)
        try c.encode(lapses, forKey: .lapses)
        try c.encode(learningStep, forKey: .learningStep)
        try c.encode(parentPaused, forKey: .parentPaused)
        try c.encode(childState, forKey: .childState)
        try c.encode(againStreak, forKey: .againStreak)
    }

    /// 親・子の変化で変わる項目(休み・子の状態・もう一度の回数・出る日時)だけを、other から写す。
    /// FSRS の記録(段階・S・D・間隔など)は写さない(サーバーの anki_apply_family と同じ)
    mutating func takeFamilyFields(from other: AnkiCardState) {
        parentPaused = other.parentPaused
        childState = other.childState
        againStreak = other.againStreak
        dueAt = other.dueAt
        dueDay = other.dueDay
    }
}

struct AnkiCard: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    var noteId: UUID
    var deckId: UUID
    var ord: Int
    var flag: Int
    var newPosition: Int?
    var decay: Double?
    var version: Int
    var state: AnkiCardState
    /// 子カードなら、親のカード
    var parentCardId: UUID?
    /// 子の順番(A1 = 1、A2 = 2 …)。下書きにも入っている
    var childOrder: Int?
    /// 12/12〜14 に分けた小さいカード(下書き)なら、元のカード
    var draftParentCardId: UUID?

    enum CodingKeys: String, CodingKey {
        case id, ord, flag, decay, version
        case noteId = "note_id"
        case deckId = "deck_id"
        case newPosition = "new_position"
        case parentCardId = "parent_card_id"
        case childOrder = "child_order"
        case draftParentCardId = "draft_parent_card_id"
    }

    init(id: UUID, noteId: UUID, deckId: UUID, ord: Int = 0, flag: Int = 0, newPosition: Int? = nil,
         decay: Double? = nil, version: Int = 0, state: AnkiCardState,
         parentCardId: UUID? = nil, childOrder: Int? = nil, draftParentCardId: UUID? = nil) {
        self.id = id; self.noteId = noteId; self.deckId = deckId; self.ord = ord; self.flag = flag
        self.newPosition = newPosition; self.decay = decay; self.version = version; self.state = state
        self.parentCardId = parentCardId; self.childOrder = childOrder; self.draftParentCardId = draftParentCardId
    }

    var isChild: Bool { parentCardId != nil }
    /// まだ子にしていない下書き
    var isDraft: Bool { draftParentCardId != nil && parentCardId == nil }

    // カードの状態の列は、同じ行の中にならんでいるので、同じところから読む
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        noteId = try c.decode(UUID.self, forKey: .noteId)
        deckId = try c.decode(UUID.self, forKey: .deckId)
        ord = try c.decodeIfPresent(Int.self, forKey: .ord) ?? 0
        flag = try c.decodeIfPresent(Int.self, forKey: .flag) ?? 0
        newPosition = try c.decodeIfPresent(Int.self, forKey: .newPosition)
        decay = try c.decodeIfPresent(Double.self, forKey: .decay)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 0
        parentCardId = try c.decodeIfPresent(UUID.self, forKey: .parentCardId)
        childOrder = try c.decodeIfPresent(Int.self, forKey: .childOrder)
        draftParentCardId = try c.decodeIfPresent(UUID.self, forKey: .draftParentCardId)
        state = try AnkiCardState(from: decoder)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(noteId, forKey: .noteId)
        try c.encode(deckId, forKey: .deckId)
        try c.encode(ord, forKey: .ord)
        try c.encode(flag, forKey: .flag)
        try c.encodeIfPresent(newPosition, forKey: .newPosition)
        try c.encodeIfPresent(decay, forKey: .decay)
        try c.encode(version, forKey: .version)
        try c.encodeIfPresent(parentCardId, forKey: .parentCardId)
        try c.encodeIfPresent(childOrder, forKey: .childOrder)
        try c.encodeIfPresent(draftParentCardId, forKey: .draftParentCardId)
        try state.encode(to: encoder)
    }
}

/// カードごとのキーワード(答えに入っていてほしい言葉)
struct AnkiKeyword: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    var cardId: UUID
    var text: String
    var aliases: [String]
    var match: String              // normal / exact
    var required: Bool
    var sortOrder: Int

    enum CodingKeys: String, CodingKey {
        case id, text, aliases, match, required
        case cardId = "card_id"
        case sortOrder = "sort_order"
    }
}

/// 今日の答えの記録(今日の新規の数を数えたり、取り消したりするため。必要な列だけ)
struct AnkiTodayReview: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    var cardId: UUID?
    var deckId: UUID?
    var kind: String
    var rating: Int
    var reviewedAt: Date
    var msTotal: Int?
    var beforeStage: AnkiStage?
    var undoesReviewId: UUID?
    /// 記録のメモ。「くせ直し」の続き(AnkiHabitDrill)が入っていることがある
    var note: String? = nil

    enum CodingKeys: String, CodingKey {
        case id, kind, rating, note
        case cardId = "card_id"
        case deckId = "deck_id"
        case reviewedAt = "reviewed_at"
        case msTotal = "ms_total"
        case beforeStage = "before_stage"
        case undoesReviewId = "undoes_review_id"
    }
}

/// 穴抜きの「言葉」(裏の答えの中で、その言葉の何回目か)。同じ言葉が 2 回出てきても区別できるように
struct AnkiClozeWord: Hashable, Sendable {
    var word: String
    /// 0 = 1回目
    var occurrence: Int
}

/// 穴抜きで、自分が苦手だと思った穴の ★(anki_cloze_marks の 1 行)。
/// ノートの言葉につくので、日がかわっても、次にそのカードが出たときも残る
struct AnkiClozeMark: Codable, Hashable, Sendable {
    var noteId: UUID
    var word: String
    var occurrence: Int

    var clozeWord: AnkiClozeWord { AnkiClozeWord(word: word, occurrence: occurrence) }

    enum CodingKeys: String, CodingKey {
        case word, occurrence
        case noteId = "note_id"
    }
}

/// ★ をつけた・外した記録(まだサーバーに送っていないもの)。anki_set_cloze_marks に送る形
struct AnkiClozeMarkChange: Codable, Equatable, Sendable {
    var mark: AnkiClozeMark
    var on: Bool

    enum CodingKeys: String, CodingKey {
        case on, word, occurrence
        case noteId = "note_id"
    }

    init(mark: AnkiClozeMark, on: Bool) {
        self.mark = mark
        self.on = on
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mark = AnkiClozeMark(noteId: try c.decode(UUID.self, forKey: .noteId),
                             word: try c.decode(String.self, forKey: .word),
                             occurrence: try c.decode(Int.self, forKey: .occurrence))
        on = try c.decode(Bool.self, forKey: .on)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(mark.noteId, forKey: .noteId)
        try c.encode(mark.word, forKey: .word)
        try c.encode(mark.occurrence, forKey: .occurrence)
        try c.encode(on, forKey: .on)
    }
}

/// 「あとで調べる」のしるし 1 つ(カードごと。anki_lookup_marks の 1 行)
struct AnkiLookupMark: Codable, Equatable, Sendable {
    var cardId: UUID
    var createdAt: Date
    /// 説明が入った時刻(チャットの Claude が anki_lookup_explained で入れる)。nil = 説明待ち
    var explainedAt: Date? = nil

    /// 説明待ち。このあいだは、カードを出さない・残りの枚数に数えない
    var isWaiting: Bool { explainedAt == nil }

    enum CodingKeys: String, CodingKey {
        case cardId = "card_id"
        case createdAt = "created_at"
        case explainedAt = "explained_at"
    }
}

/// 「あとで調べる」をつける・外す 1 回分(anki_set_lookup_marks に送る形)
struct AnkiLookupMarkChange: Codable, Equatable, Sendable {
    var cardId: UUID
    var on: Bool
    /// つけた時刻(一覧の並び順に使う)
    var at: Date

    enum CodingKeys: String, CodingKey {
        case on, at
        case cardId = "card_id"
    }
}

/// 「あとで調べる」の一覧の 1 行(カードと、しるしをつけた時刻)
struct AnkiLookupEntry: Identifiable, Equatable {
    var card: AnkiCard
    var markedAt: Date
    /// 説明待ち(false = 説明が入って、また出るようになった)
    var isWaiting: Bool
    var id: UUID { card.id }
}
