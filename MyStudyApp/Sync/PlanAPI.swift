import Foundation

// サーバーとの読み書きの「約束ごと」。
// 本物は RemoteAPI(Supabase と通信)です。テストでは、通信しないニセモノに差しかえます。
protocol PlanAPI: Sendable {
    func fetchItems(from: String, to: String) async throws -> [PlanItem]
    func fetchDays(from: String, to: String) async throws -> [DayInfo]
    func updateProgress(id: UUID, done: Bool, doneAt: Date?, actualMinutes: Int?, actualOverride: Int?) async throws
    func saveReflection(userId: UUID, date: String, reflection: String) async throws
    /// タイマーの記録を送る(同じ id がすでにあれば何もしない)
    func insertSessions(_ sessions: [StudySession]) async throws
    /// その予定のタイマーの記録を全部読む(実績の時刻を手で直すとき)
    func fetchItemSessions(itemId: UUID) async throws -> [StudySession]
    /// 手で直した・足したタイマーの記録を送る(同じ id があれば上書き)
    func upsertSessions(_ sessions: [StudySession]) async throws
    /// 手で消したタイマーの記録を消す
    func deleteSessions(ids: [UUID]) async throws
    /// タイマーの記録に「止めた理由」を書く。その行がまだサーバーに無ければ false
    func setPauseReason(sessionId: UUID, reason: String) async throws -> Bool
    /// アプリで足した・直した予定を送る(id が同じ行があれば上書き)
    func upsertItems(_ items: [PlanItem]) async throws
    /// アプリで消した予定を消す
    func deleteItems(ids: [UUID]) async throws
}

// RemoteAPI は、すでに上の4つの関数を持っているので、そのまま約束を満たす
extension RemoteAPI: PlanAPI {}
