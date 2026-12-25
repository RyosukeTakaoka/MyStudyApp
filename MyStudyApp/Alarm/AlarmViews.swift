import SwiftUI
import UIKit

// アラームの画面: ① 鳴っているときのパスワード画面 ② 設定の画面(右上の … メニューから開く)

// MARK: - パスワードの画面

/// アラームの画面に出す「今日」のこと
struct AlarmToday: Equatable {
    /// 今日の1件目("9:00 英語リーディング")
    var firstPlan: String?
    /// 今日が終わる時刻
    var end: String?

    @MainActor
    static func make(store: DayStore, now: Date = Date()) -> AlarmToday {
        let today = DayKey.today(now: now)
        let pace = DayPace.compute(items: store.savedItems(on: today), dayKey: today, now: now,
                                   target: DayGoalStore.shared.prefs.targetEnd(on: today))
        let first = pace.entries.first { $0.state == .waiting }
        return AlarmToday(firstPlan: first.map { "\(ClockText.text($0.plannedStart)) \($0.item.title)" },
                          end: pace.projectedEnd.map(ClockText.text))
    }
}

/// パスワードを入れないと閉じられない画面(アラームが鳴り始めてから出る)。
/// 設定の画面から「先に止める」ときは、やめるボタンも出す
struct AlarmLockView: View {
    let session: AlarmSession
    var today = AlarmToday()
    /// 右へスワイプすると出る仮眠の画面で使う(nil なら仮眠の画面は出さない)
    var nap: NapAlarm?
    var allowsCancel = false
    var onUnlocked: () -> Void

    /// 0 = 仮眠、1 = パスワード
    @State private var page = 1

    var body: some View {
        Group {
            // 仮眠は朝のアラームのときだけ。仮眠を始めても、アラームはパスワードを入れるまで2分ごとに鳴る
            if let nap, session.kind == .wake, !allowsCancel {
                TabView(selection: $page) {
                    NapPage(nap: nap, today: today, footer: "仮眠を始めても、アラームはパスワードを入れるまで止まりません。").tag(0)
                    password(showsNapHint: true).tag(1)
                }
                .tabViewStyle(.page(indexDisplayMode: .always))
            } else {
                password(showsNapHint: false)
            }
        }
        .background(Theme.deepBG.ignoresSafeArea())
        .preferredColorScheme(.dark)
    }

    private func password(showsNapHint: Bool) -> some View {
        AlarmPasswordPage(session: session, today: today, allowsCancel: allowsCancel, showsNapHint: showsNapHint, onUnlocked: onUnlocked)
    }
}

private struct AlarmPasswordPage: View {
    let session: AlarmSession
    let today: AlarmToday
    let allowsCancel: Bool
    let showsNapHint: Bool
    var onUnlocked: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var isWrong = false
    @State private var isChecking = false
    @State private var showsSkip = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 18) {
            Spacer(minLength: 0)
            Text(session.kind == .wake ? "起きる時間です" : "家を出る時間です")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(Color.appYellow)
            Text(ClockText.text(DayKey.minutesOfDay(session.start)))
                .font(.system(size: 92, weight: .heavy))
                .tracking(-3)
                .monospacedDigit()
                .foregroundStyle(Theme.text)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .accessibilityLabel("\(DayKey.shortText(session.day)) \(session.start.formatted(date: .omitted, time: .shortened))")
            Text(message)
                .font(.system(size: 14))
                .lineSpacing(5)
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)

            SecureField("パスワード", text: $password)
                .textContentType(.password)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($focused)
                .multilineTextAlignment(.center)
                .font(.system(size: 17, weight: .bold))
                .frame(height: 52)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 14))
                .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(isWrong ? Color.appRed : Theme.line) }
                .onSubmit(check)
            Text(isWrong ? "パスワードがちがいます" : note)
                .font(.system(size: 12))
                .multilineTextAlignment(.center)
                .foregroundStyle(isWrong ? Color.appRed : Theme.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(isChecking ? "確かめています…" : "止める", action: check)
                .buttonStyle(PrimaryButtonStyle(height: 54))
                .disabled(password.isEmpty || isChecking)

            if allowsCancel {
                Button("やめる") { dismiss() }.foregroundStyle(Theme.secondary)
            } else if session.kind == .leave {
                OutsideCheckButton()
                Button("今日は出かけない…", systemImage: "house") { showsSkip = true }
            }
            if showsNapHint {
                Text("右へスワイプで仮眠").font(.system(size: 12)).foregroundStyle(Theme.dim).padding(.bottom, 34)
            }
        }
        .sheet(isPresented: $showsSkip) {
            LeaveSkipView(sessionId: session.id, onSkipped: onUnlocked)
        }
        .padding(24)
        .frame(maxWidth: 480)
        .frame(maxWidth: .infinity)
        .onAppear { focused = !showsNapHint }
    }

    private var message: String {
        guard session.kind == .wake else {
            return allowsCancel
                ? "先に止めると、この出発のアラームは鳴らず、スマホの制限もかかりません。"
                : "パスワードを入れると10分止まります。10分たってもまだ家にいれば、また鳴ります。家の外に出ると止まります。"
        }
        var lines: [String] = []
        if let first = today.firstPlan { lines.append("今日の1件目は \(first)。") }
        if let end = today.end { lines.append("いま起きると、今日は\(end)に終わります。") }
        return lines.isEmpty ? DayKey.displayText(session.day) : lines.joined(separator: "\n")
    }

    private var note: String {
        session.kind == .wake ? "パスワードを入れるまで、2分ごとに鳴ります。" : ""
    }

    private func check() {
        guard !password.isEmpty, !isChecking else { return }
        isChecking = true
        Task {
            let ok = await AlarmCoordinator.shared.dismiss(session: session, password: password)
            isChecking = false
            if ok {
                onUnlocked()
            } else {
                isWrong = true
                password = ""
            }
        }
    }
}

