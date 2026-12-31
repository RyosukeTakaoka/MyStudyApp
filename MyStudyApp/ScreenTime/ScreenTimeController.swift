import DeviceActivity
import FamilyControls
import Foundation
import ManagedSettings
import Observation

// 集中モード(スクリーンタイム)をアプリから操作する係。
@MainActor
@Observable
final class ScreenTimeController {
    /// スクリーンタイムの使用が許可されているか
    private(set) var isAuthorized = false
    /// 使っていた端末で、許可が外れているか(iPhone の設定で OFF にされた など)。「今日」の画面に赤く出す
    private(set) var hasLostAuthorization = false
    /// 許可が外れているかを、少し待ってから確かめ直している最中か
    @ObservationIgnored private var isCheckingAuthorization = false
    /// 使ってよいアプリの選択(変えるのは changeSelection から)
    private(set) var selection = FocusSelectionStore.load() {
        didSet {
            FocusSelectionStore.save(selection)
            FocusShield.sync()   // かかっている最中なら、新しい選択ですぐかけ直す
        }
    }
    private(set) var flags = FocusFlagsStore.load(AppGroup.defaults)
    var errorMessage: String?
    /// 自動の時間帯の登録に失敗したときの理由(設定画面に出す。うまくいけば nil)
    private(set) var registrationProblem: String?
    /// 登録してある自動の時間帯(設定画面に出す)
    private(set) var registeredBlocks: [FocusPlan.Window] = []
    /// 1日の使用上限の決まり(今日使うもの。ニコニコ動画が先頭)
    private(set) var dailyLimitRules: [DailyLimitRule] = []
    /// 翌日から効く、ゆるめる変更の待ち
    private(set) var dailyLimitPending: [DailyLimitPending] = []
    /// 今日上限に達した決まりの id
    private(set) var dailyLimitReached: Set<String> = []
    /// 1日の使用上限の登録に失敗したときの理由(うまくいけば nil)
    private(set) var dailyLimitProblem: String?

    // DeviceActivityCenter への頼みごとは、全部 DeviceActivityQueue(裏の列)で行う(画面を固まらせないため)
    nonisolated private static let scheduledKey = "focus.scheduledBlocks"

    init() {
        isAuthorized = AuthorizationCenter.shared.authorizationStatus == .approved
    }

    var allowedAppCount: Int { selection.applicationTokens.count }
    /// 集中モードを使える状態か(許可済み・アプリを1つ以上選択済み)
    var isReady: Bool { isAuthorized && allowedAppCount > 0 }

    func isActive(now: Date = Date()) -> Bool { flags.shouldShield(now: now) }
    var activeUntil: Date? { isActive() ? flags.windowEnd : nil }
    /// 今かかっているのが「今すぐ集中モード」か(自分で途中で終えられるのは、これだけ)
    var isManualActive: Bool {
        isActive() && flags.windowName.flatMap(FocusPlan.kind(fromName:)) == "manual"
    }

    /// 使ってよいアプリを、もう選んであるか(選んだあとは、減らすことしかできない)
    var hasChosenApps: Bool { allowedAppCount > 0 }

    /// 選び直したとき、実際に使ってよいアプリになるもの。
    /// 最初の1回は自由に選べる。選んだあとは、集中モード中でなくても減らすことだけできる
    /// (12/27 本人の希望。増やせると、さぼれてしまうため)
    func allowedSelection(from new: FamilyActivitySelection) -> FamilyActivitySelection {
        guard hasChosenApps else { return new }
        var next = selection
        next.applicationTokens.formIntersection(new.applicationTokens)
        next.webDomainTokens.formIntersection(new.webDomainTokens)
        return next
    }

    /// 使ってよいアプリを選び直す(増やした分は入らない)。
    /// 全部外す(= 集中モードがかからなくなる)ことはできない
    func changeSelection(_ new: FamilyActivitySelection) {
        let next = allowedSelection(from: new)
        guard !next.applicationTokens.isEmpty, next != selection else { return }
        selection = next
    }

