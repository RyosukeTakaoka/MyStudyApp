import Foundation
import Supabase

/// 「Claude に送る」の通信(本物は RemoteAPI。テストではニセモノに差しかえる)
protocol ClaudeInboxAPI: Sendable {
    func canUseClaudeInbox() async throws -> Bool
    /// 新しい順に limit 件だけ読む(写真は枚数だけで、中身は読まない)
    func fetchClaudeMessages(limit: Int) async throws -> [ClaudeMessage]
    func uploadClaudePhoto(_ data: Data, path: String) async throws
    func sendClaudeMessage(id: UUID, kind: ClaudeMessage.Kind, body: String, photos: [String], itemId: UUID?) async throws
    /// Claude に合図を送る。返るのは notified / already / not_ready / failed
    func notifyClaude(id: UUID) async throws -> String
    func markClaudeRepliesSeen() async throws
}

extension RemoteAPI: ClaudeInboxAPI {
    func canUseClaudeInbox() async throws -> Bool {
        struct Row: Decodable { let user_id: UUID }
        let rows: [Row] = try await supabase.from("claude_inbox_users").select("user_id").limit(1).execute().value
        return !rows.isEmpty
    }

    func fetchClaudeMessages(limit: Int) async throws -> [ClaudeMessage] {
        try await supabase
            .from("claude_messages")
            .select("id, kind, body, photos, created_at, notified_at, opened_at, moves, reply, replied_at, seen_at")
            .order("created_at", ascending: false)
            .limit(limit)
            .execute()
            .value
    }

    func uploadClaudePhoto(_ data: Data, path: String) async throws {
        do {
            try await supabase.storage.from("claude-photos")
                .upload(path, data: data, options: FileOptions(contentType: "image/jpeg"))
        } catch let error as StorageError where error.statusCode == "409" || error.error == "Duplicate" {
            // 前に送ったときに、この写真はもう届いている(場所の名前は、写真を変えるたびに新しくなる)
        }
    }

    func sendClaudeMessage(id: UUID, kind: ClaudeMessage.Kind, body: String, photos: [String], itemId: UUID?) async throws {
        try await supabase
            .rpc("send_claude_message", params: SendParams(p_id: id, p_kind: kind.rawValue, p_body: body, p_photos: photos, p_item_id: itemId))
            .execute()
    }

    func notifyClaude(id: UUID) async throws -> String {
        struct Answer: Decodable { let status: String }
        let answer: Answer = try await supabase.functions
            .invoke("claude-message", options: FunctionInvokeOptions(body: ["id": id.uuidString.lowercased()]))
        return answer.status
    }

    func markClaudeRepliesSeen() async throws {
        try await supabase.rpc("see_claude_replies").execute()
    }
}

private struct SendParams: Encodable, Sendable {
    let p_id: UUID
    let p_kind: String
    let p_body: String
    let p_photos: [String]
    let p_item_id: UUID?
}