// MARK: - 設定の画面

struct AlarmSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    @AppStorage(AlarmPrefs.wakeEnabledKey) private var wakeEnabled = false
    @AppStorage(AlarmPrefs.leaveEnabledKey) private var leaveEnabled = false
    @AppStorage(AlarmPrefs.fallbackOnKey) private var fallbackOn = false
    @AppStorage(AlarmPrefs.fallbackMinutesKey) private var fallbackMinutes = 6 * 60 + 30

    @State private var passwordMode: PasswordEditor.Mode?
    /// オフにする前に、パスワードを聞いている種類
    @State private var turningOff: AlarmKind?
    /// 「先に止める」回
    @State private var stopping: AlarmSession?
    @State private var message: String?

    private var coordinator: AlarmCoordinator { .shared }
    private var home: HomeMonitor { .shared }

    var body: some View {
        NavigationStack {
            Form {
                if !AlarmCoordinator.isSupported {
                    Section {
                        Label("アラームは iOS 26 以上で使えます。iPhone をアップデートしてください。", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.appYellow)
                    }
                }
                if let message {
                    Section {
                        Text(message).font(.footnote).foregroundStyle(.appRed)
                    }
                }
                if let problem = coordinator.problem {
                    Section {
                        Text(problem).font(.footnote).foregroundStyle(.appRed)
                    }
                }
                passwordSection
                wakeSection
                leaveSection
                if leaveEnabled && !DeviceKind.isMac { LeaveLockSettingsSection() }
                upcomingSection
                logSection
            }
            .themedList()
            .navigationTitle("アラーム")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("閉じる") { dismiss() }
                }
            }
            .sheet(item: $passwordMode) { mode in
                PasswordEditor(mode: mode)
            }
            .sheet(item: $turningOff) { kind in
                PasswordCheck(title: kind == .wake ? "朝のアラームをオフにする" : "TAC のアラームをオフにする") {
                    Task { await turnOff(kind) }
                }
            }
            .sheet(item: $stopping) { session in
                AlarmLockView(session: session, allowsCancel: true) { stopping = nil }
            }
            // 位置情報の許可を調べる(裏で待つので、画面はすぐ出る)
            .task { await home.prepare() }
            .task {
                await coordinator.reschedule()
                logEntries = AlarmLog.entries()
            }
        }
    }

    // MARK: 記録

    /// アラームの記録(新しい順)。開いたとき・予約し直したあとに読み直す
    @State private var logEntries: [String] = []

    private var logSection: some View {
        Section {
            DisclosureGroup("記録を見る(\(logEntries.count)件)") {
                if logEntries.isEmpty {
                    Text("まだ記録はありません")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                ForEach(Array(logEntries.prefix(60).enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(.caption.monospacedDigit())
                        .textSelection(.enabled)
                }
            }
        } header: {
            Text("アラームの記録")
        } footer: {
            Text("何時に予約したか・スヌーズを押したか・パスワードで止めたかを、この端末の中にだけ残します。うまく鳴らなかったときは、ここをスクリーンショットして Claude に見せてください。")
        }
    }

    // MARK: パスワード

    private var passwordSection: some View {
        Section {
            if AlarmPassword.isSet {
                Label("パスワードは決めてあります", systemImage: "checkmark.seal.fill")
                    .foregroundStyle(.appGreen)
                Button("パスワードを変える") { passwordMode = .change }
            } else {
                Button("パスワードを決める") { passwordMode = .create }
            }
        } header: {
            Text("パスワード")
        } footer: {
            Text("鳴っているアラームを止める・アラームをオフにするときに入れます。この端末の中にだけ保存します(サーバーには送りません)。")
        }
    }

    // MARK: ① 朝起きる

    private var wakeSection: some View {
        Section {
            Toggle("この端末で、起きるアラームを鳴らす", isOn: toggleBinding(.wake))
            Toggle("「起きる」の予定が無い日も鳴らす", isOn: $fallbackOn)
                .disabled(!wakeEnabled)
                .onChange(of: fallbackOn) { _, _ in Task { await coordinator.reschedule() } }
            if fallbackOn {
                DatePicker("「起きる」が無い日の時刻", selection: fallbackDate, displayedComponents: .hourAndMinute)
                    .onChange(of: fallbackMinutes) { _, _ in Task { await coordinator.reschedule() } }
            }
        } header: {
            Text("① 朝起きる(リビングに置く端末)")
        } footer: {
            Text("「家→TAC」の予定がある日と学校の日に鳴ります(家にいる日は鳴りません。授業のあいだは鳴りません)。時刻は、予定の「起きる」に合わせます(無ければ睡眠の予定の起きる時刻)。マナーモードでも鳴ります。鳴ったときの「スヌーズ」を押すと2分後にまた鳴り、「パスワードで止める」でパスワードを入れると止まります(スヌーズは最初に鳴ってから30分まで)。リビングに置く端末でだけオンにしてください。")
        }
    }

    // MARK: ② TAC

    private var leaveSection: some View {
        Section {
            Toggle("家を出る時刻を過ぎても家にいたら鳴らす", isOn: toggleBinding(.leave))
            if leaveEnabled {
                if let place = home.home {
                    LabeledContent("自宅", value: "登録ずみ(\(place.registeredAt.formatted(date: .numeric, time: .omitted)))")
                    LabeledContent("今", value: presenceText)
                }
                Button(home.home == nil ? "今いる場所を自宅にする" : "今いる場所で自宅を登録し直す") {
                    Task { await home.registerHere() }
                }
                .disabled(home.isLocating)
                if home.isLocating {
                    ProgressView("場所を調べています…")
                }
                if let problem = home.problem {
                    Text(problem).font(.footnote).foregroundStyle(.appRed)
                }
                permissionRows
            }
        } header: {
            Text("② 遅れても TAC に行く")
        } footer: {
            Text("「家→TAC」の予定がある日と学校の日に使います(学校の日は「家→学校」の予定の時刻。無ければ「家を出る」「家を出る用意」)。自宅のまわり(半径 100m)を iPhone が見張ります。予定の時刻を過ぎても円の中にいたら鳴らし、「スヌーズ」を押すと5分後、パスワードを入れると10分後に、まだ家にいればまた鳴ります。鳴り始めは、いつも予定の時刻ちょうどです(シャワーなどが終わっていなくても鳴ります)。円の外では鳴らしません。自宅の場所は、この端末の中にだけ保存します。")
        }
    }

    @ViewBuilder
    private var permissionRows: some View {
        if home.isReady && !home.hasAlways {
            VStack(alignment: .leading, spacing: 6) {
                Label("位置情報を「常に」許可してください(アプリを閉じていても見張るため)", systemImage: "location.slash")
                    .font(.footnote)
                    .foregroundStyle(.appYellow)
                HStack {
                    if home.authorization == .notDetermined || home.authorization == .authorizedWhenInUse {
                        Button("許可する") { Task { await home.requestPermission() } }
                            .buttonStyle(.bordered)
                    }
                    Button("設定アプリを開く") { openSettings() }
                        .buttonStyle(.bordered)
                }
            }
        }
        if !home.isPrecise {
            VStack(alignment: .leading, spacing: 6) {
                Label("「正確な位置情報」をオンにしてください(オフだと見張れません)", systemImage: "scope")
                    .font(.footnote)
                    .foregroundStyle(.appYellow)
                Button("設定アプリを開く") { openSettings() }
                    .buttonStyle(.bordered)
            }
        }
    }

    private var presenceText: String {
        switch home.presence {
        case .inside: "家にいる"
        case .outside: "家にいない"
        case .unknown: "わからない(鳴らしません)"
        }
    }

    // MARK: これから鳴るアラーム

    private var upcomingSection: some View {
        Section {
            if coordinator.sessions.isEmpty {
                Text("今日・明日に鳴るアラームはありません")
                    .foregroundStyle(.secondary)
            }
            ForEach(coordinator.sessions) { session in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(session.kind == .wake ? "起きる" : "家を出る(TAC)")
                        Text("\(DayKey.shortText(session.day)) \(session.start.formatted(date: .omitted, time: .shortened))〜(スヌーズは \(session.end.formatted(date: .omitted, time: .shortened)) まで)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("先に止める") { stopping = session }
                        .buttonStyle(.borderless)
                        .font(.subheadline)
                }
            }
        } header: {
            Text("これから鳴るアラーム")
        } footer: {
            Text("時刻は、アプリを開いたとき・予定を読みこんだときに合わせ直します。Claude が予定を変えたら、寝る前に一度アプリを開いてください。")
        }
    }

    // MARK: 動き

    /// オンにするときは、パスワード・許可を確かめる。オフにするときは、パスワードを聞く
    private func toggleBinding(_ kind: AlarmKind) -> Binding<Bool> {
        Binding(
            get: { kind == .wake ? wakeEnabled : leaveEnabled },
            set: { on in
                if on {
                    Task { await turnOn(kind) }
                } else {
                    turningOff = kind
                }
            }
        )
    }

    private func turnOn(_ kind: AlarmKind) async {
        message = nil
        guard AlarmCoordinator.isSupported else { return }
        guard AlarmPassword.isSet else {
            message = "先にパスワードを決めてください。"
            passwordMode = .create
            return
        }
        guard await coordinator.requestAuthorization() else {
            message = "アラームが許可されていません。設定アプリ → MyStudyApp →「アラーム」をオンにしてください。"
            return
        }
        AlarmPrefs.setSince(kind)
        if kind == .wake {
            wakeEnabled = true
        } else {
            leaveEnabled = true
            await home.requestPermission()
            await home.startIfNeeded()
        }
        await coordinator.reschedule()
    }

    private func turnOff(_ kind: AlarmKind) async {
        if kind == .wake {
            wakeEnabled = false
        } else {
            leaveEnabled = false
            await home.stop()
        }
        await coordinator.reschedule()
    }

    private var fallbackDate: Binding<Date> {
        Binding(
            get: { DayKey.date(dayKey: DayKey.today(), minutes: fallbackMinutes) ?? Date() },
            set: { fallbackMinutes = DayKey.minutesOfDay($0) }
        )
    }

    private func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            openURL(url)
        }
    }
}

