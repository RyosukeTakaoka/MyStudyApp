import Foundation
import Observation

// メイン画面に出すデータを持つ場所(React でいう状態管理のストア)。
//
// データの流れ(オフライン対応の考え方):
//
//   画面  ←─ 読む ──  端末内の保存場所(LocalStore)  ←─ 同期 ─→  サーバー(Supabase)
//         ── 書く ─→
//
//   ・画面は、いつも「端末内の保存場所」だけを読み書きする。だから電波がなくても動く
//   ・チェックやふりかえりは、まず端末に「未送信」の印を付けて保存する
//   ・同期(sync)で、未送信の変更をサーバーへ送り、サーバーの最新を端末に取りこむ
@MainActor
@Observable
final class DayStore {
    /// 同期がうまくいかなかったときの理由
    enum SyncProblem: Equatable {
        case offline            // 電波がない
        case failed(String)     // それ以外の失敗(文は画面に出す)
    }

    /// 表示している日付("2026-11-13" の形)
    private(set) var selectedDate: String
    /// 今日の日付(日付が変わったら refreshToday() で更新する)
    private(set) var today: String
    /// その日の予定とタスク(表示順にならべ済み)
    private(set) var items: [PlanItem] = []
    /// その日の目標・ふりかえり(まだ行が無い日は nil)
    private(set) var day: DayInfo?
    /// 同期中か
    private(set) var isSyncing = false
    /// 直前の同期の問題(うまくいっていれば nil)
    private(set) var syncProblem: SyncProblem?
    /// まだサーバーに送れていない変更の数
    private(set) var pendingCount = 0
    /// 最後に同期が成功した時刻(通知の予約しなおしなどのきっかけに使う)
    private(set) var lastSyncSucceededAt: Date?

    /// ウィジェット用のデータが変わったときに呼ばれる(アプリ側で共有フォルダに書き出す)
    var onSnapshotChanged: ((WidgetSnapshot) -> Void)? {
        didSet {
            lastPublishedSnapshot = nil
            publishSnapshotIfChanged()
        }
    }
    private var lastPublishedSnapshot: WidgetSnapshot?
    /// アプリで予定を直す直前に、直す前の内容を渡す(集中モードの時間を元の予定のままにするため)
    var onWillEditPlan: ((PlanItem) -> Void)?
    /// 見本の画面(サインインしないで見る)のタイマーの記録。本物のときは nil
    var sampleSessions: [StudySession]?
    /// ふりかえりの入力欄の中身(保存前の下書き)
    var reflectionDraft = ""

    private let userId: UUID
    private let local: LocalStore
    private let api: PlanAPI
    /// まだ送っていないタイマーの記録
    private let sessions: SessionQueue
    /// まだ送っていない、アプリでの予定の編集
    private let edits: ItemEditQueue
    /// まだ送っていない、タイマーの記録の手直し(時刻を直した・足した・消した)
    private let sessionEdits: SessionEditQueue
    /// まだ送っていない「止めた理由」
    private let pauseReasons: PauseReasonQueue
    /// グラフ用に残しておくタイマーの記録(テストでは nil にできる)
    private let history: SessionHistory?
    /// 今の時刻を返す関数(テストのときに時刻を固定できるようにしている)
    private let now: () -> Date

    /// この起動中に、サーバーから読みこみ済みの日付
    private var pulledDates: Set<String> = []
    /// 電波がつながっているか(NetworkMonitor から教えてもらう)
    private var isOnline = true
    /// 実行中の同期。同期は必ず1つずつ順番に行う
    private var syncTask: Task<Void, Never>?
    /// 同期の最中に「もう一度同期して」と頼まれたか
    private var syncRequestedAgain = false
    /// 画面が閉じられているあいだ(ログアウト後など)は、同期の結果を保存しない
    private var isStopped = false