    /// 使ってよいアプリを選んで「決定」を押したときの答え(決める・確かめる・決められない)
    func checkSelection(_ new: FamilyActivitySelection) -> AppPickerSheet.Check {
        let count = new.applicationTokens.count
        guard hasChosenApps else {
            guard count > 0 else {
                return .reject("アプリがまだ選ばれていません。「教育」などのカテゴリの印だけでは反映されないので、カテゴリを開いて、アプリを1つずつ選んでください。")
            }
            return .confirm(title: "この\(count)個で決めますか?",
                            message: "あとから増やすことはできません。MyStudy・Anki・電話などの必要なアプリを選んだか、確かめてください。",
                            button: "決める")
        }
        let next = allowedSelection(from: new)
        if next.applicationTokens.isEmpty {
            return .reject("使ってよいアプリを、全部外すことはできません。")
        }
        if next == selection {
            let adds = !new.applicationTokens.isSubset(of: selection.applicationTokens)
                || !new.webDomainTokens.isSubset(of: selection.webDomainTokens)
            return adds ? .reject("使ってよいアプリは、あとから増やせません。減らすことだけできます。") : .accept
        }
        return .confirm(title: "使ってよいアプリを減らしますか?",
                        message: "使ってよいアプリは \(next.applicationTokens.count)個になります。減らしたものは、あとから戻せません。MyStudy・Anki・電話などの必要なアプリを外していないか、確かめてください。",
                        button: "減らす")
    }

    // MARK: - 許可

    func requestAuthorization() async {
        do {
            try await AuthorizationCenter.shared.requestAuthorization(for: .individual)
            errorMessage = nil
        } catch {
            errorMessage = """
            スクリーンタイムの許可を得られませんでした。
            iPhone の 設定 → スクリーンタイム がオンになっているか確かめて、もう一度ためしてください。

            \(error.localizedDescription)
            """
        }
        isAuthorized = AuthorizationCenter.shared.authorizationStatus == .approved
        if isAuthorized, hasLostAuthorization {
            authorizationReturned()
        } else {
            refreshDailyLimits()
            applyPermanentBlock()
        }
    }

    /// 前は使えていたのに許可が外れていれば、記録する(「今日」の画面が赤く知らせる)。
    /// 起動してすぐは、許可してあっても「まだ」と返ることがあるので、少し待って、もう一度見てから決める
    private func checkLostAuthorization() {
        guard hasChosenApps, !isAuthorized else {
            if hasLostAuthorization { authorizationReturned() }   // iPhone の設定でオンに戻したとき
            return
        }
        guard !hasLostAuthorization, !isCheckingAuthorization else { return }
        isCheckingAuthorization = true
        Task {
            try? await Task.sleep(for: .seconds(3))
            isCheckingAuthorization = false
            isAuthorized = AuthorizationCenter.shared.authorizationStatus == .approved
            hasLostAuthorization = !isAuthorized
        }
    }

    /// 許可が戻ったとき: 制限をかけ直す。
    /// 許可が外れているあいだに iPhone から消えた監視は「登録ずみ」の記録からも外し、次の同期で登録しなおされるようにする
    private func authorizationReturned() {
        hasLostAuthorization = false
        DeviceActivityQueue.async { center in
            let alive = Set(center.activities.map(\.rawValue))
            let names = AppGroup.defaults.stringArray(forKey: Self.scheduledKey) ?? []
            AppGroup.defaults.set(names.filter { alive.contains($0) }, forKey: Self.scheduledKey)
        }
        refresh()
    }

    // MARK: - 状態の読み直し

