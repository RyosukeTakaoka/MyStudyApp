import SwiftUI

// 「Anki」タブ: デッキの一覧(Anki のメイン画面と同じく、新規・学習中・復習の数を出す)。
// 上に、今日の時間のデッキ(「16:30〜16:50 基準」。今日の Anki の予定から作る)を出す。

/// 時間のデッキを開く
struct AnkiSlotRoute: Hashable { var slotId: UUID }

struct AnkiDecksScreen: View {
    let store: AnkiStore
    /// 自分で開いた・閉じたデッキ(端末が覚えているので、アプリを開き直しても同じ)
    @State private var folding = AnkiDeckFolding.load()
    /// 「先に覚える」を開いている時間のデッキ
    @State private var learningSlot: AnkiTimeSlot?
    @State private var showDoneSlots = false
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
            .navigationDestination(for: AnkiSlotRoute.self) { route in
                AnkiStudyView(store: store, slotId: route.slotId)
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
                        // ふだんの同期は変わった分だけ。表示がおかしいときに、全部読み直す
                        Button("カードを全部読み直す", systemImage: "arrow.clockwise.icloud") { Task { await store.sync(full: true) } }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            .refreshable { await store.sync() }
            .sheet(item: $learningSlot) { slot in
                NavigationStack {
                    AnkiTodayNewView(store: store, onlyCardIds: learnIds(slot))
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("閉じる") { learningSlot = nil }
                            }
                        }
                }
            }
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
                if !folding.isOpen(p) { return false }
                parent = AnkiDeck(id: deck.id, name: p, presetId: nil, newLimit: nil, reviewLimit: nil).parentName
            }
            return true
        }
    }

    // MARK: 時間のデッキ

    /// 「先に覚える」に出すカード(決まっているカードと、これから出るカード)
    private func learnIds(_ slot: AnkiTimeSlot) -> Set<UUID> {
        Set(slot.parts.flatMap { $0.target.cards ?? [] } + store.slotCards(slot).map(\.id))
    }

    @ViewBuilder
    private func slotSection(queue: AnkiQueue) -> some View {
        let slots = store.timeSlots
        if !slots.isEmpty {
            let done = slots.filter(\.done)
            Section("今日の時間のデッキ") {
                ForEach(slots.filter { !$0.done }) { slotRow($0, queue: queue) }
                if !done.isEmpty {
                    DisclosureGroup("終わった予定 \(done.count)", isExpanded: $showDoneSlots) {
                        ForEach(done) { slotRow($0, queue: queue) }
                    }
                    .font(.subheadline)
                }
            }
        }
    }

    private func slotRow(_ slot: AnkiTimeSlot, queue: AnkiQueue) -> some View {
        let isNow = slot.isNow(minutes: DayKey.minutesOfDay(queue.now))
        return HStack(spacing: 8) {
            NavigationLink(value: AnkiSlotRoute(slotId: slot.id)) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(slot.title)
                            .font(.subheadline.weight(isNow ? .bold : .regular))
                            .fixedSize(horizontal: false, vertical: true)
                        Text((isNow ? "いま・" : "") + slot.progressText)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(isNow ? Color.appBlue : Color.secondary)
                    }
                    Spacer()
                    AnkiCountsView(counts: AnkiQueue.counts(of: queue.slotCards(slot.parts, hidden: slot.hidden)))
                }
            }
            Button { learningSlot = slot } label: {
                Image(systemName: "text.book.closed").font(.subheadline)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("\(slot.title)のカードを先に覚える")
        }
    }

    private var deckList: some View {
        let queue = store.queue()
        let names = Set(store.snapshot.decks.map(\.name))
        return List {
            if let problem = store.problem {
                Text(problem).font(.footnote).foregroundStyle(.appOrange)
            }
            slotSection(queue: queue)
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
                            folding.toggle(deck.name)
                            folding.save()
                        } label: {
                            Image(systemName: folding.isOpen(deck.name) ? "chevron.down" : "chevron.right")
                                .font(.caption.weight(.semibold))
                                .frame(width: 20)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("\(deck.shortName)を\(folding.isOpen(deck.name) ? "閉じる" : "開く")")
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
