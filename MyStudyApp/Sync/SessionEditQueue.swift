import Foundation

/// タイマーの記録(study_sessions)を、あとから手で「直した・足した・消した」記録(まだサーバーに送っていないもの)
enum SessionEdit: Codable, Equatable, Sendable {
    /// 直した・足した(行をまるごと上書き)
    case upsert(StudySession)
    /// 消した
    case delete(UUID)

    var sessionId: UUID {
        switch self {
        case .upsert(let session): return session.id
        case .delete(let id): return id
        }
    }
}

/// まだ送っていない、タイマーの記録の手直しをためておく場所(端末のファイル)。
/// 同じ記録への手直しは、いちばん新しいものだけを残す
@MainActor
final class SessionEditQueue {
    private(set) var pending: [SessionEdit] = []
    private let fileURL: URL?

    init(fileURL: URL? = SessionEditQueue.defaultFileURL) {
        self.fileURL = fileURL
        if let fileURL, let data = try? Data(contentsOf: fileURL),
           let saved = try? JSONDecoder().decode([SessionEdit].self, from: data) {
            pending = saved
        }
    }

    nonisolated static var defaultFileURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("session-edits.json")
    }

    nonisolated static func clearSaved() {
        if let url = defaultFileURL { try? FileManager.default.removeItem(at: url) }
    }

    func add(_ edit: SessionEdit) {
        pending.removeAll { $0.sessionId == edit.sessionId }
        pending.append(edit)
        save()
    }

    /// 送り終わったものを取りのぞく(送っているあいだに、さらに直されたものは残す)
    func remove(_ sent: [SessionEdit]) {
        pending.removeAll { sent.contains($0) }
        save()
    }

    /// まだ送っていない手直しを、記録の一覧に当てはめる
    func applied(to sessions: [StudySession]) -> [StudySession] {
        var byId = Dictionary(sessions.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        for edit in pending {
            switch edit {
            case .upsert(let session): byId[session.id] = session
            case .delete(let id): byId[id] = nil
            }
        }
        return Array(byId.values)
    }

    private func save() {
        guard let fileURL, let data = try? JSONEncoder().encode(pending) else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }
}