    /// アプリを開いたときなどに呼ぶ(拡張機能が記録を書きかえているかもしれないため)
    func refresh() {
        isAuthorized = AuthorizationCenter.shared.authorizationStatus == .approved
        checkLostAuthorization()
        flags = FocusFlagsStore.load(AppGroup.defaults)
        // 終わりの時刻を過ぎていたら外す(拡張機能が動かなかったときの保険)。
        // まだ続いている自動の時間帯があれば、そちらに切りかえる
        let now = Date()
        let blocks = FocusBlockStore.load(AppGroup.defaults)
        // 前の版でかかった自動の集中モードは 23:59 まで続く形なので、予定の終了時刻で終える
        let end = blocks.first { $0.name == flags.windowName }?.plannedEnd ?? flags.windowEnd
        if let end, end <= now {
            flags.finish(name: flags.windowName, now: now, blocks: blocks)
            save()
        }
        // 予定の時間になっているのに、まだかかっていなければかける
        // (時間の始まりに拡張機能が呼ばれなかったときの保険)
        beginCoveringBlockIfNeeded()
        registeredBlocks = FocusBlockStore.load(AppGroup.defaults).filter { $0.end > Date() }
        FocusShield.sync()
        refreshDailyLimits()
        applyPermanentBlock()
        LeaveLockController.shared.refresh()   // 出発ロックも、時刻に合わせてかけ外しする(保険)
    }

    /// 今の時刻をふくむ自動の時間帯があり、まだかかっていなければかける
    private func beginCoveringBlockIfNeeded(now: Date = Date()) {
        guard isReady else { return }
        if flags.beginCoveringBlock(now: now, blocks: FocusBlockStore.load(AppGroup.defaults)) {
            save()
        }
    }

    // MARK: - 1日の使用上限

    /// 日付が変わっていたら待ちを入れかえ、ニコニコ動画の決まりを作り、登録しなおし、止め方をかけ直す
    func refreshDailyLimits(now: Date = Date()) {
        let today = DayKey.today(now: now)
        DailyLimitStore.ensureNiconicoRule(today: today)
        DailyLimitStore.applyPendingIfDue(today: today)
        registerDailyLimits(now: now)
        DailyLimitShield.apply(now: now)   // 日付が変わっていたら外す保険
        loadDailyLimits(today: today)
    }

    /// 監視 "limit.daily" を登録する(決まりが変わったときだけ登録しなおす)
    func registerDailyLimits(now: Date = Date()) {
        guard isAuthorized else { return }
        // 登録は裏の列で。失敗の理由だけ、あとで画面に出す
        DeviceActivityQueue.async { _ in
            let problem = DailyLimitMonitor.register(now: now)
            Task { @MainActor [weak self] in self?.dailyLimitProblem = problem }
        }
    }

    /// 決まりを足す・直す(きびしくする分はすぐ、ゆるめる分は翌日 0:00 から)
    func saveDailyLimit(_ rule: DailyLimitRule, now: Date = Date()) {
        let today = DayKey.today(now: now)
        DailyLimitStore.upsert(rule, today: today)
        afterDailyLimitChange(now: now)
    }

    /// 決まりを消す(翌日 0:00 から)
    func removeDailyLimitTomorrow(id: String, now: Date = Date()) {
        DailyLimitStore.removeTomorrow(id: id, today: DayKey.today(now: now))
        afterDailyLimitChange(now: now)
    }

    /// 待っている変更(なければ nil)
    func pendingDailyLimit(id: String) -> DailyLimitPending? {
        dailyLimitPending.first { $0.rule.id == id }
    }

    /// 数える対象(ニコニコ動画は常時ブロックの「1月5日から止めるアプリ・サイト」も合わせる)
    func dailyLimitSelection(_ rule: DailyLimitRule) -> FamilyActivitySelection {
        DailyLimitStore.selection(for: rule)
    }

    private func afterDailyLimitChange(now: Date) {
        registerDailyLimits(now: now)
        DailyLimitShield.apply(now: now)
        loadDailyLimits(today: DayKey.today(now: now))
        applyPermanentBlock(now: now)
    }

