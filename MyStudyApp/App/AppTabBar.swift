import Observation
import SwiftUI
import UIKit

/// 下のタブ
enum AppTab: String, CaseIterable, Hashable {
    case calendar, day, plans, exams, anki, notes

    var title: String {
        switch self {
        case .calendar: "カレンダー"
        case .day: "今日"
        case .plans: "週・月"
        case .exams: "答練"
        case .anki: "Anki"
        case .notes: "資料"
        }
    }
}

/// 文字だけのタブバー。選んでいるタブの上に、黄色い線を出す。
/// (iPhone の標準のタブバーは6つ目から「その他」にまとまってしまうので、自分で作っている)
struct AppTabBar: View {
    let tabs: [AppTab]
    @Binding var selection: AppTab

    var body: some View {
        HStack(spacing: 0) {
            ForEach(tabs, id: \.self) { tab in
                let isOn = tab == selection
                Button {
                    selection = tab
                } label: {
                    VStack(spacing: 8) {
                        Capsule()
                            .fill(isOn ? Color.appYellow : Color.clear)
                            .frame(width: 22, height: 4)
                        Text(tab.title)
                            .font(.system(size: 11, weight: .bold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .foregroundStyle(isOn ? Theme.text : Theme.dim)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 10)
                    .padding(.bottom, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
            }
        }
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity)
        .background {
            Theme.bg
                .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
                .ignoresSafeArea(edges: .bottom)
        }
    }
}

/// 画面の入れ物: 上に選んだタブの中身、下に自作のタブバー。
/// 中身の切りかえは標準の TabView にまかせる(開いたタブの状態が残り、.onAppear なども今までどおり動く)。
/// カレンダーと今日は1つのページ(home)にまとめ、TabView の中は5つまでにする
struct AppTabFrame<Home: View, Others: View>: View {
    let tabs: [AppTab]
    @Binding var selection: AppTab
    @ViewBuilder let home: () -> Home
    @ViewBuilder let others: () -> Others
    @State private var keyboard = KeyboardWatcher()

    var body: some View {
        VStack(spacing: 0) {
            TabView(selection: page) {
                home()
                    .tag(AppTab.day)
                    .toolbar(.hidden, for: .tabBar)
                Group { others() }
                    .toolbar(.hidden, for: .tabBar)
            }
            if !keyboard.isShown {
                AppTabBar(tabs: tabs, selection: $selection)
            }
        }
        .background(Theme.bg.ignoresSafeArea())
        .ignoresSafeArea(.keyboard, edges: keyboard.isShown ? [] : .bottom)
    }

    /// TabView の中のどのページか(カレンダーと今日は、同じページ)
    private var page: Binding<AppTab> {
        Binding(get: { selection == .calendar ? .day : selection }, set: { selection = $0 })
    }
}

/// カレンダーと今日。両方とも消さずに重ねておき、選んだほうだけを見せる
/// (「今日」の画面は、タイマーや通知の見張りをしているので、カレンダーを見ているあいだも動かしておく)
struct HomePages<Calendar: View, Day: View>: View {
    let tab: AppTab
    @ViewBuilder let calendar: () -> Calendar
    @ViewBuilder let day: () -> Day

    var body: some View {
        ZStack {
            day()
                .opacity(tab == .calendar ? 0 : 1)
                .allowsHitTesting(tab != .calendar)
                .accessibilityHidden(tab == .calendar)
            calendar()
                .opacity(tab == .calendar ? 1 : 0)
                .allowsHitTesting(tab == .calendar)
                .accessibilityHidden(tab != .calendar)
        }
    }
}

/// キーボードが出ているか(出ているあいだは、タブバーをかくす)
@MainActor
@Observable
final class KeyboardWatcher {
    private(set) var isShown = false
    private var tokens: [NSObjectProtocol] = []

    init() {
        let center = NotificationCenter.default
        tokens = [
            center.addObserver(forName: UIResponder.keyboardWillShowNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.isShown = true }
            },
            center.addObserver(forName: UIResponder.keyboardWillHideNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.isShown = false }
            },
        ]
    }
}

extension View {
    /// リスト・設定の画面を、新しいデザインの背景の色にする
    func themedList() -> some View {
        scrollContentBackground(.hidden)
            .background(Theme.bg)
            .toolbarBackground(Theme.bg, for: .navigationBar)
    }
}
