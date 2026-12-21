import SwiftUI

struct AnkiLookupRoute: Hashable {}

// 「あとで調べる」の一覧。勉強中に答えを見て「あとで調べたい」としるしをつけたカードを、まとめて見る画面
// ・答えのボタン(もう一度・良い など)や FSRS には何もしない。しるしをつけ外しするだけ
// ・調べ終わったら「調べた」で一覧から外す
struct AnkiLookupListView: View {
    let store: AnkiStore
    /// 答えを開いているカード
    @State private var opened: Set<UUID> = []

    var body: some View {
        List {
            if store.lookupCards.isEmpty {
                ContentUnavailableView {
                    Label("あとで調べるカードはありません", systemImage: "bookmark")
                } description: {
                    Text("勉強中に答えを見て「あとで調べる」を押すと、ここに並びます。")
                }
            } else {
                Section {
                    ForEach(store.lookupCards) { entry in
                        row(entry.card, markedAt: entry.markedAt)
                    }
                } footer: {
                    Text("調べ終わったら「調べた」を押すか、左にスワイプすると一覧から外れます(カードの予定は変わりません)。")
                }
            }
        }
        .navigationTitle("あとで調べる")
        .navigationBarTitleDisplayMode(.inline)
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
