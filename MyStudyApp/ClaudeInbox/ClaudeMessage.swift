import Foundation

// 「Claude に送る」のデータの形と、画面に出す言葉の決まり(通信も画面も使わない、ただの計算)。

/// claude_messages テーブルの1行
struct ClaudeMessage: Identifiable, Codable, Equatable, Sendable {
    enum Kind: String, Codable, CaseIterable, Sendable {
        case finished, question

        var title: String {
            switch self {
            case .finished: "早く終わった"
            case .question: "質問・そのほか"
            }
        }
    }

    /// 前に詰めた予定
    struct Move: Codable, Equatable, Sendable {
        var title: String
        var from: String
        var to: String
    }

    let id: UUID
    var kind: Kind
    var body: String
    var photos: [String]
    var createdAt: Date
    var notifiedAt: Date?
    var openedAt: Date?
    var moves: [Move]?
    var reply: String?
    var repliedAt: Date?
    var seenAt: Date?

    enum CodingKeys: String, CodingKey {
        case id, kind, body, photos, moves, reply
        case createdAt = "created_at"
        case notifiedAt = "notified_at"
        case openedAt = "opened_at"
        case repliedAt = "replied_at"
        case seenAt = "seen_at"
    }

    enum Status: Equatable {
        case notNotified   // 保存はできたが、Claude に合図が届いていない
        case notified      // 合図ずみ(まだ読んでいない)
        case reading       // Claude が読んでいる
        case stalled       // 時間がたっても返事が無い(もう一度合図できる)
        case replied
    }

    /// これより長く返事が無ければ、もう一度合図できる(サーバーの claude_message_claim と同じ10分)
    static let retryAfter: TimeInterval = 10 * 60

    func status(now: Date) -> Status {
        if repliedAt != nil { return .replied }
        guard let notifiedAt else { return .notNotified }
        if now.timeIntervalSince(notifiedAt) >= Self.retryAfter { return .stalled }
        return openedAt == nil ? .notified : .reading
    }

    var isUnseen: Bool { repliedAt != nil && seenAt == nil }
}

extension ClaudeMessage.Status {
    var text: String {
        switch self {
        case .notNotified: "保存しました。Claude への合図がまだです"
        case .notified: "Claude に合図を送りました"
        case .reading: "Claude が読んでいます"
        case .stalled: "返事がまだありません"
        case .replied: "返事が届きました"
        }
    }

    /// 「もう一度合図を送る」を出すか
    var canNudge: Bool { self == .notNotified || self == .stalled }
}

enum ClaudeInboxRules {
    /// やりとりを一度に読む件数
    static let pageSize = 10
    static let maxPhotos = 8
    static let maxBodyLength = 2000

    /// 「早く終わった」で選べる予定: 今がその時間の中にある、終わりの時刻が決まった勉強の予定
    static func finishable(items: [PlanItem], nowMinutes: Int) -> [PlanItem] {
        items.filter { item in
            guard item.isBlock, StudyKind.usesFocus(subject: item.subject, title: item.title),
                  let start = item.startMinutes, let end = item.endMinutes, item.endTime != nil else { return false }
            return start <= nowMinutes && nowMinutes < end
        }
    }

    /// 送れない理由(送れるなら nil)
    static func problem(kind: ClaudeMessage.Kind, body: String, photoCount: Int, item: PlanItem?) -> String? {
        let text = body.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.count > maxBodyLength { return "文は\(maxBodyLength)文字までです" }
        switch kind {
        case .finished:
            if item == nil { return "今の時間に、勉強の予定がありません" }
            if photoCount == 0 { return "答案の写真を付けてください" }
        case .question:
            if text.isEmpty && photoCount == 0 { return "文か写真を入れてください" }
        }
        return nil
    }

    /// 写真の置き場所(サーバーの決まりに合わせて、小文字の id にする)
    static func photoPath(userId: UUID, messageId: UUID, index: Int) -> String {
        "\(userId.uuidString.lowercased())/\(messageId.uuidString.lowercased())/\(index + 1).jpg"
    }
}
