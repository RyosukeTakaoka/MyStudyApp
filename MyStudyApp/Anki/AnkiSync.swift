import Foundation

// Anki の同期で「前に読んだときから変わった分だけ」を読むための部品。
// 前は、アプリを開くたびに全カード(約 2,500 枚)を読み直していて、Supabase の無料の通信量をこえていました。
//
// しくみ
// 1. 前に読んだ時刻(サーバーの時計)よりあとに変わった行だけを読む(どのテーブルも updated_at が自動で新しくなる)
// 2. 端末にある分に重ねる。消えたノート(deleted_at)は外す
// 3. サーバーの行の数とくらべる。数がちがえば(キーワードを入れかえたなど)、そのテーブルだけ全部読み直す
// 4. 念のため、アプリの版が変わったときと 7 日に 1 回は、全部読み直す

/// 前にサーバーから読んだときのしるし(端末に保存する)
struct AnkiSyncMark: Codable, Equatable, Sendable {
    /// 次は、この時刻よりあとに変わった行を読む(サーバーの時計)
    var since: Date
    /// 最後に全部読んだ時刻(端末の時計)
    var fullAt: Date
    /// そのときのアプリの版。版が変わると、読む列が増えているかもしれないので、全部読み直す
    var build: String?

    /// 読んでいるあいだに変わった行を落とさないように、少し前から読み直す
    static let overlap: TimeInterval = 5 * 60
    /// 全部読み直す間隔
    static let fullInterval: TimeInterval = 7 * 86400

    /// 変わった分だけ読んでよいか(だめなら全部読む)
    func canReadChanges(at now: Date, build: String?) -> Bool {
        let age = now.timeIntervalSince(fullAt)
        return self.build == build && age >= 0 && age < Self.fullInterval
    }
}

/// 端末で先に変えたカード・ノート。次の同期で、変わっていなくてもサーバーの今の行を読んで確かめる
/// (サーバーが受け取らなかった答えが、端末にだけ残らないように)
struct AnkiTouched: Codable, Equatable, Sendable {
    var cards: Set<UUID> = []
    var notes: Set<UUID> = []

    mutating func formUnion(_ other: AnkiTouched) {
        cards.formUnion(other.cards)
        notes.formUnion(other.notes)
    }

    mutating func insert(_ upload: AnkiReviewUpload) {
        if let id = upload.cardId { cards.insert(id) }
        cards.formUnion((upload.family ?? []).map(\.cardId))
    }

    /// snapshot は、下書きのカードを調べるのに使う
    mutating func insert(_ op: AnkiChildOp, in snapshot: AnkiSnapshot) {
        cards.insert(op.parentCardId)
        cards.formUnion(op.parts.map(\.cardId))
        notes.formUnion(op.parts.map(\.noteId))
        if op.kind == .useDrafts {
            cards.formUnion(snapshot.cards.filter { $0.draftParentCardId == op.parentCardId }.map(\.id))
        }
    }
}

/// 変わった分だけ読むときの、もとになるデータ
struct AnkiFetchBase: Sendable {
    var snapshot: AnkiSnapshot
    var since: Date
    var touched: AnkiTouched
}

/// サーバーから読んだ結果
struct AnkiFetched: Sendable {
    var snapshot: AnkiSnapshot
    /// 読んだ時刻(サーバーの時計。いちばん早いもの)。わからなければ nil(次は全部読む)
    var readAt: Date?
}

/// 変わった行 1 つ。deletedAt が入っていたら、消えた行
struct AnkiChangedRow<Row: Decodable & Sendable>: Decodable, Sendable {
    var row: Row
    var deletedAt: String?

    private enum CodingKeys: String, CodingKey { case deletedAt = "deleted_at" }

    init(row: Row, deletedAt: String? = nil) {
        self.row = row
        self.deletedAt = deletedAt
    }

    init(from decoder: Decoder) throws {
        row = try Row(from: decoder)
        deletedAt = try decoder.container(keyedBy: CodingKeys.self).decodeIfPresent(String.self, forKey: .deletedAt)
    }
}

enum AnkiMerge {
    /// 端末にある行に、変わった行を重ねる。並びは、全部読んだときと同じ id の順
    static func merge<Row: Decodable & Identifiable & Sendable>(_ base: [Row], changed: [AnkiChangedRow<Row>]) -> [Row] where Row.ID == UUID {
        var rows = Dictionary(base.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        for item in changed {
            rows[item.row.id] = item.deletedAt == nil ? item.row : nil
        }
        return rows.values.map { ($0.id.uuidString, $0) }.sorted { $0.0 < $1.0 }.map(\.1)
    }

    /// 「since よりあとに変わった行」または「ids の行」を選ぶ条件(PostgREST の or の書き方)
    static func filter(since: Date, ids: Set<UUID>) -> String {
        let time = since.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
        let changed = "updated_at.gte.\(time)"
        guard !ids.isEmpty else { return changed }
        return changed + ",id.in.(" + ids.map(\.uuidString).sorted().joined(separator: ",") + ")"
    }

    /// 通信の返事の Date(例: "Sat, 02 Jan 2027 01:12:34 GMT")を読む
    static func serverDate(_ header: String?) -> Date? {
        guard let header else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return formatter.date(from: header)
    }
}
