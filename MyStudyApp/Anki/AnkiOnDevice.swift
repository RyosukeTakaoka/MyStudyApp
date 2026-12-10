import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

// iPhone の中だけで使える判定の道具(Linux のテストでは使わない)。

/// 漢字まじりの文を、ひらがなの読みにする(「原価法」→「げんかほう」)。iPhone の辞書を使う
enum AnkiReading {
    static func hiragana(_ text: String) -> String? {
        guard !text.isEmpty else { return nil }
        let cf = text as CFString
        let range = CFRange(location: 0, length: CFStringGetLength(cf))
        guard let tokenizer = CFStringTokenizerCreate(nil, cf, range, kCFStringTokenizerUnitWordBoundary,
                                                      Locale(identifier: "ja_JP") as CFLocale) else { return nil }
        var out = ""
        var type = CFStringTokenizerAdvanceToNextToken(tokenizer)
        while !type.isEmpty {
            let r = CFStringTokenizerGetCurrentTokenRange(tokenizer)
            if let latin = CFStringTokenizerCopyCurrentTokenAttribute(tokenizer, kCFStringTokenizerAttributeLatinTranscription) as? String {
                let mutable = NSMutableString(string: latin)
                CFStringTransform(mutable, nil, kCFStringTransformLatinHiragana, false)
                out += mutable as String
            } else if let piece = CFStringCreateWithSubstring(nil, cf, r) {
                out += piece as String
            }
            type = CFStringTokenizerAdvanceToNextToken(tokenizer)
        }
        return out.isEmpty ? nil : out
    }
}

/// 端末の AI(iOS 26 の Apple Intelligence)で、「言いかえ」でも意味が合っているかを調べる。
/// 使えない端末・3 秒で答えが出ないときは nil(AI なしの判定のまま)。答えは端末の外に出ません。
enum AnkiAIJudge {
    static func check(typed: String, keywords: [String], back: String) async -> [String: Bool]? {
        guard !keywords.isEmpty, !typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            return await withTaskGroup(of: [String: Bool]?.self) { group in
                group.addTask { await ask(typed: typed, keywords: keywords, back: back) }
                group.addTask {
                    try? await Task.sleep(for: .seconds(3))
                    return nil
                }
                let first = await group.next() ?? nil
                group.cancelAll()
                return first
            }
        }
        #endif
        return nil
    }

    #if canImport(FoundationModels)
    @available(iOS 26.0, *)
    private static func ask(typed: String, keywords: [String], back: String) async -> [String: Bool]? {
        guard case .available = SystemLanguageModel.default.availability else { return nil }
        let session = LanguageModelSession(instructions: """
            あなたは国家試験の暗記カードを採点する、きびしい採点係です。
            学生の答えの中に、キーワードとまったく同じ意味の言葉が、はっきり書かれているときだけ true にします。
            次のときは必ず false です: 書いていない・一部しか書いていない・似ているが意味がちがう・関係がありそうなだけ・
            ほかのキーワードの内容が書いてあるだけ。迷ったら false にしてください。
            正しい答えは参考です。正しい答えに書いてあることでも、学生の答えに書いていなければ false です。
            """)
        let list = keywords.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
        let prompt = """
            正しい答え(参考): \(AnkiHTML.plain(back).prefix(600))
            学生の答え: \(typed.prefix(600))
            キーワード:
            \(list)
            キーワードと同じ順に、学生の答えにはっきり書かれていれば true、そうでなければ false を返してください。
            """
        do {
            let response = try await session.respond(to: prompt, generating: AnkiAIVerdict.self)
            let flags = response.content.contains
            guard flags.count == keywords.count else { return nil }
            return Dictionary(uniqueKeysWithValues: zip(keywords, flags))
        } catch {
            return nil
        }
    }
    #endif
}

#if canImport(FoundationModels)
@available(iOS 26.0, *)
@Generable
struct AnkiAIVerdict {
    @Guide(description: "キーワードごとに、学生の答えに同じ意味の言葉がはっきり書かれていれば true。迷ったら false")
    var contains: [Bool]
}
#endif
