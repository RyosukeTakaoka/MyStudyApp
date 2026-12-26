import SwiftUI

/// 下のタブ。iPhone の標準のタブバーに出せるのは5つまでなので、答練と資料は1つのタブにまとめている
enum AppTab: String, CaseIterable, Hashable {
    case day, calendar, plans, anki, shelf

    var title: String {
        switch self {
        case .day: "今日"
        case .calendar: "カレンダー"
        case .plans: "ふりかえり"
        case .anki: "Anki"
        case .shelf: "答練・資料"
        }
    }

    var icon: String {
        switch self {
        case .day: "clock"
        case .calendar: "calendar"
        case .plans: "chart.bar"
        case .anki: "rectangle.on.rectangle.angled"
        case .shelf: "doc.text"
        }
    }
}

/// 「答練・資料」のタブで、どちらを出しているか
enum ShelfPage: String, CaseIterable {
    case exams = "答練", notes = "資料"
}

/// 答練と資料。画面の上のまん中で切りかえる
struct ShelfScreen: View {
    let examStore: ExamStore
    @AppStorage("shelf.page") private var page: ShelfPage = .exams

    var body: some View {
        switch page {
        case .exams: ExamsScreen(store: examStore, page: $page)
        case .notes: NotesScreen(page: $page)
        }
    }
}

/// 上のまん中に出す「答練 | 資料」の切りかえ
struct ShelfPicker: ToolbarContent {
    @Binding var page: ShelfPage

    var body: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            Picker("出すもの", selection: $page) {
                ForEach(ShelfPage.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .frame(width: 180)
        }
    }
}

extension View {
    /// Apple の標準のタブバーに出す名前と絵
    func appTab(_ tab: AppTab) -> some View {
        tabItem { Label(tab.title, systemImage: tab.icon) }
            .tag(tab)
    }

    /// リスト・設定の画面を、新しいデザインの背景の色にする
    func themedList() -> some View {
        scrollContentBackground(.hidden)
            .background(Theme.bg)
            .toolbarBackground(Theme.bg, for: .navigationBar)
    }
}