    private func loadDailyLimits(today: String) {
        dailyLimitRules = DailyLimitStore.activeRules(today: today)
        dailyLimitPending = DailyLimitStore.pending()
        dailyLimitReached = DailyLimitStore.reachedIds(today: today)
    }

    // MARK: - 常時ブロック(365日24時間。アプリの中に外すボタンは置かない)

    /// 常時ブロックをかけ直し、2027/1/5 にニコニコ動画を足す合図を登録する
    func applyPermanentBlock(now: Date = Date()) {
        guard isAuthorized else { return }
        PermanentBlock.apply(now: now)
        // 1月5日 0:00 に、アプリを閉じていても拡張機能がニコニコ動画を足せるように登録する
        let today = DayKey.today(now: now)
        guard today < PermanentBlockList.niconicoStartDay,
              let start = DayKey.date(dayKey: PermanentBlockList.niconicoStartDay, minutes: 0)
        else { return }
        let name = DeviceActivityName(PermanentBlockList.niconicoActivityName)
        let schedule = Self.schedule(start: start, end: start.addingTimeInterval(20 * 60))
        DeviceActivityQueue.async { center in
            if center.activities.contains(name) {
                // 前に 1/1 0:00 で登録してあれば、1/5 0:00 で登録しなおす(そのままだと 1/5 の合図が来ないため)。
                // 1/1 に古い合図が来ても、PermanentBlock.apply() は日付を見るので何も起きない
                if let registered = center.schedule(for: name), Self.sameStart(registered.intervalStart, schedule.intervalStart) {
                    return
                }
                center.stopMonitoring([name])
            }
            try? center.startMonitoring(name, during: schedule)
        }
    }

    /// 常時ブロックするアプリを足す(外すことはできない)
    func addPermanentApps(_ selection: FamilyActivitySelection) {
        PermanentBlockStore.addApps(selection)
        applyPermanentBlock()
    }

    /// 2027/1/5 から止めるアプリ・サイト(ニコニコ動画)を足す。1/4 までは1日の使用上限で数える対象にもなる
    func addNiconicoApps(_ selection: FamilyActivitySelection) {
        PermanentBlockStore.addNiconicoApps(selection)
        afterDailyLimitChange(now: Date())   // ニコニコ動画の決まりの数える対象が変わる
    }

    /// 止めるサイトを自分で足す(足すだけで、外せない)。足せたら true
    @discardableResult
    func addPermanentDomain(_ input: String) -> Bool {
        guard let host = PermanentBlockList.customHost(from: input) else { return false }
        PermanentBlockStore.addCustomDomain(host)
        applyPermanentBlock()
        return true
    }

    /// 今止めているサイトの一覧(50件まで)
    var permanentDomains: [String] {
        let today = DayKey.today(now: Date())
        return PermanentBlockList.domains(today: today, invidious: PermanentBlockStore.invidiousHosts,
                                          custom: PermanentBlockStore.customDomains,
                                          niconicoLimitReached: DailyLimitStore.niconicoLimitReached(today: today))
    }

    var permanentAppCount: Int { PermanentBlockStore.apps().applicationTokens.count }
    var niconicoAppCount: Int { PermanentBlockStore.niconicoApps().applicationTokens.count }
    var niconicoSiteCount: Int { PermanentBlockStore.niconicoApps().webDomainTokens.count }

    /// Invidious の公開ホストの一覧を読み直す(1週間に1回まで)。読めなければ前の一覧のまま
    func updateInvidiousList(now: Date = Date()) async {
        if let last = PermanentBlockStore.invidiousUpdatedAt, now.timeIntervalSince(last) < 7 * 24 * 3600 { return }
        guard let url = URL(string: "https://api.invidious.io/instances.json?sort_by=type,users"),
              let (data, response) = try? await URLSession.shared.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200
        else { return }
        let hosts = PermanentBlockList.parseInvidiousInstances(data)
        guard !hosts.isEmpty else { return }
        PermanentBlockStore.saveInvidious(hosts, at: now)
        applyPermanentBlock(now: now)
    }

