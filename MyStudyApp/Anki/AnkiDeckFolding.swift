import Foundation

/// Anki タブのデッキの、開く・閉じる。自分で変えたデッキだけを名前で覚える(端末の中だけ。サーバーには送らない)。
/// まださわっていないデッキは、いちばん上だけ開いた形にする
struct AnkiDeckFolding: Equatable {
    private static let key = "anki.deckFolding"
    /// デッキの名前 → 開いているか
    private(set) var choices: [String: Bool] = [:]

    func isOpen(_ name: String) -> Bool { choices[name] ?? !name.contains("::") }

    mutating func toggle(_ name: String) { choices[name] = !isOpen(name) }

    static func load(_ defaults: UserDefaults = .standard) -> AnkiDeckFolding {
        AnkiDeckFolding(choices: defaults.dictionary(forKey: key) as? [String: Bool] ?? [:])
    }

    func save(_ defaults: UserDefaults = .standard) { defaults.set(choices, forKey: Self.key) }
}
