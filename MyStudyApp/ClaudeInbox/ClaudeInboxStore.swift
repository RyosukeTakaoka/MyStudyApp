import Foundation
import Observation

// 「Claude に送る」のデータを持つ場所。
//
// 送る順番: 写真をアップロード → メッセージを保存 → Claude に合図。
// 途中で電波が切れても、書いた文と写真は残っているので、もう一度押せば続きから送れる(二重にはならない)。
@MainActor
@Observable
final class ClaudeInboxStore {
    /// 書きかけの内容。画面を閉じても残す
    struct Draft {
        var kind: ClaudeMessage.Kind = .question { didSet { if kind != oldValue { id = UUID() } } }
        var body = "" { didSet { if body != oldValue { id = UUID() } } }
        /// 写真(小さくした JPEG)
        var photos: [Data] = [] { didSet { if photos != oldValue { id = UUID() } } }
        var itemId: UUID? { didSet { if itemId != oldValue { id = UUID() } } }
        /// 送る id。中身を変えたら新しくする(前に送りかけたものと混ざらないように)。
        /// 変えずに送り直したときは同じなので、二重に届かない
        private(set) var id = UUID()

        var isEmpty: Bool { body.isEmpty && photos.isEmpty }
    }

    /// この人が使えるか(使えなければ、入り口を出さない)
    private(set) var isAvailable: Bool
    /// 新しい順。たまっても重くならないように、最近の分(shownLimit 件)だけ持つ
    private(set) var messages: [ClaudeMessage] = []
    /// まだ読んでいない、もっと前のやりとりがあるか
    private(set) var hasOlder = false
    private(set) var isLoadingOlder = false
    private(set) var isSending = false
    /// 画面に出すお知らせ(送れなかった理由など)
    private(set) var problem: String?
    var draft = Draft()
    /// 新しく返事が届いたとき(知らせを出す・動いた予定を読み直す)
    var onReplied: (([ClaudeMessage]) -> Void)?

    private let userId: UUID
    private let api: ClaudeInboxAPI
    /// 今、何件まで読むか。「前のやりとりを見る」で増やし、画面を閉じたら元に戻す
    private var shownLimit = ClaudeInboxRules.pageSize
    private nonisolated static let availableKey = "claudeInbox.available"

    init(userId: UUID, api: ClaudeInboxAPI = RemoteAPI()) {
        self.userId = userId
        self.api = api
        isAvailable = UserDefaults.standard.bool(forKey: Self.availableKey)
    }

    nonisolated static func clearSaved() { UserDefaults.standard.removeObject(forKey: availableKey) }

    /// 返事を待っているか(待っているあいだは、こまめに読み直す)
    func isWaiting(now: Date = Date()) -> Bool {
        messages.contains { [.notified, .reading].contains($0.status(now: now)) }
    }

    var unseenCount: Int { messages.filter(\.isUnseen).count }

    func refresh() async {
        do {
            isAvailable = try await api.canUseClaudeInbox()
            UserDefaults.standard.set(isAvailable, forKey: Self.availableKey)
            guard isAvailable else { return }
            let limit = shownLimit
            // 1件多く読んで、もっと前の分があるかを知る
            let fetched = try await api.fetchClaudeMessages(limit: limit + 1)
            // 読んでいるあいだに件数が変わっていたら、使わない(新しい件数で読んだ分を消さないように)
            guard limit == shownLimit else { return }
            let latest = Array(fetched.prefix(limit))
            hasOlder = fetched.count > limit
            let before = Set(messages.filter { $0.repliedAt == nil }.map(\.id))
            // 変わっていなければ入れ直さない(待っているあいだ10秒ごとに読むので、画面のむだな描き直しを防ぐ)
            guard latest != messages else { return }
            messages = latest
            let replied = messages.filter { $0.repliedAt != nil && before.contains($0.id) }
            if !replied.isEmpty { onReplied?(replied) }
        } catch {
            // 電波がないときなど。前に読んだ分をそのまま出しておく
        }
    }

    /// もっと前のやりとりも読む
    func loadOlder() async {
        guard hasOlder, !isLoadingOlder else { return }
        isLoadingOlder = true
        defer { isLoadingOlder = false }
        shownLimit += ClaudeInboxRules.pageSize
        await refresh()
    }

    /// 画面を閉じたら、最近の分だけに戻す
    func forgetOlder() {
        shownLimit = ClaudeInboxRules.pageSize
        guard messages.count > shownLimit else { return }
        messages = Array(messages.prefix(shownLimit))
        hasOlder = true
    }

    /// 書いた内容を送る。送れたら true
    func send() async -> Bool {
        guard !isSending else { return false }
        isSending = true
        problem = nil
        defer { isSending = false }
        let sending = draft
        let paths = sending.photos.indices.map { ClaudeInboxRules.photoPath(userId: userId, messageId: sending.id, index: $0) }
        do {
            for (data, path) in zip(sending.photos, paths) { try await api.uploadClaudePhoto(data, path: path) }
            try await api.sendClaudeMessage(id: sending.id, kind: sending.kind, body: sending.body, photos: paths,
                                            itemId: sending.kind == .finished ? sending.itemId : nil)
        } catch {
            problem = ErrorText.isNetworkError(error)
                ? "電波がないので、送れませんでした。書いた文と写真は残っています。"
                : "送れませんでした。書いた文と写真は残っています。\n\(ErrorText.message(for: error))"
            return false
        }
        draft = Draft()
        await notify(sending.id)
        return true
    }

    /// もう一度、Claude に合図を送る
    func nudge(_ message: ClaudeMessage) async {
        guard !isSending else { return }
        isSending = true
        problem = nil
        defer { isSending = false }
        await notify(message.id)
    }

    private func notify(_ id: UUID) async {
        let status = (try? await api.notifyClaude(id: id)) ?? "failed"
        switch status {
        case "notified", "already": break
        case "not_ready": problem = "メッセージは保存しました。Claude への合図の準備(鍵)がまだなので、返事は来ません。"
        default: problem = "メッセージは保存しましたが、Claude に合図を送れませんでした。少し待って「もう一度合図を送る」を押してください。"
        }
        await refresh()
    }

    func markSeen() async {
        guard unseenCount > 0 else { return }
        do {
            try await api.markClaudeRepliesSeen()
            let now = Date()
            for index in messages.indices where messages[index].isUnseen { messages[index].seenAt = now }
        } catch { /* 次に開いたときに、また試す */ }
    }
}
