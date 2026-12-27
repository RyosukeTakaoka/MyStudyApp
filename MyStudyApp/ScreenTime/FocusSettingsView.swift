import FamilyControls
import SwiftUI

// 集中モード(スクリーンタイム)の設定画面。
struct FocusSettingsView: View {
    let screenTime: ScreenTimeController
    /// 今日の予定(いちばん上の帯に、止める時間を出す)
    var items: [PlanItem] = []
    @State private var showsPicker = false
    /// 使ってよいアプリの、選んでいる途中のもの(減らすときは、確かめてから反映する)
    @State private var pickedApps = FamilyActivitySelection()
    @State private var confirmsReduction = false
    /// 常時ブロックのアプリを選ぶ画面
    @State private var showsPermanentPicker = false
    @State private var permanentSelection = PermanentBlockStore.apps()
    @State private var showsNiconicoPicker = false
    @State private var niconicoSelection = PermanentBlockStore.niconicoApps()
    /// 1日の使用上限の決まりを足す・直す画面
    @State private var editingLimit: DailyLimitDraft?
    /// 自分で足すサイトの入力欄
    @State private var newDomain = ""
    @State private var domainMessage: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 16) {
                        Text("予定の時間だけ、\nほかのアプリを止めます").headline()
                        FocusStrip(items: screenTime.focusItems(items))
                        VStack(alignment: .leading, spacing: 12) {
                            VStack(alignment: .leading, spacing: 5) {
                                ValueRow(title: "予定ブロックの時間", value: "いつもオン", valueColor: .appDone)
                                Text("勉強の予定の終了時刻まで続きます。チェックを付けても、途中では終わりません。").note()
                            }
                            ValueRow(title: "使ってよいアプリ", value: "\(screenTime.allowedAppCount)個")
                            ValueRow(title: "いつでも止めるサイト", value: "\(screenTime.permanentDomains.count)件")
                        }
                        .card()
                    }
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 2, bottom: 4, trailing: 2))

                Section("1. スクリーンタイムの許可") {
                    if screenTime.isAuthorized {
                        Label("許可されています", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.appDone)
                    } else {
                        Button("スクリーンタイムの使用を許可する") {
                            Task { await screenTime.requestAuthorization() }
                        }
                    }
                }

                Section {
                    Button(screenTime.hasChosenApps ? "使ってよいアプリを減らす" : "使ってよいアプリを選ぶ") {
                        pickedApps = screenTime.selection
                        showsPicker = true
                    }
                    .disabled(!screenTime.isAuthorized)
                    LabeledContent("選んだアプリ", value: "\(screenTime.allowedAppCount) 個")
                } header: {
                    Text("2. 使ってよいアプリ")
                } footer: {
                    Text("必ず「Anki」と、この「MyStudy」アプリを選んでください。MyStudy を選ばないと、集中モード中にこのアプリも開けなくなります。「教育」などのカテゴリごとの選択は反映されないので、アプリを1つずつ選んでください。一度選んだあとは、減らすことしかできません。あとから増やすことも、全部外すこともできません(集中モード中でないときも同じです)。")
                }

                Section {
                    lockedRow("タイマー中")
                    lockedRow("予定ブロックの時間(自動)")
                } header: {
                    Text("3. いつ集中モードにするか")
                } footer: {
                    Text("どちらもいつもオンで、オフにはできません。予定ブロックの時間は、アプリを閉じていても勉強の予定の開始時刻に始まり、終了時刻に外れます。チェックを付けても、一時停止しても、予定を消しても、途中では外れません。生活・食事・睡眠の予定と、学校の授業の時間にはかかりません(勉強の予定やタイマーと重なっていても、授業の時間は外れます)。外れるのは Claude が入れた予定だけで、自分で足した授業や生活の予定では外れません。Claude が入れた予定をアプリで直しても、制限は元の時刻のままです。15分未満の勉強の予定は、すぐ前も勉強の予定のときだけかかります。")
                }

                // 登録してある自動の時間帯(予定の時間になると、自動で集中モードになる)
                Section {
                    if screenTime.registeredBlocks.isEmpty {
                        Text("登録してある時間帯はありません(今日・明日の勉強の予定が無いか、まだ同期していません)")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(screenTime.registeredBlocks, id: \.name) { window in
                            Text("\(window.start.formatted(.dateTime.month().day().hour().minute()))〜\(window.end.formatted(date: .omitted, time: .shortened))")
                                .font(.subheadline.monospacedDigit())
                        }
                    }
                    if let problem = screenTime.registrationProblem {
                        Text(problem)
                            .font(.footnote)
                            .foregroundStyle(.appRed)
                    }
                } header: {
                    Text("自動で集中モードになる時間帯")
                } footer: {
                    Text("時間になると、アプリを閉じていても集中モードになります。もしならなかったとき・終了時刻を過ぎても外れないときは、このアプリを開くと、すぐに合わせ直します。")
                }

                Section("今すぐ集中モード") {
                    if let until = screenTime.activeUntil {
                        Label("集中モード中(\(until.formatted(date: .omitted, time: .shortened)) まで)", systemImage: "lock.fill")
                        // 予定の時間・タイマー中の集中モードは、ここでは終えられない
                        if screenTime.isManualActive {
                            Button("今すぐ終える", role: .destructive) { screenTime.endManual() }
                        }
                    } else {
                        ForEach([25, 50, 90], id: \.self) { minutes in
                            Button("\(minutes)分 集中する") { screenTime.startManual(minutes: minutes) }
                                .disabled(!screenTime.isReady)
                        }
                    }
                }

                dailyLimitSection

                permanentSection

                if let message = screenTime.errorMessage {
                    Section {
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(.appRed)
                    }
                }
            }
            .themedList()
            // Apple が用意しているアプリ選択画面(このアプリには、選んだアプリの名前は見えない仕組み)
            .familyActivityPicker(isPresented: $showsPicker, selection: $pickedApps)
            // 画面が閉じるのと、選んだものが届くのは、どちらが先になるか決まっていないので、両方で見る
            .onChange(of: showsPicker) { _, isShown in if !isShown { reviewPickedApps() } }
            .onChange(of: pickedApps) { _, _ in if !showsPicker { reviewPickedApps() } }
            .alert("使ってよいアプリを減らしますか?", isPresented: $confirmsReduction) {
                Button("減らす", role: .destructive) { screenTime.changeSelection(pickedApps) }
                Button("やめる", role: .cancel) {}
            } message: {
                Text("使ってよいアプリは \(reducedSelection.applicationTokens.count)個になります。減らしたものは、あとから戻せません。MyStudy・Anki・電話などの必要なアプリを外していないか、確かめてください。")
            }
            // ニコニコ動画のアプリ・サイトを選ぶ画面(1日の使用上限と常時ブロックの、両方のボタンから開く)
            .familyActivityPicker(isPresented: $showsNiconicoPicker, selection: $niconicoSelection)
            .onChange(of: niconicoSelection) { _, selection in
                screenTime.addNiconicoApps(selection)
                niconicoSelection = PermanentBlockStore.niconicoApps()
            }
            .sheet(item: $editingLimit) { draft in
                DailyLimitEditorView(draft: draft,
                                     niconicoSelection: screenTime.dailyLimitSelection(draft.rule),
                                     onSave: { screenTime.saveDailyLimit($0) },
                                     onRemove: { screenTime.removeDailyLimitTomorrow(id: draft.rule.id) })
            }
            .navigationTitle("集中モード")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("閉じる") { dismiss() }
                }
            }
            .onAppear { screenTime.refresh() }
        }
    }

    /// 選び直したものを反映したときの、使ってよいアプリ(増やした分は入らない)
    private var reducedSelection: FamilyActivitySelection { screenTime.allowedSelection(from: pickedApps) }

    /// アプリを選ぶ画面を閉じたとき。最初の1回はそのまま決まり、そのあとは減らすときだけ確かめる(増やした分は入らない)
    private func reviewPickedApps() {
        if !screenTime.hasChosenApps {
            screenTime.changeSelection(pickedApps)
        } else if !reducedSelection.applicationTokens.isEmpty, reducedSelection != screenTime.selection {
            confirmsReduction = true
        }
    }

    /// いつもオンで、変えられない設定の1行
    private func lockedRow(_ title: String) -> some View {
        LabeledContent(title) {
            Label("いつもオン", systemImage: "lock.fill").foregroundStyle(.appDone)
        }
    }

    // MARK: - 1日の使用上限

    private var dailyLimitSection: some View {
        Section {
            Text("選んだアプリやサイトを、1日に決めた時間だけ使えるようにします。超えるとその日の終わりまで開けなくなります。0時に戻ります。")
                .font(.subheadline)
            ForEach(screenTime.dailyLimitRules) { rule in
                if rule.isNiconico {
                    // ニコニコ動画は、常時ブロックと同じように変えられない(押しても直す画面は開かない)
                    dailyLimitRow(rule)
                    niconicoButton
                } else {
                    Button {
                        editingLimit = DailyLimitDraft(rule: editDraft(rule), isNew: false)
                    } label: {
                        dailyLimitRow(rule)
                    }
                    .tint(Color.primary)
                    .disabled(!screenTime.isAuthorized)
                }
            }
            Button("決まりを足す", systemImage: "plus") {
                editingLimit = DailyLimitDraft(
                    rule: DailyLimitRule(id: DailyLimitRule.newId(), title: "", minutes: 30, selection: FamilyActivitySelection()),
                    isNew: true)
            }
            .disabled(!screenTime.isAuthorized)
            if let problem = screenTime.dailyLimitProblem {
                Text(problem)
                    .font(.footnote)
                    .foregroundStyle(.appRed)
            }
        } header: {
            Text("1日の使用上限")
        } footer: {
            Text("アプリは Apple の画面で1つずつ選んでください。サイトも数えるときは『Webサイト』から選んでください。勉強の予定の時間は、集中モードでもともと止まります。")
        }
    }

    /// 決まりの1行: 名前・1日 ○分・数えるもの・今日はもう使えません・明日から ○分
    private func dailyLimitRow(_ rule: DailyLimitRule) -> some View {
        let selection = screenTime.dailyLimitSelection(rule)
        return VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(Self.ruleTitle(rule))
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Image(systemName: rule.isNiconico ? "lock.fill" : "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            if rule.isNiconico {
                Text("この決まりは変えられません(時間を増やす・消すことはできません)。1/5 からは常時ブロックで完全に止まります")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text(DailyLimitEditorView.countText(selection))
                .font(.caption)
                .foregroundStyle(.secondary)
            if screenTime.dailyLimitReached.contains(rule.id) {
                Text("今日はもう使えません")
                    .font(.caption.bold())
                    .foregroundStyle(.appRed)
            }
            if let pending = screenTime.pendingDailyLimit(id: rule.id) {
                Text(Self.pendingText(pending, current: rule))
                    .font(.caption)
                    .foregroundStyle(.appNow)
            }
            if DailyLimitStore.isEmptySelection(selection) {
                Text("アプリやサイトがまだ選ばれていないので、数えていません")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else if rule.isNiconico && selection.webDomainTokens.isEmpty {
                Text("サイトの時間はまだ数えていません（30分に達すればサイトも止まります）")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// 「ニコニコ動画・1日30分・1/4まで」
    private static func ruleTitle(_ rule: DailyLimitRule) -> String {
        var text = "\(rule.title)・1日\(rule.minutes)分"
        if let last = rule.lastDay {
            let parts = last.split(separator: "-").compactMap { Int($0) }
            if parts.count == 3 { text += "・\(parts[1])/\(parts[2])まで" }
        }
        return text
    }

    /// 「明日から 45分」「明日から消えます」など
    private static func pendingText(_ pending: DailyLimitPending, current: DailyLimitRule) -> String {
        if pending.remove { return "明日から消えます" }
        var parts: [String] = []
        if pending.rule.minutes != current.minutes { parts.append("\(pending.rule.minutes)分") }
        if pending.rule.selection != current.selection { parts.append(DailyLimitEditorView.countText(pending.rule.selection)) }
        if pending.rule.title != current.title && parts.isEmpty { parts.append("「\(pending.rule.title)」") }
        return "明日から " + parts.joined(separator: "・")
    }

    /// 直す画面の最初の中身(明日からの変更を待っていれば、そちらを見せる)
    private func editDraft(_ rule: DailyLimitRule) -> DailyLimitRule {
        if let pending = screenTime.pendingDailyLimit(id: rule.id), !pending.remove {
            return pending.rule
        }
        return rule
    }

    /// ニコニコ動画のアプリ・サイトを足すボタン(1日の使用上限と常時ブロックの両方に置く。選ぶ画面は Form に1つ)
    private var niconicoButton: some View {
        Button("1月5日から止めるアプリ・サイトを足す(ニコニコ動画)") { showsNiconicoPicker = true }
            .disabled(!screenTime.isAuthorized)
    }

    // MARK: - 常時ブロック(365日24時間)

    private var permanentSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Label("いつでも止めているもの", systemImage: "nosign")
                    .font(.subheadline.bold())
                Text("サイト: YouTube(www・m・youtu.be もふくむ)・X(twitter.com もふくむ)・Instagram・TikTok・Invidious(公開ホストの一覧を自動で更新)")
                    .font(.caption)
                Text("2027年1月5日から: ニコニコ動画(nicovideo.jp・nico.ms とアプリ)も止める(1月4日までは、上の「1日の使用上限」で1日30分)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let updated = PermanentBlockStore.invidiousUpdatedAt {
                    Text("Invidious の一覧: \(PermanentBlockStore.invidiousHosts.count) 件(\(updated.formatted(date: .abbreviated, time: .omitted)) に更新)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            // まだ見られるサイトを見つけたら、ここで足す(足すだけで、外せない)
            HStack {
                TextField("止めるサイトを足す(例: yewtu.be)", text: $newDomain)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                Button("足す") {
                    if screenTime.addPermanentDomain(newDomain) {
                        domainMessage = "「\(PermanentBlockList.normalize(newDomain))」を止めました。"
                        newDomain = ""
                    } else {
                        domainMessage = "サイトの名前(例: yewtu.be)を入れてください。"
                    }
                }
                .disabled(newDomain.trimmingCharacters(in: .whitespaces).isEmpty || !screenTime.isAuthorized)
            }
            if let domainMessage {
                Text(domainMessage).font(.caption).foregroundStyle(.secondary)
            }
            DisclosureGroup("止めているサイト(\(screenTime.permanentDomains.count) 件)") {
                Text(screenTime.permanentDomains.joined(separator: "\n"))
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
            }
            Button("止めるアプリを足す(YouTube・X・Instagram・TikTok)") { showsPermanentPicker = true }
                .disabled(!screenTime.isAuthorized)
                .familyActivityPicker(isPresented: $showsPermanentPicker, selection: $permanentSelection)
            LabeledContent("止めているアプリ", value: "\(screenTime.permanentAppCount) 個")
            niconicoButton
            LabeledContent("1月5日から止めるもの",
                           value: "アプリ \(screenTime.niconicoAppCount) 個・サイト \(screenTime.niconicoSiteCount) 個")
        } header: {
            Text("常時ブロック(365日24時間)")
        } footer: {
            Text("集中モードとは別に、いつでも止めます。このアプリの中には外すボタンがありません(アプリは足すことだけできます。選ぶ画面で外しても、外れません)。サイトは Safari などのブラウザで開けなくなります。アプリは Apple の画面で1つずつ選んでください(このアプリには、アプリの名前は見えない仕組みです)。")
        }
        .onChange(of: permanentSelection) { _, selection in
            screenTime.addPermanentApps(selection)
            permanentSelection = PermanentBlockStore.apps()
        }
    }
}

/// 今日の、アプリを止める時間の帯(7時〜22時。予定がはみ出す日は広げる)
struct FocusStrip: View {
    let items: [PlanItem]

    var body: some View {
        let blocks = items.filter { StudyKind.usesFocus(subject: $0.subject, title: $0.title) && PaceMath.planned($0) >= 15 }.compactMap { item in
            item.startMinutes.map { (id: item.id, start: $0, end: $0 + PaceMath.planned(item), subject: item.displaySubject) }
        }
        let first = min(7 * 60, (blocks.map(\.start).min() ?? 7 * 60) / 60 * 60)
        let last = max(22 * 60, ((blocks.map(\.end).max() ?? 22 * 60) + 59) / 60 * 60)
        let length = Double(last - first)
        VStack(spacing: 6) {
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 8).fill(Theme.line)
                    ForEach(blocks, id: \.id) { block in
                        RoundedRectangle(cornerRadius: 5)
                            .fill(SubjectStyle.color(for: block.subject))
                            .frame(width: max(3, geometry.size.width * Double(block.end - block.start) / length))
                            .offset(x: geometry.size.width * Double(block.start - first) / length)
                    }
                    TimelineView(.everyMinute) { context in
                        let now = Double(DayKey.minutesOfDay(context.date) - first)
                        if now >= 0, now <= length {
                            Rectangle().fill(Color.appNow).frame(width: 2)
                                .offset(x: geometry.size.width * now / length)
                        }
                    }
                }
            }
            .frame(height: 34)
            HStack {
                ForEach(0..<6, id: \.self) { index in
                    Text("\((first + (last - first) * index / 5) / 60)")
                    if index < 5 { Spacer() }
                }
            }
            .font(.system(size: 11).monospacedDigit())
            .foregroundStyle(Theme.dim)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("今日、アプリを止める予定は\(blocks.count)つです")
    }
}

/// 「集中モード中」の画面(今日の画面の帯を押すと開く)
struct FocusNowView: View {
    let screenTime: ScreenTimeController
    /// いまの予定
    let item: PlanItem?
    @Environment(\.dismiss) private var dismiss
    @State private var confirms = false

    var body: some View {
        VStack(spacing: 18) {
            Spacer()
            Text("集中モード中").font(.system(size: 13, weight: .bold)).foregroundStyle(Color.appNow)
            Text(item.map { "いまは\($0.displaySubject)の時間です" } ?? "いまは集中する時間です")
                .font(.system(size: 26, weight: .bold)).multilineTextAlignment(.center).foregroundStyle(Theme.text)
            if let until = screenTime.activeUntil {
                Text("\(ClockText.text(DayKey.minutesOfDay(until))) まで")
                    .font(.system(size: 44, weight: .bold)).monospacedDigit().foregroundStyle(Theme.text)
            }
            Text("使ってよいアプリのほかは、終わりの時刻に自動で開けるようになります。")
                .font(.system(size: 13)).lineSpacing(5).multilineTextAlignment(.center).foregroundStyle(Theme.secondary)
            Spacer()
            Button("MyStudyに戻る") { dismiss() }.buttonStyle(PrimaryButtonStyle(height: 54))
            // 自分で終えられるのは「今すぐ集中モード」だけ
            if screenTime.isManualActive {
                Button("いまの集中モードを早く終える") { confirms = true }
                    .font(.system(size: 13)).foregroundStyle(Theme.secondary).frame(minHeight: 40)
            }
        }
        .padding(24)
        .frame(maxWidth: 480)
        .frame(maxWidth: .infinity)
        .presentationBackground(Theme.deepBG)
        .alert("集中モードを終えますか?", isPresented: $confirms) {
            Button("終える", role: .destructive) {
                screenTime.endManual()
                dismiss()
            }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text("止めているアプリが、すぐに開けるようになります。")
        }
    }
}