    // MARK: - 手動・タイマー

    /// 今すぐ集中モード(minutes 分)
    func startManual(minutes: Int) {
        let now = Date()
        startWindow(kind: "manual", end: now.addingTimeInterval(TimeInterval(minutes * 60)), now: now)
    }

    /// タイマーを始めたとき
    func startForTimer(plannedEnd: Date?) {
        let now = Date()
        // 予定の時間の集中モードが、この予定の終わりまで続いているなら足さない
        // (終わりまで15分を切ってから始めると1時間になり、次の生活の予定に食いこむため)
        if isActive(now: now), let name = flags.windowName, FocusPlan.kind(fromName: name) == "block",
           let plannedEnd, plannedEnd > now, let end = flags.windowEnd, end >= plannedEnd { return }
        // 学校の授業中はかけない。授業の前に始めたときは、授業の始まりで終える
        guard let end = FocusPlan.timerWindowEnd(plannedEnd: plannedEnd, now: now,
                                                 classes: FocusClassStore.load(AppGroup.defaults)) else {
            endForTimer()
            return
        }
        startWindow(kind: "timer", end: end, now: now)
    }

    /// タイマーを止めたとき(タイマーでかけた集中モードだけを終える)
    /// 予定の時間の集中モード(自動)がまだ続いていれば、そちらに切りかえる
    func endForTimer() {
        guard let name = flags.windowName, FocusPlan.kind(fromName: name) == "timer" else { return }
        DeviceActivityQueue.async { $0.stopMonitoring([DeviceActivityName(name)]) }
        flags.finish(name: name, now: Date(), blocks: FocusBlockStore.load(AppGroup.defaults))
        save()
        FocusShield.sync()
    }

    /// 「今すぐ集中モード」を途中で終える。予定の時間・タイマー中の集中モードは、自分では終えられない。
    /// 予定の時間の集中モード(自動)がまだ続いていれば、そちらに切りかえる
    func endManual() {
        guard isManualActive, let name = flags.windowName else { return }
        DeviceActivityQueue.async { $0.stopMonitoring([DeviceActivityName(name)]) }
        flags.finish(name: name, now: Date(), blocks: FocusBlockStore.load(AppGroup.defaults))
        save()
        FocusShield.sync()
    }

    private func startWindow(kind: String, end: Date, now: Date) {
        guard isReady else {
            errorMessage = "先に「スクリーンタイムの許可」と「使ってよいアプリ」の選択をしてください。"
            return
        }
        let name = FocusPlan.name(kind: kind, end: end, id: String(UUID().uuidString.prefix(8)))
        let old = flags.windowName
        // 今かかっている時間帯(予定の時間の自動など)のほうが長く続くなら、そのまま(置きかえない)
        guard flags.begin(name: name, end: end, now: now) else {
            errorMessage = nil
            return
        }
        let stopOld = old.flatMap { FocusPlan.kind(fromName: $0) != "block" ? $0 : nil }
        save()
        FocusShield.sync()   // すぐに制限をかける
        errorMessage = nil

        // 前の手動・タイマーの監視は止める(予定ブロックの監視は残す)。
        // 終わりの時刻に、アプリを閉じていても拡張機能が制限を外せるように登録する(どちらも裏の列で)
        let schedule = Self.schedule(start: FocusPlan.registrationStart(end: end, now: now), end: end)
        DeviceActivityQueue.async { center in
            if let stopOld { center.stopMonitoring([DeviceActivityName(stopOld)]) }
            do {
                try center.startMonitoring(DeviceActivityName(name), during: schedule)
            } catch {
                let message = "終わりの時刻の自動解除を登録できませんでした。時間を過ぎたら、このアプリを開くと外れます。\n\(error.localizedDescription)"
                Task { @MainActor [weak self] in self?.errorMessage = message }
            }
        }
    }

