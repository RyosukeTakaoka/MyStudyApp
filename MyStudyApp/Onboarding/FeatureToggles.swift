import SwiftUI

/// 通知・ロック画面のタイマー・集中モード・カレンダー のスイッチ(はじめての設定と、設定の画面の両方で使う)
struct FeatureToggles: View {
    var isGuest = false
    @AppStorage(AppSettings.remindBeforeKey) private var before = false
    @AppStorage(AppSettings.remindLateKey) private var late = false
    @AppStorage(AppSettings.liveActivityKey) private var liveActivity = true
    @AppStorage(AppSettings.focusAutoBlocksKey) private var focus = true
    @AppStorage(AppSettings.calendarSyncKey) private var calendar = false
    @State private var screenTime = ScreenTimeController()
    @State private var message: String?

    var body: some View {
        VStack(spacing: 10) {
            row("通知", "予定が始まる5分前と、10分ずれたときに知らせます。", isOn: Binding(
                get: { before || late },
                set: { on in
                    before = on
                    late = on
                    guard on else { return }
                    Task {
                        if !(await NotificationScheduler.requestPermission()) {
                            before = false
                            late = false
                            message = "通知が許可されていません。iPhone の 設定 → 通知 → MyStudy で許可してください。"
                        }
                    }
                }))
            row("ロック画面のタイマー", "ロック画面とダイナミックアイランドに、残り時間を出します。", isOn: Binding(
                get: { liveActivity },
                set: { on in
                    liveActivity = on
                    if !on { LiveActivityController.endAll() }
                }))
            row("集中モード", "予定の時間だけ、ほかのアプリを止めます。", isOn: Binding(
                // 許可と「使ってよいアプリ」の両方がそろっているときだけ、オンに見せる
                get: { focus && screenTime.isAuthorized },
                set: { on in
                    focus = on
                    guard on, !screenTime.isAuthorized else { return }
                    Task {
                        await screenTime.requestAuthorization()
                        if !screenTime.isAuthorized { message = screenTime.errorMessage ?? "スクリーンタイムが許可されませんでした。" }
                    }
                }))
            if focus, screenTime.isAuthorized, !screenTime.isReady {
                Text("「今日」の … メニュー →「集中モード」で、使ってよいアプリ(MyStudy をふくむ)を選ぶと動き始めます。").note()
            }
            // 許可の確認と書き出しは、「今日」の画面がする
            row("カレンダー", "予定をiPhoneのカレンダーにも入れます。", isOn: $calendar)
            if let message { Text(message).font(.system(size: 12)).foregroundStyle(Color.appNow) }
        }
        .disabled(isGuest)
    }

    private func row(_ title: String, _ note: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.text)
                Text(note).note()
            }
        }
        .tint(.appBlue)
        .card()
    }
}

/// 終わる時刻・起きる時刻・1日に使いたい時間(はじめての設定と、設定の画面の両方で使う)
struct GoalTimeRows: View {
    private var goals: DayGoalStore { .shared }

    var body: some View {
        VStack(spacing: 16) {
            TimeStepper(minutes: goals.prefs.dayEnd ?? 22 * 60) { value in goals.update { $0.dayEnd = value } }
                .padding(.vertical, 6)
            VStack(spacing: 6) {
                stepper("起きる時刻", ClockText.text(goals.prefs.wake ?? 7 * 60)) { step in
                    goals.update { $0.wake = min(12 * 60, max(3 * 60, ($0.wake ?? 7 * 60) + step * 15)) }
                }
                Divider().overlay(Theme.line)
                stepper("1日に使いたい時間", NowNext.durationText(goals.prefs.dailyMinutes ?? 6 * 60)) { step in
                    goals.update { $0.dailyMinutes = min(16 * 60, max(30, ($0.dailyMinutes ?? 6 * 60) + step * 30)) }
                }
            }
            .card()
        }
    }

    private func stepper(_ title: String, _ value: String, _ change: @escaping (Int) -> Void) -> some View {
        Stepper {
            HStack {
                Text(title).font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.text)
                Spacer()
                Text(value).font(.system(size: 14).monospacedDigit()).foregroundStyle(Theme.secondary)
            }
        } onIncrement: { change(1) } onDecrement: { change(-1) }
    }
}

/// 設定(「今日」の … メニューから開く)
struct AppSettingsView: View {
    var isGuest = false
    @Environment(\.dismiss) private var dismiss
    private var goals: DayGoalStore { .shared }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("毎日、何時に\n1日を終えたいですか？").headline()
                    if goals.prefs.dayEnd == nil {
                        Text("いまは決めていないので、その日の予定の終わりを目標にしています。＋−を押すと決まります。").note()
                    }
                    GoalTimeRows()
                    if goals.prefs.dayEnd != nil {
                        Button("終わる時刻を決めない(予定の終わりを目標にする)") { goals.update { $0.dayEnd = nil } }
                            .font(.system(size: 13)).foregroundStyle(Theme.secondary)
                            .frame(maxWidth: .infinity, minHeight: 36)
                    }
                    Text("画面の明るさ").font(.system(size: 13)).foregroundStyle(Theme.secondary).padding(.top, 10)
                    AppearancePicker().pickerStyle(.segmented)
                    Text("使うもの").font(.system(size: 13)).foregroundStyle(Theme.secondary).padding(.top, 10)
                    FeatureToggles(isGuest: isGuest)
                    if !isGuest {
                        Text("AI").font(.system(size: 13)).foregroundStyle(Theme.secondary).padding(.top, 10)
                        NavigationLink {
                            ConnectorSettingsView()
                        } label: {
                            HStack {
                                ValueRow(title: "AIをつなぐ", value: ConnectorStore.shared.isConnected ? "つながっています" : "Claude・ChatGPT など")
                                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(Theme.dim)
                            }
                            .card()
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(20)
            }
            .background(Theme.bg)
            .navigationTitle("設定")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Theme.bg, for: .navigationBar)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("閉じる") { dismiss() } } }
        }
        .task { if !isGuest { await ConnectorStore.shared.refresh() } }
    }
}