extension AlarmKind: Identifiable {
    var id: String { rawValue }
}

// MARK: - パスワードを決める・変える

struct PasswordEditor: View {
    enum Mode: String, Identifiable {
        case create, change
        var id: String { rawValue }
    }

    let mode: Mode
    @Environment(\.dismiss) private var dismiss
    @State private var current = ""
    @State private var newPassword = ""
    @State private var confirm = ""
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Form {
                if mode == .change {
                    Section("今のパスワード") {
                        SecureField("今のパスワード", text: $current)
                    }
                }
                Section {
                    SecureField("新しいパスワード(\(AlarmPassword.minimumLength)文字以上)", text: $newPassword)
                    SecureField("もう一度", text: $confirm)
                } header: {
                    Text("新しいパスワード")
                } footer: {
                    Text("寝ぼけていると打ちにくい、少し長めのものがおすすめです。忘れたときは、アプリを消して入れ直すと消えます(予定はサーバーにあるので消えません)。")
                }
                if let problem {
                    Text(problem).foregroundStyle(.appRed).font(.footnote)
                }
            }
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .themedList()
            .navigationTitle(mode == .create ? "パスワードを決める" : "パスワードを変える")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("やめる") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存", action: save)
                }
            }
        }
    }

    private func save() {
        if mode == .change && !AlarmPassword.verify(current) {
            problem = "今のパスワードがちがいます"
            return
        }
        guard newPassword.count >= AlarmPassword.minimumLength else {
            problem = "\(AlarmPassword.minimumLength)文字以上にしてください"
            return
        }
        guard newPassword == confirm else {
            problem = "2回入れたパスワードがちがいます"
            return
        }
        AlarmPassword.set(newPassword)
        dismiss()
    }
}

/// パスワードを聞いて、合っていたら onSuccess を実行する
struct PasswordCheck: View {
    let title: String
    let onSuccess: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var isWrong = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("パスワード", text: $password)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onSubmit(check)
                    if isWrong {
                        Text("パスワードがちがいます").foregroundStyle(.appRed).font(.footnote)
                    }
                }
            }
            .themedList()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("やめる") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("オフにする", action: check)
                }
            }
        }
    }

    private func check() {
        if AlarmPassword.verify(password) {
            onSuccess()
            dismiss()
        } else {
            isWrong = true
            password = ""
        }
    }
}