    // MARK: - 予定ブロックの自動の集中モード

    /// 予定に合わせて、自動の集中モードを登録しなおす(同期のたびに呼ぶ)。
    /// オン・オフの設定は無く、いつもオン(12/27 本人の希望)
    /// upcoming は今日から先の予定。登録するのは今日と明日の分だけで、そのほかは、直された予定に気づくために見る
    func rescheduleBlocks(upcoming: [PlanItem]) {
        let today = DayKey.today(now: Date())
        let tomorrow = DayKey.adding(1, to: today)
        let originals = FocusOriginalStore.update(items: upcoming, today: today, AppGroup.defaults)
            .filter { $0.date <= tomorrow }
        let items = upcoming.filter { $0.date <= tomorrow }
        FocusClassStore.save(FocusPlan.classTimes(items: items, originals: originals), AppGroup.defaults)
        // 許可や使ってよいアプリの選択がまだなら、何もしない。
        // (起動してすぐは、許可してあっても「まだ」と返ることがあるので、登録ずみのものも消さない)
        guard isReady else { return }
        let now = Date()
        // もう始まっている時間帯は、本人が予定を消したり直したりしても、元の終了時刻まで残す。
        // Claude が予定を変えたときは、始まったあとでも新しい予定に合わせる
        let windows = FocusPlan.keepingStarted(FocusPlan.blockWindows(items: items, originals: originals, now: now),
                                               saved: FocusBlockStore.load(AppGroup.defaults),
                                               items: items, originals: originals,
                                               planIds: FocusBlockStore.loadPlanIds(AppGroup.defaults), now: now)
        let newNames = windows.map(\.name)

        // 監視の登録は裏の列で行う(係の返事を画面で待たない)。ここでは、登録できたものとして先に進める。
        // 登録できなかったものがあれば、あとで(列の中で)記録から外し、理由を画面に出す
        FocusBlockStore.save(windows, AppGroup.defaults)
        FocusBlockStore.savePlanIds(items, AppGroup.defaults)
        DeviceActivityQueue.async { center in
            // 前に登録した名前は、列の中で読む・書く(続けて呼ばれても、前の登録の結果を見てから決められる)
            let oldNames = AppGroup.defaults.stringArray(forKey: Self.scheduledKey) ?? []
            // なくなったものは止め、増えたものだけ登録する(登録済みのものはそのまま)
            let removed = oldNames.filter { !newNames.contains($0) }
            if !removed.isEmpty {
                center.stopMonitoring(removed.map { DeviceActivityName($0) })
            }
            var registered = oldNames.filter { newNames.contains($0) }
            var failed: [String] = []
            var problems: [String] = []
            for window in windows where !oldNames.contains(window.name) {
                do {
                    let start = FocusPlan.registrationStart(window, now: now)
                    try center.startMonitoring(DeviceActivityName(window.name), during: Self.schedule(start: start, end: window.end))
                    registered.append(window.name)
                } catch {
                    failed.append(window.name)
                    let range = "\(window.start.formatted(date: .omitted, time: .shortened))〜\(window.end.formatted(date: .omitted, time: .shortened))"
                    problems.append("\(range): \(error.localizedDescription)")
                }
            }
            AppGroup.defaults.set(registered, forKey: Self.scheduledKey)
            if !failed.isEmpty {
                // 重なったときの切りかえ用の記録(拡張機能も読む)から、登録できなかったものを外す
                FocusBlockStore.save(FocusBlockStore.load(AppGroup.defaults).filter { !failed.contains($0.name) },
                                     AppGroup.defaults)
            }
            let problem = problems.isEmpty ? nil : "自動の時間帯を登録できませんでした。\n" + problems.joined(separator: "\n")
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.registrationProblem = problem
                if !failed.isEmpty {
                    self.registeredBlocks.removeAll { failed.contains($0.name) }
                }
            }
        }

