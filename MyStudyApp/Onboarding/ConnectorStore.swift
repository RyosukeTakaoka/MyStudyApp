import Foundation
import Observation
import Security
import Supabase

/// AI をつなぐための「あなた専用のURL」。
/// 鍵は URL の中に入っている。サーバーにはハッシュだけが残るので、URL そのものはこの端末の鍵束(Keychain)に置く
@MainActor
@Observable
final class ConnectorStore {
    static let shared = ConnectorStore()

    private(set) var url: String?
    /// AI が最後に使った時刻(nil = まだ一度も使われていない)
    private(set) var lastUsedAt: Date?
    private(set) var isWorking = false
    private(set) var problem: String?

    var isConnected: Bool { lastUsedAt != nil }

    private init() { url = Self.saved() }

    private struct Status: Decodable {
        var last_used_at: Date?
    }

    /// 作ってあるか・使われたかを確かめる
    func refresh() async {
        guard AppConfig.isConfigured, !DayGoalStore.shared.isGuest else { return }
        guard let rows: [Status] = try? await supabase.rpc("connector_status").execute().value else { return }
        lastUsedAt = rows.first?.last_used_at
        // サーバーの鍵が無くなっていたら(ほかの端末で切ったなど)、古い URL は出さない
        if rows.isEmpty, url != nil { forget() }
    }

    /// URL が無ければ作る。作り直すと、前の URL は使えなくなる
    func create(replacing: Bool = false) async {
        guard replacing || url == nil, !isWorking else { return }
        guard let base = AppConfig.supabaseURL, !DayGoalStore.shared.isGuest else {
            problem = "サインインすると、あなた専用のURLを作れます。"
            return
        }
        isWorking = true
        problem = nil
        defer { isWorking = false }
        let function = base.appendingPathComponent("functions/v1/mystudy-mcp")
        do {
            // つなぐ先がまだ無いときは、使えない URL を出さない(ある場合、GET には 405 が返る)
            let (_, response) = try await URLSession.shared.data(from: function)
            guard (response as? HTTPURLResponse)?.statusCode == 405 else {
                problem = "つなぐためのサーバーが、まだ用意されていません。先に「あとでつなぐ」で進んでください。"
                return
            }
            let token: String = try await supabase.rpc("create_connector_token").execute().value
            let text = function.appendingPathComponent(token).absoluteString
            url = text
            lastUsedAt = nil
            Self.save(text)
        } catch {
            problem = ErrorText.isNetworkError(error)
                ? "電波がないので、URLを作れませんでした。"
                : "URLを作れませんでした。先に「あとでつなぐ」で進んで、設定からやり直せます。"
        }
    }

    /// つながりを切る(URL は使えなくなる)
    func revoke() async {
        isWorking = true
        defer { isWorking = false }
        do {
            try await supabase.rpc("revoke_connector_token").execute()
            forget()
            problem = nil
        } catch {
            problem = "切れませんでした。電波を確かめて、もう一度押してください。"
        }
    }

    private func forget() {
        url = nil
        lastUsedAt = nil
        Self.clearSaved()
    }

    // MARK: 鍵束(Keychain)

    private nonisolated static var query: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "MyStudy.connector", kSecAttrAccount: "url"]
    }

    private nonisolated static func saved() -> String? {
        var query = query
        query[kSecReturnData] = true
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private nonisolated static func save(_ text: String) {
        SecItemDelete(query as CFDictionary)
        var item = query
        item[kSecValueData] = Data(text.utf8)
        item[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }

    /// ログアウトしたとき
    static func signedOut() {
        shared.forget()
    }

    nonisolated static func clearSaved() { SecItemDelete(query as CFDictionary) }
}