    init(userId: UUID, local: LocalStore, api: PlanAPI = RemoteAPI(), sessions: SessionQueue? = nil,
         edits: ItemEditQueue? = nil, sessionEdits: SessionEditQueue? = nil,
         history: SessionHistory? = nil, keepsHistory: Bool = true,
         now: @escaping () -> Date = Date.init) {
        self.userId = userId
        self.local = local
        self.api = api
        // 省略されたら、ふつうの保存場所を使う(初期値の式はメインスレッドの外で計算されるので、ここで作る)
        self.sessions = sessions ?? SessionQueue()
        self.edits = edits ?? ItemEditQueue()
        self.sessionEdits = sessionEdits ?? SessionEditQueue()
        self.pauseReasons = PauseReasonQueue()
        // 省略されたら、ふつうの保存場所を使う(keepsHistory = false ならグラフ用の記録を残さない。テスト用)
        self.history = history ?? (keepsHistory ? SessionHistory.shared : nil)
        self.now = now
        let today = DayKey.today(now: now())
        self.today = today
        self.selectedDate = today
        // まず端末内のデータをすぐ表示する(通信を待たない)
        reloadFromLocal(resetDraft: true)
    }

    // MARK: - 画面から使う値

    var blocks: [PlanItem] { items.filter(\.isBlock) }
    var tasks: [PlanItem] { items.filter { !$0.isBlock } }
    var doneCount: Int { items.filter(\.done).count }
    var totalCount: Int { items.count }
    var isToday: Bool { selectedDate == today }

    /// 保存済みのふりかえり(無ければ空文字)
    var savedReflection: String { day?.reflection ?? "" }
    /// 下書きが、保存済みの内容から変わっているか
    var isReflectionDirty: Bool { reflectionDraft != savedReflection }

    /// 表示中の日を、この起動中にサーバーから読みこめたか
    var hasPulledSelectedDate: Bool { pulledDates.contains(selectedDate) }

    /// 端末にデータが無く、最初の読みこみを待っている状態か(「読み込み中」表示に使う)
    var isWaitingForFirstLoad: Bool {
        items.isEmpty && day == nil && !hasPulledSelectedDate && syncProblem == nil
    }

    // MARK: - 日付の切り替え

    func goToPreviousDay() { select(DayKey.adding(-1, to: selectedDate)) }
    func goToNextDay() { select(DayKey.adding(1, to: selectedDate)) }
    func goToToday() { select(today) }

    /// 表示する日付を変える
    func select(_ date: String) {
        guard date != selectedDate else { return }
        // 書きかけのふりかえりが消えないように、先に保存する
        saveReflectionIfNeeded()

        selectedDate = date
        reloadFromLocal(resetDraft: true)   // 端末内のデータをすぐ表示
        requestSync()                       // 裏でサーバーの最新を取りにいく
    }

    /// アプリが前面に戻ったときに呼ぶ。日付が変わっていたら「今日」を更新する
    func refreshToday() {
        let newToday = DayKey.today(now: now())
        guard newToday != today else { return }
        let wasShowingToday = isToday
        today = newToday
        // 「今日」を見ていた場合は、新しい今日に移る(昨日の画面のまま残らないように)
        if wasShowingToday {
            select(newToday)
        }
        publishSnapshotIfChanged()
    }

    // MARK: - 今日の予定(タイマー・通知・ウィジェット用)

    /// 今日から days 日後までの予定(端末に保存してある分)
    func upcomingItems(days: Int) -> [PlanItem] {
        let dates = DayKey.keys(from: today, to: DayKey.adding(days, to: today))
        return PlanItem.sortedForDisplay(local.items(on: dates).map(\.item))
    }

    /// その日の予定(端末に保存してある分)
    func savedItems(on date: String) -> [PlanItem] {
        PlanItem.sortedForDisplay(local.items(on: [date]).map(\.item))
    }

    /// ウィジェットに渡すデータ(今日と明日)
    func makeSnapshot() -> WidgetSnapshot {
        var days: [String: WidgetSnapshot.Day] = [:]
        for key in [today, DayKey.adding(1, to: today)] {
            days[key] = WidgetSnapshot.Day(
                goal: local.days(on: [key]).first?.info.goal,
                items: PlanItem.sortedForDisplay(local.items(on: [key]).map(\.item)),
                targetMinutes: local.days(on: [key]).first?.info.targetMinutes
            )
        }
        return WidgetSnapshot(days: days)
    }

