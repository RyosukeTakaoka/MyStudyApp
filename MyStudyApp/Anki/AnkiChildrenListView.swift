import SwiftUI

struct AnkiChildrenRoute: Hashable {}

// 「子カードを覚えている親」の一覧。どのカードが苦手で、子をどこまで覚えたかを見る画面
struct AnkiChildrenListView: View {
    let store: AnkiStore

    var body: some View {
        List {
            Section {
                Text("子を全部覚える(全部「復習」になって、次が \(days) 日以上あとになる)と、親のカードが次の日に戻ってきます。"
                     + "戻った親をまた続けてまちがえたときは、子が今日だけもう1回ずつ出て、次の日はまた親が出ます。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            ForEach(store.pausedParents) { parent in
                Section {
                    ForEach(store.children(of: parent.id)) { child in
                        childRow(child, parent: parent)
                    }
                } header: {
                    VStack(alignment: .leading, spacing: 2) {
                        let front = store.note(for: parent)?.front ?? ""
                        if AnkiMath.needsWebView(front) {
                            // 数式・表があるときは HTML のまま(式の形で見せる)
                            AnkiCardHTML(html: "<div style=\"font-weight:600\">\(front)</div>",
                                         fontSize: UIFont.preferredFont(forTextStyle: .subheadline).pointSize)
                        } else {
                            Text(AnkiHTML.plain(front))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .textCase(nil)
                        }
                        if let progress = store.childProgress(of: parent) {
                            Text(store.isRechecking(parent)
                                 ? "今日だけもう1回: \(progress.total) 枚のうち \(progress.learned) 枚できた(明日は親)"
                                 : "子 \(progress.total) 枚: \(progress.learned) 枚覚えた(あと \(progress.remaining) 枚)")
                                .font(.caption)
                                .textCase(nil)
                        }
                    }
                }
            }
        }
        .themedList()
        .navigationTitle("子カード")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var days: Int {
        store.pausedParents.first.map { store.preset(forCard: $0).childGraduateDays } ?? 2
    }

    private func childRow(_ child: AnkiCard, parent: AnkiCard) -> some View {
        let learned = store.isChildDone(child, of: parent)
        return HStack(alignment: .top, spacing: 8) {
            Image(systemName: learned ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(learned ? Color.appGreen : Color.secondary)
            VStack(alignment: .leading, spacing: 2) {
                let back = store.note(for: child)?.back ?? ""
                if AnkiMath.needsWebView(back) {
                    AnkiCardHTML(html: back, fontSize: UIFont.preferredFont(forTextStyle: .callout).pointSize)
                } else {
                    Text(AnkiHTML.plain(back))
                        .font(.callout)
                        .lineLimit(3)
                }
                Text(status(child))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func status(_ child: AnkiCard) -> String {
        if child.state.suspended { return "一時停止中" }
        switch child.state.stage {
        case .new: return "新規(まだ見ていない)"
        case .learning, .relearning: return "学習中"
        case .review: return "復習(間隔 \(child.state.intervalDays) 日)"
        }
    }
}
