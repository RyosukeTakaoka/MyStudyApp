import SwiftUI

// カードの「解説」(出典・たとえ・考え方・参考の文など、答えそのものでないもの)を出す枠。
// 答えを見たあとだけ、答えの下に出します。中身は AnkiCardHTML で出す(数式 \( \)・太字・<br>・画像が使える)。
// 解説は、採点(キーワード)・打った答えの色分け・ハイライト・穴抜き・子カードに分ける、のどれにも使いません。
struct AnkiExplanationView: View {
    var html: String

    var body: some View {
        if !Self.isBlank(html) {
            VStack(alignment: .leading, spacing: 4) {
                Text("解説")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                AnkiCardHTML(html: html, fontSize: UIFont.preferredFont(forTextStyle: .callout).pointSize)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            .accessibilityElement(children: .contain)
        }
    }

    /// 空か(文字も画像も無い)
    static func isBlank(_ html: String) -> Bool {
        if html.range(of: "<img", options: .caseInsensitive) != nil { return false }
        return AnkiHTML.plain(html).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
