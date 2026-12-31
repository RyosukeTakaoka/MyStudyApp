import SwiftUI
import UIKit
import UserNotifications

/// 「離れたら知らせる」通知の設定画面(メニュー →「離れたら知らせる…」)
/// - オン・オフと、何分で知らせるか(3 / 5 / 10分)を選ぶ
/// - 通知が許可されていないときは、許可の案内だけを出す
struct IdleNudgeSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    /// 0 = 知らせない。保存が無いときは 3分(初めからオン)
    @AppStorage(AppSettings.idleNudgeMinutesKey) private var minutes = IdleNudge.defaultMinutes
    @State private var status: UNAuthorizationStatus?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("知らせる", selection: $minutes) {
                        Text("知らせない").tag(0)
                        ForEach(IdleNudge.minuteChoices, id: \.self) { value in
                            Text("\(value)分 止まったら").tag(value)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } header: {
                    Text("何分で知らせるか")
                } footer: {
                    Text("勉強の予定の時間に、タイマーが止まったまま(または Anki を開いたまま別のアプリへ)○分たったら、通知で「戻りますか?」と聞きます。戻らなければ、\(IdleNudge.secondAfterMinutes)分後にもう1回だけ知らせます(合わせて2回まで)。ごはんや休憩のあいだに閉じていたときは、次の勉強の予定が始まってから数えます。")
                }

                if minutes > 0 {
                    permissionSection
                }

                Section {
                    Label("ごはん・休憩・生活の予定と、寝ている時間には知らせません", systemImage: "fork.knife")
                    Label("アプリに戻ったり、タイマーを再開したりすると、通知は取り消されます", systemImage: "arrow.uturn.backward")
                } header: {
                    Text("知らせないとき")
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
            .themedList()
            .navigationTitle("離れたら知らせる")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("閉じる") { dismiss() }
                }
            }
            .task { status = await IdleNudgeScheduler.authorizationStatus() }
            // 設定アプリから戻ってきたら、許可の状態を見直す
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    Task { status = await IdleNudgeScheduler.authorizationStatus() }
                }
            }
        }
    }

    /// 通知の許可の案内(許可が無いときだけ)
    @ViewBuilder
    private var permissionSection: some View {
        switch status {
        case .notDetermined:
            Section {
                Button("通知を許可する", systemImage: "bell.badge") {
                    Task {
                        _ = await NotificationScheduler.requestPermission()
                        status = await IdleNudgeScheduler.authorizationStatus()
                    }
                }
            } footer: {
                Text("知らせるには、通知の許可が必要です。")
            }
        case .denied:
            Section {
                Button("設定アプリを開く", systemImage: "gear") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        openURL(url)
                    }
                }
            } footer: {
                Text("通知がオフになっているので、いまは知らせられません。設定アプリの「通知」でオンにすると届くようになります。")
            }
        default:
            EmptyView()
        }
    }
}