    private func publishSnapshotIfChanged() {
        guard let onSnapshotChanged, !isStopped else { return }
        let snapshot = makeSnapshot()
        guard snapshot != lastPublishedSnapshot else { return }
        lastPublishedSnapshot = snapshot
        onSnapshotChanged(snapshot)
    }

    /// 期間を指定して予定を読む(カレンダー用)。オフラインなら端末に保存してある分を返す
    func items(from: String, to: String) async -> [PlanItem] {
        if let fetched = try? await api.fetchItems(from: from, to: to) {
            // まだ送っていない変更は、端末側を優先して見せる
            let pending = Dictionary(local.pendingItems().map { ($0.item.id, $0.item) }, uniquingKeysWith: { a, _ in a })
            return fetched.map { pending[$0.id] ?? $0 }
        }
        return local.items(on: DayKey.keys(from: from, to: to)).map(\.item)
    }

    // MARK: - チェック

    /// 行がタップされたとき: チェックを付ける/外す
    func toggle(_ item: PlanItem) {
        guard var current = local.item(id: item.id) else { return }
        current.item.done.toggle()
        current.item.doneAt = current.item.done ? now() : nil
        current.needsSync = true            // 「未送信」の印
        local.save(items: [current])        // 1. 端末に保存(電波がなくても成功する)

        reloadFromLocal()                   // 2. 画面を更新
        requestSync()                       // 3. 裏でサーバーへ送る
    }

    /// ウィジェットでチェックされた記録を取りこむ(アプリを開いたときに呼ぶ)
    func applyWidgetToggles(_ toggles: [PendingToggle]) {
        guard !toggles.isEmpty else { return }
        for toggle in toggles {
            guard var current = local.item(id: toggle.itemId) else { continue }
            current.item.done = toggle.done
            current.item.doneAt = toggle.done ? (toggle.doneAt ?? now()) : nil
            current.needsSync = true
            local.save(items: [current])
        }
        reloadFromLocal()
        requestSync()
    }

    // MARK: - アプリでの予定の編集

    /// 予定を足す(アプリで入れた予定として。Claude の入れ直しでは消えない)
    func addItem(date: String, kind: String, startTime: String?, endTime: String?,
                 title: String, subject: String, note: String?,
                 weekGoalTitle: String? = nil, weekGoalBoxes: [Int] = [],
                 ankiTargets: [AnkiPlanTarget]? = nil) {
        let sameDay = local.items(on: [date]).map(\.item)
        let item = PlanItem(
            id: UUID(), date: date, kind: kind, startTime: startTime, endTime: endTime,
            title: title, subject: subject, sortOrder: (sameDay.map(\.sortOrder).max() ?? 0) + 10,
            source: "app", done: false, doneAt: nil, actualMinutes: nil, note: note,
            weekGoalTitle: weekGoalTitle, weekGoalBoxes: weekGoalBoxes,
            ankiTargets: ankiTargets, createdAt: now()
        )
        saveEdited(item)
    }

    /// 予定を直す。Claude が入れた予定も、直したら「アプリで入れた予定」になる(Claude の入れ直しで消えないように)
    func updateItem(_ edited: PlanItem) {
        guard let current = local.item(id: edited.id) else { return }
        var item = edited
        // チェックと実績は、編集画面ではなく端末の最新の値を使う
        item.done = current.item.done
        item.doneAt = current.item.doneAt
        item.actualMinutes = current.item.actualMinutes
        item.actualOverride = current.item.actualOverride
        onWillEditPlan?(current.item)
        item.source = "app"
        saveEdited(item, needsSync: current.needsSync)
    }

    /// 実績を手で直す(タイマーの押し忘れなど)。minutes が nil なら「タイマーの記録に戻す」。
    /// 予定の中身は変えないので、Claude が入れた予定のまま(入れ直しで消えるかどうかも変わらない)
    func setActualOverride(itemId: UUID, minutes: Int?) {
        guard var current = local.item(id: itemId), current.item.actualOverride != minutes else { return }
        current.item.actualOverride = minutes
        if let minutes {
            current.item.actualMinutes = minutes
        }
        current.needsSync = true
        local.save(items: [current])
        reloadFromLocal()
        requestSync()
    }