        // 今かかっている時間帯が無くなったら(Claude が予定を変えた・前の版の形)、今の時間帯に切りかえる。無ければ外れる
        if let active = flags.windowName, FocusPlan.kind(fromName: active) == "block", !newNames.contains(active) {
            flags.finish(name: active, now: now, blocks: windows)
        }
        // すでに始まっている時間帯は、iPhone が「始まり」を知らせてくれないことがあるので、ここでかける
        flags.beginCoveringBlock(now: now, blocks: windows)
        registeredBlocks = windows
        save()
        FocusShield.sync()
    }

    /// 画面に出すための予定(アプリで直した予定は、直す前の内容に戻す。制限は元の時刻のままなので)
    func focusItems(_ items: [PlanItem]) -> [PlanItem] {
        let dates = Set(items.map(\.date))
        return FocusPlan.focusItems(items, originals: FocusOriginalStore.edited(AppGroup.defaults).filter { dates.contains($0.date) })
    }

    // MARK: - ログアウト

    /// 集中モードを止めて、記録を消す。
    /// 登録してある予定の時間の集中モードだけは、これから始まる分も、終了時刻まで残す(ログアウトが抜け道にならないように)
    static func resetAll() {
        let now = Date()
        let kept = FocusPlan.remainingWindows(FocusBlockStore.load(AppGroup.defaults), now: now)
        let keptNames = kept.map(\.name)
        // 残すもの以外の監視を止めて、登録した名前の記録を直す(裏の列で。rescheduleBlocks と順番が入れかわらないように、記録もこの列で直す)
        DeviceActivityQueue.async { center in
            let stopped = center.activities.filter { !keptNames.contains($0.rawValue) }
            // 空の一覧を渡すと「全部止める」の意味になるので、あるときだけ
            if !stopped.isEmpty { center.stopMonitoring(stopped) }
            AppGroup.defaults.set(keptNames, forKey: scheduledKey)
        }
        var flags = FocusFlags()
        flags.beginCoveringBlock(now: now, blocks: kept)
        FocusFlagsStore.save(flags, AppGroup.defaults)
        FocusBlockStore.save(kept, AppGroup.defaults)
        FocusBlockStore.forgetPlanIds(AppGroup.defaults)   // ほかのアカウントの予定を「Claude の入れ直し」とみなさないように
        FocusClassStore.save([], AppGroup.defaults)
        FocusShield.sync()
        // 1日の使用上限: 監視は上の stopMonitoring で止まる。止め方を外し、次の refresh() で登録しなおされるようにする。
        // 決まりそのものは消さない(常時ブロックと同じ考え)
        DailyLimitShield.clear()
        DailyLimitStore.forgetRegistration()
        // 出発ロック: 予定が無くなるので外す
        LeaveLockController.shared.update(windows: [], isHome: false)
    }

    // MARK: - 中で使う道具

    private func save() {
        FocusFlagsStore.save(flags, AppGroup.defaults)
    }

    /// 登録ずみの始まりと同じか(年・月・日・時・分をくらべる)
    nonisolated private static func sameStart(_ a: DateComponents, _ b: DateComponents) -> Bool {
        a.year == b.year && a.month == b.month && a.day == b.day && a.hour == b.hour && a.minute == b.minute
    }

    nonisolated static func schedule(start: Date, end: Date) -> DeviceActivitySchedule {
        let calendar = DayKey.gregorian()
        let parts: Set<Calendar.Component> = [.year, .month, .day, .hour, .minute, .second]
        return DeviceActivitySchedule(
            intervalStart: calendar.dateComponents(parts, from: start),
            intervalEnd: calendar.dateComponents(parts, from: end),
            repeats: false
        )
    }
}
