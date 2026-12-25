import SwiftUI

struct AnkiLookupRoute: Hashable {}

// 「あとで調べる」の一覧。勉強中に答えを見て「あとで調べたい」としるしをつけたカードを、まとめて見る画面
// ・「説明待ち」のカードは、説明が入るまで勉強に出ない(残りの枚数にも入らない)。覚え具合・出る日は変えない
// ・チャットの Claude が解説を書くと「説明が入ったカード」に移り、また出るようになる
// ・自分で調べ終わったら「調べた」で一覧から外す(すぐ、また出るようになる)
struct AnkiLookupListView: View {
    let store: AnkiStore
    /// 答えを開いているカード
    @State private var opened: Set<UUID> = []

    var body: some View {
        let entries = store.lookupCards
        List {
            if entries.isEmpty {
                ContentUnavailableView {
                    Label("あとで調べるカードはありません", systemImage: "bookmark")
                } description: {
                    Text("勉強中に答えを見て「あとで調べる」を押すと、ここに並びます。説明が入るまで、そのカードは出ません。")
                }
            } else {
                section("説明待ち(まだ出ません)", entries.filter(\.isWaiting),
                        footer: "Claude が解説を入れると、また出るようになります。自分で調べ終わったら「調べた」を押すか、左にスワイプしてください。すぐにまた出るようになります。")
                section("説明が入ったカード(また出ます)", entries.filter { !$0.isWaiting },
                        footer: "「答えを見る」で解説を読めます。わかったら「調べた」で一覧から外してください。")
            }
        }
        .themedList()
        .navigationTitle("あとで調べる")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func section(_ title: String, _ entries: [AnkiLookupEntry], footer: String) -> some View {
        if !entries.isEmpty {
            Section {
                ForEach(entries) { entry in
                    row(entry.card, markedAt: entry.markedAt)
                }
            } header: {
                Text(title)
            } footer: {
                Text(footer)
            }
        }
    }

    private func row(_ card: AnkiCard, markedAt: Date) -> some View {
        let note = store.note(for: card)
        let isOpen = opened.contains(card.id)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if let deck = store.deck(id: card.deckId) {
                    Text(deck.shortName)
                }
                Text(markedAt.formatted(.dateTime.month().day().hour().minute()))
                Spacer()
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            cardText(note?.front ?? "", font: .subheadline, weight: .semibold)

            if isOpen {
                Divider()
                cardText(AnkiHTML.splitMemo(note?.back ?? "").answer, font: .callout, weight: .regular)
                AnkiExplanationView(html: store.explanation(for: card))
            }

            HStack {
                Button(isOpen ? "答えを隠す" : "答えを見る", systemImage: isOpen ? "eye.slash" : "eye") {
                    if isOpen { opened.remove(card.id) } else { opened.insert(card.id) }
                }
                .buttonStyle(.borderless)
                Spacer()
                Button("調べた", systemImage: "checkmark") {
                    store.setLookup(cardId: card.id, on: false)
                }
                .buttonStyle(.bordered)
            }
            .font(.footnote)
        }
        .padding(.vertical, 2)
        .swipeActions {
            Button("外す", systemImage: "bookmark.slash", role: .destructive) {
                store.setLookup(cardId: card.id, on: false)
            }
        }
    }

    /// カードの文。数式・表があるときは HTML のまま(式の形で見せる)
    @ViewBuilder
    private func cardText(_ html: String, font: Font, weight: Font.Weight) -> some View {
        if AnkiMath.needsWebView(html) {
            AnkiCardHTML(html: html, fontSize: UIFont.preferredFont(forTextStyle: .callout).pointSize)
        } else {
            Text(AnkiHTML.plain(html))
                .font(font.weight(weight))
                .lineLimit(isLong(html) ? 6 : nil)
        }
    }

    private func isLong(_ html: String) -> Bool { AnkiHTML.plain(html).count > 300 }
}
