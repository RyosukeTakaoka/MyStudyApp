import SwiftUI

// 「Anki」タブ: デッキの一覧(Anki のメイン画面と同じく、新規・学習中・復習の数を出す)。
struct AnkiDecksScreen: View {
    let store: AnkiStore
    /// 開いている(子デッキを見せている)デッキの名前
    @State private var expanded: Set<String> = []
    @State private var didSetDefaultExpansion = false
    @AppStorage("anki.suggestHardWhenSlow") private var suggestHardWhenSlow = false

    var body: some View {
        NavigationStack {
            Group {
                if store.hasData {
                    deckList
                } else if store.isSyncing {
                    ProgressView("読みこみ中…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ContentUnavailableView {
                        Label("Anki のデータがまだありません", systemImage: "rectangle.on.rectangle.angled")
                    } description: {
                        Text("Mac で移行スクリプト(scripts/anki_migrate/migrate.py)を実行すると、ここにデッキが出ます。")
                    } actions: {
                        Button("読み直す") { Task { await store.sync() } }
                    }
                }
            }
            .themedList()
            .navigationTitle("Anki")
            .navigationDestination(for: UUID.self) { deckId in
                AnkiStudyView(store: store, deckId: deckId)
            }
            .navigationDestination(for: AnkiTodayRoute.self) { _ in
                AnkiTodayNewView(store: store)
            }
            .navigationDestination(for: AnkiChildrenRoute.self) { _ in
                AnkiChildrenListView(store: store)
            }
            .navigationDestination(for: AnkiLookupRoute.self) { _ in
                AnkiLookupListView(store: store)
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { syncStatus }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Toggle("時間がかかったら「難しい」をすすめる", isOn: $suggestHardWhenSlow)
                        Button("今すぐ同期", systemImage: "arrow.triangle.2.circlepath") { Task { await store.sync() } }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            .refreshable { await store.sync() }
        }
        .task {
            store.suggestHardWhenSlow = suggestHardWhenSlow
            await store.sync()
        }
        .onChange(of: suggestHardWhenSlow) { _, on in store.suggestHardWhenSlow = on }
    }

    private var syncStatus: some View {
        HStack(spacing: 4) {
            if store.isSyncing {
                ProgressView().controlSize(.small)
            } else if !store.pending.isEmpty {
                Image(systemName: "icloud.slash")
                Text("未送信 \(store.pending.count)")
            } else if store.problem != nil {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(.appOrange)
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private var sortedDecks: [AnkiDeck] {
        store.snapshot.decks.sorted {
            $0.name.components(separatedBy: "::").lexicographicallyPrecedes($1.name.components(separatedBy: "::"))
        }
    }

    /// 親がすべて開いているデッキだけを出す
    private var visibleDecks: [AnkiDeck] {
        sortedDecks.filter { deck in
            var parent = deck.parentName
            while let p = parent {
                if !expanded.contains(p) { return false }
                parent = AnkiDeck(id: deck.id, name: p, presetId: nil, newLimit: nil, reviewLimit: nil).parentName
            }
            return true
        }
    }

    private var deckList: some View {
        let queue = store.queue()
        let names = Set(store.snapshot.decks.map(\.name))
        return List {
            if let problem = store.problem {
                Text(problem).font(.footnote).foregroundStyle(.appOrange)
            }
            // Anki を始める前に、今日出るカード(新規・学習中・復習)をまとめて覚える場所
            NavigationLink(value: AnkiTodayRoute()) {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("今日覚えるカード").font(.headline)
                        Text("今日出る \(queue.todayCards().count)枚を、Anki の前に覚える")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "text.book.closed.fill").foregroundStyle(.appOrange)
                }
            }
            // 勉強中に「あとで調べる」を押したカード(説明が入るまで、下の枚数に入らない)
            NavigationLink(value: AnkiLookupRoute()) {
                let lookups = store.lookupCards
                let waiting = lookups.filter(\.isWaiting).count
                Label {
                    Text("あとで調べる(説明待ち \(waiting)枚・説明あり \(lookups.count - waiting)枚)")
                        .font(.subheadline)
                } icon: {
                    Image(systemName: "bookmark.fill").foregroundStyle(.appBlue)
                }
            }
            // 子カードを覚えている親(自分の苦手)
            if !store.pausedParents.isEmpty {
                NavigationLink(value: AnkiChildrenRoute()) {
                    Label {
                        Text("子カードを覚えている親: \(store.pausedParents.count) 枚")
                            .font(.subheadline)
                    } icon: {
                        Image(systemName: "square.split.2x1").foregroundStyle(.appOrange)
                    }
                }
            }
            ForEach(visibleDecks) { deck in
                let hasChildren = names.contains { $0.hasPrefix(deck.name + "::") }
                HStack(spacing: 8) {
                    if hasChildren {
                        Button {
                            if expanded.contains(deck.name) { expanded.remove(deck.name) } else { expanded.insert(deck.name) }
                        } label: {
                            Image(systemName: expanded.contains(deck.name) ? "chevron.down" : "chevron.right")
                                .font(.caption.weight(.semibold))
                                .frame(width: 20)
                        }
                        .buttonStyle(.borderless)
                    } else {
                        Color.clear.frame(width: 20)
                    }
                    NavigationLink(value: deck.id) {
                        HStack {
                            Text(deck.shortName).lineLimit(1)
                            Spacer()
                            AnkiCountsView(counts: queue.counts(for: deck))
                        }
                    }
                }
                .padding(.leading, CGFloat(deck.depth) * 14)
            }
            if let last = store.lastSyncedAt {
                Text("最後の同期: \(last.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
        .listStyle(.plain)
        .onAppear {
            // はじめは、いちばん上のデッキだけ開いておく
            if !didSetDefaultExpansion {
                didSetDefaultExpansion = true
                expanded = Set(store.snapshot.decks.filter { $0.depth == 0 }.map(\.name))
            }
        }
    }
}

/// 新規(青)・学習中(赤)・復習(緑)の数。Anki と同じ色
struct AnkiCountsView: View {
    var counts: AnkiQueue.Counts
    /// 今出ているカードの種類(勉強画面だけ)。その数に下線を引く(Anki と同じ。いまどの種類をやっているかわかるように)
    var current: AnkiQueue.TodayKind? = nil

    var body: some View {
        HStack(spacing: 10) {
            number(counts.new, .appBlue, isCurrent: current == .new)
            number(counts.learning, .appRed, isCurrent: current == .learning)
            number(counts.review, .appGreen, isCurrent: current == .review)
        }
        .font(.subheadline.monospacedDigit())
    }

    private func number(_ n: Int, _ color: Color, isCurrent: Bool) -> some View {
        Text("\(n)")
            .fontWeight(isCurrent ? .bold : .regular)
            .foregroundStyle(n > 0 ? color : Color.secondary.opacity(0.5))
            .frame(minWidth: 24, alignment: .trailing)
            .overlay(alignment: .bottomTrailing) {
                if isCurrent {
                    // 数字の幅に合わせた太めの下線
                    Text("\(n)").fontWeight(.bold).hidden()
                        .overlay(alignment: .bottom) {
                            Capsule().fill(color).frame(height: 2.5).offset(y: 3)
                        }
                }
            }
            .accessibilityLabel(isCurrent ? "\(n)(いまのカードの種類)" : "\(n)")
    }
}