    /// 終わらなかった予定を明日に回す。明日に同じ内容の予定を作り、元の予定のメモに「→ 11/15(日)へ」と書く
    func moveToTomorrow(_ item: PlanItem) {
        let tomorrow = DayKey.adding(1, to: item.date)
        let tomorrowItems = local.items(on: [tomorrow]).map(\.item)
        let copy = PlanItem(
            id: UUID(), date: tomorrow, kind: item.kind, startTime: item.startTime, endTime: item.endTime,
            title: item.title, subject: item.subject,
            sortOrder: (tomorrowItems.map(\.sortOrder).max() ?? 0) + 10,
            source: "app", done: false, doneAt: nil, actualMinutes: nil, note: item.note,
            steps: item.steps, cautions: item.cautions,
            // つながっている週のやることも、そのまま明日の予定に付ける(週が変わって見つからなければ、箱は埋まらない)
            weekGoalTitle: item.weekGoalTitle, weekGoalBoxes: item.weekGoalBoxes,
            ankiTargets: item.ankiTargets, createdAt: now()
        )
        saveEdited(copy)

        guard let current = local.item(id: item.id) else { return }
        var original = current.item
        let mark = "→ \(DayKey.shortText(tomorrow))へ"
        if !(original.note ?? "").contains(mark) {
            original.note = [original.note, mark].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: " ")
        }
        // 明日やるので、今日答えた Anki をこの予定の枚数に入れない
        if original.ankiTargets != nil { original.ankiTargets = [] }
        onWillEditPlan?(current.item)
        original.source = "app"
        saveEdited(original, needsSync: current.needsSync)
    }

    /// 予定を消す(アプリで入れた・まだチェックしていない予定だけ)
    func deleteItem(_ item: PlanItem) {
        guard let current = local.item(id: item.id), current.item.source == "app", !current.item.done else { return }
        local.deleteItems(ids: [item.id])
        edits.add(.delete(item.id))
        reloadFromLocal()
        requestSync()
    }

    /// 消してよい予定か(画面で「削除」を出すかどうか)
    func canDelete(_ item: PlanItem) -> Bool { item.source == "app" && !item.done }

    private func saveEdited(_ item: PlanItem, needsSync: Bool = false) {
        local.save(items: [LocalItem(item: item, needsSync: needsSync)])
        edits.add(.upsert(item))
        reloadFromLocal()
        requestSync()
    }

    /// タイマーの区間の記録(いつ始めて、いつ止めたか)を残す。送るのは次の同期のとき
    func recordSession(_ session: StudySession?) {
        guard let session else { return }
        sessions.append(session)
        history?.append(session, now: now())
        sampleSessions?.append(session)   // 見本の画面でも、止めた分がすぐ出るように
        reloadFromLocal()
        requestSync()
    }

    /// 勉強のタイマーを止めた理由を残す(1タップで選んだとき)。送るのは次の同期のとき
    func setPauseReason(sessionId: UUID, reason: PauseReason) {
        pauseReasons.set(sessionId: sessionId, reason: reason, at: now())
        requestSync()
    }

    /// その予定のタイマーの記録(実績の時刻を手で直す画面用)。
    /// サーバーから読めればサーバーの記録、読めなければ端末に残っている記録。まだ送っていない分・手直しも入れる
    func sessions(for itemId: UUID) async -> [StudySession] {
        let unsent = sessions.pending.filter { $0.itemId == itemId }
        var base: [StudySession]
        if let remote = try? await api.fetchItemSessions(itemId: itemId) {
            base = remote
        } else {
            base = (history?.sessions ?? []).filter { $0.itemId == itemId }
        }
        let known = Set(base.map(\.id))
        base += unsent.filter { !known.contains($0.id) }
        return sessionEdits.applied(to: base)
            .filter { $0.itemId == itemId }
            .sorted { ($0.startedAt, $0.endedAt) < ($1.startedAt, $1.endedAt) }
    }

    /// タイマーの記録の時刻を手で直す(直した・足した・消した)。
    /// 円グラフ・勉強時間・予定の実績は、ここから計算し直される(サーバーでも同じ計算をする)
    func updateSessions(itemId: UUID, original: [StudySession], edited: [StudySession]) {
        let before = Dictionary(original.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let after = Set(edited.map(\.id))
        let changed = edited.filter { before[$0.id] != $0 }
        let removed = original.filter { !after.contains($0.id) }.map(\.id)
        guard !changed.isEmpty || !removed.isEmpty else { return }

        for session in changed {
            if sessions.contains(id: session.id) {
                sessions.replace(session)          // まだ送っていない記録なら、送る中身を直すだけ
            } else {
                sessionEdits.add(.upsert(session))
            }
        }
        for id in removed {
            if sessions.contains(id: id) {
                sessions.remove(ids: [id])
            } else {
                sessionEdits.add(.delete(id))
            }
        }
        history?.apply(upserts: changed, deletes: Set(removed))

        // 予定の実績も、直した区間から計算し直す(手で入れた分数があるときは、そちらが優先なので変えない)
        if var current = local.item(id: itemId), current.item.actualOverride == nil {
            current.item.actualMinutes = StudySession.mergedMinutes(edited)
            current.needsSync = true
            local.save(items: [current])
        }
        reloadFromLocal()
        requestSync()
    }

    /// タイマーで測った勉強時間を記録する(markDone = true なら、あわせてチェックも付ける)
    func recordStudy(itemId: UUID, minutes: Int, markDone: Bool) {
        guard var current = local.item(id: itemId) else { return }
        guard minutes > 0 || (markDone && !current.item.done) else { return }
        if minutes > 0 {
            current.item.actualMinutes = (current.item.actualMinutes ?? 0) + minutes
            // 手で直した実績があるときは、そこにも足す(直したあとに測った分も数えるため)
            if let override = current.item.actualOverride {
                current.item.actualOverride = override + minutes
                current.item.actualMinutes = override + minutes
            }
        }
        if markDone && !current.item.done {
            current.item.done = true
            current.item.doneAt = now()
        }
        current.needsSync = true
        local.save(items: [current])
        reloadFromLocal()
        requestSync()
    }

    // MARK: - ふりかえり

    /// ふりかえりを保存する
    func saveReflection() {
        var current = local.days(on: [selectedDate]).first
            ?? LocalDay(info: DayInfo(date: selectedDate, goal: nil, reflection: nil), reflectionNeedsSync: false)
        current.info.reflection = reflectionDraft
        current.reflectionNeedsSync = true
        local.save(days: [current])

        reloadFromLocal()
        requestSync()
    }

    /// 書きかけがあるときだけ保存する(日付を変える前や、アプリを閉じるときに呼ぶ)
    func saveReflectionIfNeeded() {
        if isReflectionDirty {
            saveReflection()
        }
    }

    // MARK: - 同期

    /// 同期して、終わるまで待つ(プル・トゥ・リフレッシュ用)
    func sync() async {
        await startSync().value
    }

    /// 同期を始める(終わるのを待たない)
    func requestSync() {
        startSync()
    }

    /// 電波の状態が変わったときに呼ぶ
    func setOnline(_ online: Bool) {
        let cameBack = online && !isOnline
        isOnline = online
        if cameBack {
            requestSync()   // つながったら、たまっていた変更を送る
        }
    }

    /// 画面が出た(true)/閉じられた(false)ときに呼ぶ。
    /// 閉じられているあいだは同期を止める(ログアウト後に、同期の結果が端末に保存されないようにするため)
    func setActive(_ active: Bool) {
        isStopped = !active
    }

    /// 同期は必ず1つずつ行う。すでに実行中なら、新しく始めずに「終わったらもう1回」と予約する。
    /// (2つの同期が同時に走ると、古い通信の結果があとから届いて、新しいチェックを上書きしてしまうため)
    @discardableResult
    private func startSync() -> Task<Void, Never> {
        if let running = syncTask {
            syncRequestedAgain = true
            return running
        }
        let task = Task {
            repeat {
                syncRequestedAgain = false
                await runSyncOnce()
            } while syncRequestedAgain && !isStopped
            syncTask = nil
        }
        syncTask = task
        return task
    }

    /// 同期1回ぶん: 「送る → 受け取る」の順に行う
    private func runSyncOnce() async {
        guard !isStopped else { return }
        isSyncing = true
        defer { isSyncing = false }

        var firstError: Error?
        do {
            try await pushPendingChanges()
        } catch {
            firstError = error
        }
        // 送るのに失敗しても、原因が「電波がない」以外なら、受け取りは試す
        // (新しい予定は表示できるようにするため。未送信の変更は消えずに残る)
        if firstError == nil || !ErrorText.isNetworkError(firstError!) {
            do {
                try await pullLatest()
            } catch {
                firstError = firstError ?? error
            }
        }

        guard !isStopped else { return }
        syncProblem = firstError.flatMap { Self.describe($0, isOnline: isOnline) }
        if firstError == nil { lastSyncSucceededAt = now() }
        reloadFromLocal()
    }

    /// 止めた理由を送る。タイマーの記録の行がまだ無ければ、次の同期でもう一度ためす(7日たったら捨てる)
    /// SQL(pause_reason の列)をまだ実行していないなどで送れなくても、ほかの同期はそのまま続ける
    private func pushPauseReasons() async {
        pauseReasons.dropOlder(than: now().addingTimeInterval(-7 * 24 * 3600))
        var sent: Set<UUID> = []
        for entry in pauseReasons.pending {
            // 記録そのものをまだ送っていなければ、あとで
            guard !sessions.contains(id: entry.sessionId) else { continue }
            do {
                if try await api.setPauseReason(sessionId: entry.sessionId, reason: entry.reason.rawValue) {
                    sent.insert(entry.sessionId)
                }
            } catch {
                print("止めた理由を送れませんでした: \(error)")
                break
            }
        }
        if !sent.isEmpty { pauseReasons.remove(sessionIds: sent) }
    }

    /// 送る: 端末にたまっている「未送信」の変更を、サーバーへ送る
    private func pushPendingChanges() async throws {
        // アプリで足した・直した・消した予定(チェックより先に送る。新しい予定がサーバーに無いとチェックを送れないため)
        let unsentEdits = edits.pending
        if !unsentEdits.isEmpty {
            let upserts = unsentEdits.compactMap { edit -> PlanItem? in
                if case .upsert(let item) = edit { return item } else { return nil }
            }
            let deletes = unsentEdits.compactMap { edit -> UUID? in
                if case .delete(let id) = edit { return id } else { return nil }
            }
            try await api.upsertItems(upserts)
            try await api.deleteItems(ids: deletes)
            guard !isStopped else { return }
            edits.remove(unsentEdits)
        }

        // タイマーの記録
        let unsentSessions = sessions.pending
        if !unsentSessions.isEmpty {
            try await api.insertSessions(unsentSessions)
            guard !isStopped else { return }
            sessions.remove(ids: Set(unsentSessions.map(\.id)))
        }

        // タイマーの記録の手直し(時刻を直した・足した・消した)
        let unsentSessionEdits = sessionEdits.pending
        if !unsentSessionEdits.isEmpty {
            let upserts = unsentSessionEdits.compactMap { edit -> StudySession? in
                if case .upsert(let session) = edit { return session } else { return nil }
            }
            let deletes = unsentSessionEdits.compactMap { edit -> UUID? in
                if case .delete(let id) = edit { return id } else { return nil }
            }
            try await api.upsertSessions(upserts)
            try await api.deleteSessions(ids: deletes)
            guard !isStopped else { return }
            sessionEdits.remove(unsentSessionEdits)
        }

        // 止めた理由(送れなくても、ほかの同期は止めない)
        await pushPauseReasons()
        guard !isStopped else { return }

        for pending in local.pendingItems() {
            try await api.updateProgress(
                id: pending.item.id,
                done: pending.item.done,
                doneAt: pending.item.doneAt,
                actualMinutes: pending.item.actualMinutes,
                actualOverride: pending.item.actualOverride
            )
            guard !isStopped else { return }
            // 送っているあいだに、もう一度タップされていないときだけ「送信済み」にする
            if var latest = local.item(id: pending.item.id),
               latest.needsSync,
               latest.item.done == pending.item.done,
               latest.item.doneAt == pending.item.doneAt,
               latest.item.actualMinutes == pending.item.actualMinutes,
               latest.item.actualOverride == pending.item.actualOverride {
                latest.needsSync = false
                local.save(items: [latest])
            }
        }

        for pending in local.pendingDays() {
            let text = pending.info.reflection ?? ""
            try await api.saveReflection(userId: userId, date: pending.info.date, reflection: text)
            guard !isStopped else { return }
            // 送っているあいだに、書き直されていないときだけ「送信済み」にする
            if var latest = local.days(on: [pending.info.date]).first,
               latest.reflectionNeedsSync,
               (latest.info.reflection ?? "") == text {
                latest.reflectionNeedsSync = false
                local.save(days: [latest])
            }
        }
    }

    /// 受け取る: サーバーの最新を読んで、端末内のデータに取りこむ
    private func pullLatest() async throws {
        // 表示中の日の前日〜7日後までをまとめて読む
        // (明日以降の予定も端末に入るので、オフラインでも先の日が見られる)
        let from = DayKey.adding(-1, to: selectedDate)
        let to = DayKey.adding(7, to: selectedDate)
        let dates = DayKey.keys(from: from, to: to)

        // 「async let」で2つの通信を同時に進める
        async let fetchedItems = api.fetchItems(from: from, to: to)
        async let fetchedDays = api.fetchDays(from: from, to: to)
        let (serverItems, serverDays) = try await (fetchedItems, fetchedDays)
        guard !isStopped else { return }

        // 通信が終わった「今」の端末内データと合体させる
        // (通信中にタップされたチェックは「未送信」の印が付いているので、消されない)
        var itemChanges = SyncMerge.items(server: serverItems, local: local.items(on: dates))
        // まだ送っていない編集がある予定は、端末側をそのまま残す(サーバーの古い内容で上書きしない・消さない)
        let editing = edits.pendingIds
        itemChanges.save.removeAll { editing.contains($0.item.id) }
        itemChanges.deleteIds.removeAll { editing.contains($0) }
        local.save(items: itemChanges.save)
        local.deleteItems(ids: itemChanges.deleteIds)

        let dayChanges = SyncMerge.days(server: serverDays, local: local.days(on: dates), dates: dates)
        local.save(days: dayChanges.save)
        local.deleteDays(dates: dayChanges.deleteDates)

        pulledDates.formUnion(dates)
    }

    // MARK: - 中で使う道具

    /// 端末内のデータを読み直して、画面用の値を更新する
    private func reloadFromLocal(resetDraft: Bool = false) {
        let wasDirty = isReflectionDirty
        items = PlanItem.sortedForDisplay(local.items(on: [selectedDate]).map(\.item))
        day = local.days(on: [selectedDate]).first?.info
        // 書きかけでなければ、入力欄を保存済みの内容に合わせる
        if resetDraft || !wasDirty {
            reflectionDraft = savedReflection
        }
        pendingCount = local.pendingItems().count + local.pendingDays().count + sessions.pending.count + edits.pending.count
            + sessionEdits.pending.count
        publishSnapshotIfChanged()
    }

    /// エラーを、画面に出す形に分類する(お知らせするほどでもないときは nil)
    private static func describe(_ error: Error, isOnline: Bool) -> SyncProblem? {
        // 通信が途中で取り消されただけなら、問題として出さない
        if error is CancellationError || (error as? URLError)?.code == .cancelled {
            return nil
        }
        if !isOnline || ErrorText.isNetworkError(error) {
            return .offline
        }
        return .failed(ErrorText.message(for: error))
    }
}
