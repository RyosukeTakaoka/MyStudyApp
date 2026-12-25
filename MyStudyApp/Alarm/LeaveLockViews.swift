import FamilyControls
import SwiftUI

// 出発ロックの画面: ① かかっているときの案内(今日の画面のいちばん上のほう) ②「今日は出かけない」 ③ 設定

// MARK: - ① かかっているときの案内

/// 「家を出るまで、スマホを止めています」。外にいるのに外れないとき・出かけない日の逃げ道もここに置く
struct LeaveLockSection: View {
    /// 「今日は出かけない…」が押された(画面はリストの外から開く。中から開くと、1回目で閉じてしまうことがあるため)
    var onSkip: (LeaveLockWindow) -> Void
    private var lock: LeaveLockController { .shared }

    var body: some View {
        if let window = lock.activeWindow {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Label("家を出るまで、スマホを止めています", systemImage: "figure.walk.departure")
                        .font(.headline)
                    Text("家から離れると自動で外れます(数分かかることがあります)。遅くとも \(window.end.formatted(date: .omitted, time: .shortened)) には外れます。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                OutsideCheckButton()
                Button("今日は出かけない…", systemImage: "house") { onSkip(window) }
                    .buttonStyle(.borderless)
            }
        }
    }
}

/// 「もう外にいる」: 今の場所を1回だけ調べて、外なら外す
struct OutsideCheckButton: View {
    @State private var message: String?
    private var home: HomeMonitor { .shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button("もう外にいる(場所を確かめる)", systemImage: "location") { check() }
                .buttonStyle(.borderless)
                .disabled(home.isLocating)
            if home.isLocating {
                ProgressView("場所を調べています…").font(.footnote)
            } else if let message {
                Text(message).font(.footnote).foregroundStyle(.appYellow)
            }
        }
    }

    private func check() {
        message = nil
        Task {
            switch await home.checkIfOutside() {
            case .outside: message = nil
            case .inside: message = "まだ家の近くです。もう少し離れてから、もう一度押してください。"
            case .unknown: message = "場所がわかりませんでした。空が見える所で、もう一度押してください。"
            }
        }
    }
}

// MARK: - ②「今日は出かけない」

/// 体調が悪い日・予定がなくなった日の逃げ道。理由とパスワードを入れると、その出発のアラームとロックが終わる
struct LeaveSkipView: View {
    let sessionId: String
    var onSkipped: () -> Void = {}

    static let reasons = ["体調が悪い", "予定がなくなった", "家の用事・急用", "そのほか"]

    @Environment(\.dismiss) private var dismiss
    @State private var reason: String?
    @State private var password = ""
    @State private var isWrong = false

    var body: some View {
        NavigationStack {
            Form {
                Section("理由") {
                    ForEach(Self.reasons, id: \.self) { text in
                        Button {
                            reason = text
                        } label: {
                            HStack {
                                Text(text).foregroundStyle(Color.primary)
                                Spacer()
                                if reason == text { Image(systemName: "checkmark") }
                            }
                        }
                    }
                }
                Section {
                    SecureField("パスワード", text: $password)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if isWrong {
                        Text("パスワードがちがいます").foregroundStyle(.appRed).font(.footnote)
                    }
                    Button("今日は出かけないことにする", action: skip)
                        .disabled(reason == nil || password.isEmpty)
                } footer: {
                    Text("この出発のアラームは鳴らなくなり、スマホの制限も外れます。理由は、この端末の「アラームの記録」にだけ残ります。あとで出発の時刻を組み直したら、新しい時刻ではまた動きます。")
                }
            }
            .themedList()
            .navigationTitle("今日は出かけない")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("やめる") { dismiss() }
                }
            }
        }
    }

    private func skip() {
        guard let reason else { return }
        Task {
            if await AlarmCoordinator.shared.skipLeave(id: sessionId, reason: reason, password: password) {
                dismiss()
                onSkipped()
            } else {
                isWrong = true
                password = ""
            }
        }
    }
}

// MARK: - ③ 設定(アラームの設定画面の中)

struct LeaveLockSettingsSection: View {
    @AppStorage(AlarmPrefs.lockEnabledKey) private var lockEnabled = false
    @Bindable private var lock = LeaveLockController.shared
    @State private var showsPicker = false
    @State private var asksPassword = false
    @State private var message: String?

    var body: some View {
        Section {
            Toggle("家を出るまで、スマホを使えなくする", isOn: Binding(
                get: { lockEnabled },
                set: { on in
                    if on { Task { await turnOn() } } else { asksPassword = true }
                }
            ))
            .sheet(isPresented: $asksPassword) {
                PasswordCheck(title: "出発ロックをオフにする") {
                    lockEnabled = false
                    Task { await AlarmCoordinator.shared.reschedule() }
                }
            }
            // かかっているあいだに、使ってよいアプリを増やして抜け出せないようにする
            Button("使ってよいアプリを選ぶ(MyStudy)") { Task { await openPicker() } }
                .disabled(lock.activeWindow != nil)
                .familyActivityPicker(isPresented: $showsPicker, selection: $lock.selection)
                .onChange(of: showsPicker) { _, shown in
                    if !shown { Task { await AlarmCoordinator.shared.reschedule() } }
                }
            LabeledContent("選んだアプリ", value: "\(lock.selection.applicationTokens.count) 個")
            if lockEnabled && !lock.isReady {
                Label("まだ動きません。上のボタンで MyStudy を選んでください。", systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.appYellow)
            }
            if lockEnabled {
                ForEach(lock.windows, id: \.id) { window in
                    Text("\(window.start.formatted(.dateTime.month().day().hour().minute())) から(遅くとも \(window.end.formatted(date: .omitted, time: .shortened)) まで)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            if let text = message ?? lock.problem {
                Text(text).font(.footnote).foregroundStyle(.appRed)
            }
        } header: {
            Text("③ 家を出るまでスマホを止める")
        } footer: {
            Text("家を出る時刻を過ぎても家にいたら、選んだアプリ以外を開けなくします。家から離れると外れます(4時間たっても外れます)。必ず「MyStudy」を選んでください。電話など、iPhone の 設定 → スクリーンタイム →「常に許可」に入っているアプリは、そのまま使えます。出かけない日は、今日の画面の「今日は出かけない」で外せます。家にいるかわからないときは、かかりません。")
        }
    }

    private func turnOn() async {
        guard await authorize() else { return }
        AlarmPrefs.setLockSince()
        lockEnabled = true
        if lock.selection.applicationTokens.isEmpty { showsPicker = true }
        await AlarmCoordinator.shared.reschedule()
    }

    private func openPicker() async {
        guard await authorize() else { return }
        showsPicker = true
    }

    /// スクリーンタイムの許可を確かめる(まだなら聞く)
    private func authorize() async -> Bool {
        message = nil
        let center = AuthorizationCenter.shared
        if center.authorizationStatus != .approved {
            try? await center.requestAuthorization(for: .individual)
        }
        guard center.authorizationStatus == .approved else {
            message = "スクリーンタイムが許可されていません。右上の … →「集中モード」で許可してください。"
            return false
        }
        return true
    }
}
