import Foundation

/// タイマーの1区間(始めた/再開した時刻 〜 一時停止・終了した時刻)。study_sessions テーブルの1行
struct StudySession: Codable, Equatable, Sendable {
    /// アプリで決める id(送り直しても、サーバーで二重にならないように)
    let id: UUID
    let itemId: UUID
    /// その予定の日付("2026-11-13" の形。わからなければ nil)
    let itemDate: String?
    let title: String
    let subject: String
    let startedAt: Date
    let endedAt: Date
    /// 止めた理由: pause / stop / done / auto / switch
    let endReason: String

    enum CodingKeys: String, CodingKey {
        case id, title, subject
        case itemId = "item_id"
        case itemDate = "item_date"
        case startedAt = "started_at"
        case endedAt = "ended_at"
        case endReason = "end_reason"
    }

    /// サーバーに送るときの形。日時は、末尾に「Z」(世界標準時)を付けた文字にする
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        let style = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        try c.encode(id, forKey: .id)
        try c.encode(itemId, forKey: .itemId)
        try c.encode(itemDate, forKey: .itemDate)
        try c.encode(title, forKey: .title)
        try c.encode(subject, forKey: .subject)
        try c.encode(startedAt.formatted(style), forKey: .startedAt)
        try c.encode(endedAt.formatted(style), forKey: .endedAt)
        try c.encode(endReason, forKey: .endReason)
    }

    init(id: UUID = UUID(), itemId: UUID, itemDate: String?, title: String, subject: String,
         startedAt: Date, endedAt: Date, endReason: String) {
        self.id = id
        self.itemId = itemId
        self.itemDate = itemDate
        self.title = title
        self.subject = subject
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.endReason = endReason
    }

    /// 時刻だけを変えたもの(手で直すとき)
    func with(startedAt: Date, endedAt: Date) -> StudySession {
        StudySession(id: id, itemId: itemId, itemDate: itemDate, title: title, subject: subject,
                     startedAt: startedAt, endedAt: endedAt, endReason: endReason)
    }

    /// 区間の合計(分)。重なっているところは1回だけ数える(サーバーの session_minutes と同じ)。区間が無ければ nil
    static func mergedMinutes(_ sessions: [StudySession]) -> Int? {
        guard !sessions.isEmpty else { return nil }
        let sorted = sessions.sorted { ($0.startedAt, $0.endedAt) < ($1.startedAt, $1.endedAt) }
        var total: TimeInterval = 0
        var start = sorted[0].startedAt, end = sorted[0].endedAt
        for s in sorted.dropFirst() {
            if s.startedAt > end {
                total += end.timeIntervalSince(start)
                start = s.startedAt
                end = s.endedAt
            } else {
                end = max(end, s.endedAt)
            }
        }
        total += end.timeIntervalSince(start)
        return Int((total / 60).rounded())
    }

    /// 日時の文字を読む。小数の秒があってもなくても読める(サーバーは 2026-11-13T07:30:00+00:00 の形で返す)
    static func parseDate(_ text: String) throws -> Date {
        if let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(text) { return date }
        return try Date.ISO8601FormatStyle().parse(text)
    }

    /// 端末に保存したもの・サーバーから読んだものを読み直すとき
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        itemId = try c.decode(UUID.self, forKey: .itemId)
        itemDate = try c.decodeIfPresent(String.self, forKey: .itemDate)
        title = try c.decode(String.self, forKey: .title)
        subject = try c.decode(String.self, forKey: .subject)
        startedAt = try Self.parseDate(c.decode(String.self, forKey: .startedAt))
        endedAt = try Self.parseDate(c.decode(String.self, forKey: .endedAt))
        endReason = try c.decode(String.self, forKey: .endReason)
    }
}

/// まだサーバーに送っていないタイマーの記録をためておく場所(端末のファイル)
@MainActor
final class SessionQueue {
    private(set) var pending: [StudySession] = []
    private let fileURL: URL?

    init(fileURL: URL? = SessionQueue.defaultFileURL) {
        self.fileURL = fileURL
        if let fileURL, let data = try? Data(contentsOf: fileURL),
           let saved = try? JSONDecoder().decode([StudySession].self, from: data) {
            pending = saved
        }
    }

    nonisolated static var defaultFileURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("study-sessions.json")
    }

    /// ログアウトしたときに消す
    nonisolated static func clearSaved() {
        if let url = defaultFileURL { try? FileManager.default.removeItem(at: url) }
    }

    func append(_ session: StudySession) {
        pending.append(session)
        save()
    }

    /// まだ送っていない記録の時刻を直す(送る前なら、ここを書きかえるだけでよい)
    func replace(_ session: StudySession) {
        guard let index = pending.firstIndex(where: { $0.id == session.id }) else { return }
        pending[index] = session
        save()
    }

    func contains(id: UUID) -> Bool { pending.contains { $0.id == id } }

    /// 送り終わったものを取りのぞく
    func remove(ids: Set<UUID>) {
        pending.removeAll { ids.contains($0.id) }
        save()
    }

    private func save() {
        guard let fileURL, let data = try? JSONEncoder().encode(pending) else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }
}
