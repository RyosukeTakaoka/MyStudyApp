import Foundation

/// 勉強のタイマーを止めた理由(1タップで選ぶ。選ばなくてもよい)。study_sessions.pause_reason に入る文字
enum PauseReason: String, CaseIterable, Codable, Sendable {
    case lookup = "調べ物"
    case restroom = "トイレ・水"
    case rest = "休憩"
    case otherStudy = "別の勉強へ"
    case none = "なんとなく"

    var systemImage: String {
        switch self {
        case .lookup: "magnifyingglass"
        case .restroom: "drop"
        case .rest: "cup.and.saucer"
        case .otherStudy: "arrow.triangle.swap"
        case .none: "ellipsis"
        }
    }
}

/// 止めた理由のうち、まだサーバーに送っていないもの(端末のファイルにためる)
/// ・タイマーの記録(study_sessions の行)を送ったあとで、その行の pause_reason だけを書く
/// ・送れなくても、ほかの同期は止めない。7日たっても送れないものは捨てる
@MainActor
final class PauseReasonQueue {
    struct Entry: Codable, Equatable, Sendable {
        var sessionId: UUID
        var reason: PauseReason
        var at: Date
    }

    private(set) var pending: [Entry] = []
    private let fileURL: URL?

    init(fileURL: URL? = PauseReasonQueue.defaultFileURL) {
        self.fileURL = fileURL
        if let fileURL, let data = try? Data(contentsOf: fileURL),
           let saved = try? JSONDecoder().decode([Entry].self, from: data) {
            pending = saved
        }
    }

    nonisolated static var defaultFileURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("pause-reasons.json")
    }

    /// ログアウトしたときに消す
    nonisolated static func clearSaved() {
        if let url = defaultFileURL { try? FileManager.default.removeItem(at: url) }
    }

    /// 理由を選んだ(同じ記録で選び直したら、新しいほうにする)
    func set(sessionId: UUID, reason: PauseReason, at: Date) {
        pending.removeAll { $0.sessionId == sessionId }
        pending.append(Entry(sessionId: sessionId, reason: reason, at: at))
        save()
    }

    /// 送り終わった・古すぎるものを取りのぞく
    func remove(sessionIds: Set<UUID>) {
        pending.removeAll { sessionIds.contains($0.sessionId) }
        save()
    }

    func dropOlder(than date: Date) {
        let before = pending.count
        pending.removeAll { $0.at < date }
        if pending.count != before { save() }
    }

    private func save() {
        guard let fileURL else { return }
        guard let data = try? JSONEncoder().encode(pending) else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }
}
