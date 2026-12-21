#if canImport(ManagedSettings)
import DeviceActivity
import FamilyControls
import Foundation
import ManagedSettings

// 1日の使用上限: 選んだアプリ・サイトを「1日 ○分まで」使えるようにし、超えたらその日の終わりまで止める。
//
// しくみ:
//   - 監視は1つだけ(名前 "limit.daily"、毎日 0:00〜23:59:59)。決まりごとに「イベント」(名前 "limit.<id>")を1つ持たせる。
//     Apple の監視の上限(1つのアプリと拡張機能で合わせて20個)を使いすぎないため
//   - 決まりの時間に達すると、拡張機能の eventDidReachThreshold が呼ばれ、その日に「達した」と記録して止める
//   - 次の日の始まり(その日に初めて iPhone を使ったとき)に、拡張機能の intervalDidStart で外す
//   - きびしくする変更(足す・短くする・アプリを足す)はすぐ効き、ゆるめる変更(長くする・外す・消す)は翌日 0:00 から
// (アプリと、アプリを閉じていても動く監視の拡張機能の両方で使う。拡張機能はメモリが少ないので、軽い処理だけ)

extension ManagedSettingsStore.Name {
    /// 1日の使用上限で止めるための店(集中モード・常時ブロックとは別。Apple はいちばんきびしい設定を合わせて使う)
    static let dailyLimit = Self("dailyLimit")
}

/// 1つの決まり。例: 「ニコニコ動画」1日30分
struct DailyLimitRule: Codable, Identifiable, Equatable {
    var id: String                       // 短い UUID(8文字)。イベント名 "limit.<id>" に使う
    var title: String                    // 自分でつける名前(例「ニコニコ動画」)。アプリの名前は API から取れないため
    var minutes: Int                     // 1日に使ってよい分(5〜240、5分きざみ)
    var selection: FamilyActivitySelection   // 選んだアプリ・サイト・カテゴリ
    var effectiveFrom: String?           // ゆるめる変更が効く日(待っている変更だけに入れる。DayKey "yyyy-MM-dd")
    var lastDay: String?                 // 最後の日(この日を過ぎたら、登録からも画面からも外す)

    static let minMinutes = 5
    static let maxMinutes = 240
    static let stepMinutes = 5

    static func newId() -> String { String(UUID().uuidString.prefix(8)).lowercased() }

    var isNiconico: Bool { id == DailyLimitStore.niconicoId }

    /// 最後の日を過ぎていないか
    func isActive(today: String) -> Bool { lastDay.map { today <= $0 } ?? true }
}

/// ゆるめる変更の待ち(翌日 0:00 から効く)。remove が true なら、その日に決まりを消す
struct DailyLimitPending: Codable, Equatable {
    var rule: DailyLimitRule
    var remove: Bool = false
}

/// 1日の使用上限の保存場所(App Group。拡張機能からも読めるように)
enum DailyLimitStore {
    static let rulesKey = "dailyLimit.rules"
    static let pendingKey = "dailyLimit.pending"
    static let reachedKey = "dailyLimit.reached"
    static let registeredHashKey = "dailyLimit.registeredHash"
    static let registeredAtKey = "dailyLimit.registeredAt"
    /// ニコニコ動画の決まりを一度作ったか(本人が消したあと、また作らないため)
    static let niconicoCreatedKey = "dailyLimit.niconicoCreated"

    /// ニコニコ動画の決まり(アプリが自動で作る)
    static let niconicoId = "niconico"
    static let niconicoTitle = "ニコニコ動画"
    static let niconicoMinutes = 30
    /// ニコニコ動画を1日30分にする最後の日(次の日 2027/1/5 からは常時ブロックで完全に止める)
    static let niconicoLastDay = "2027-01-04"

    private static var defaults: UserDefaults { AppGroup.defaults }

    // MARK: 決まり

    static func rules() -> [DailyLimitRule] { decode([DailyLimitRule].self, rulesKey) ?? [] }
    static func saveRules(_ rules: [DailyLimitRule]) { encode(rules, rulesKey) }

    static func pending() -> [DailyLimitPending] { decode([DailyLimitPending].self, pendingKey) ?? [] }
    static func savePending(_ pending: [DailyLimitPending]) { encode(pending, pendingKey) }

    /// 今日使う決まり(最後の日を過ぎたものは入れない)。ニコニコ動画が先頭
    static func activeRules(today: String) -> [DailyLimitRule] {
        rules().filter { $0.isActive(today: today) }
            .sorted { ($0.isNiconico ? 0 : 1) < ($1.isNiconico ? 0 : 1) }
    }

    /// 数える対象。ニコニコ動画の決まりは、常時ブロックの「1月5日から止めるアプリ・サイト」をいつも読み直して合わせる
    /// (あとからアプリやサイトを足しても反映されるように)
    static func selection(for rule: DailyLimitRule) -> FamilyActivitySelection {
        guard rule.isNiconico else { return rule.selection }
        var merged = rule.selection
        let niconico = PermanentBlockStore.niconicoApps()
        merged.applicationTokens.formUnion(niconico.applicationTokens)
        merged.webDomainTokens.formUnion(niconico.webDomainTokens)
        merged.categoryTokens.formUnion(niconico.categoryTokens)
        return merged
    }

    static func isEmptySelection(_ s: FamilyActivitySelection) -> Bool {
        s.applicationTokens.isEmpty && s.webDomainTokens.isEmpty && s.categoryTokens.isEmpty
    }

    /// ニコニコ動画の決まりを、決まった形(1日30分・1/4まで)にそろえる。何か変えたら true。
    /// 常時ブロックと同じように、本人がアプリの中から長くする・消すことはできない(12/21 本人の希望。甘えないため)。
    /// 無ければ作り、分や最後の日が変わっていれば元に戻し、ゆるめる待ち(長くする・消す)があれば捨てる。
    /// 止めるアプリ・サイトを足す(きびしくする)のは、常時ブロックの「1月5日から止めるアプリ・サイト」でできる
    @discardableResult
    static func ensureNiconicoRule(today: String) -> Bool {
        guard today <= niconicoLastDay else { return false }
        defaults.set(true, forKey: niconicoCreatedKey)
        var list = rules()
        var changed = false
        if let index = list.firstIndex(where: { $0.isNiconico }) {
            var rule = list[index]
            if rule.minutes != niconicoMinutes || rule.lastDay != niconicoLastDay || rule.title != niconicoTitle || rule.effectiveFrom != nil {
                rule.minutes = niconicoMinutes
                rule.lastDay = niconicoLastDay
                rule.title = niconicoTitle
                rule.effectiveFrom = nil
                list[index] = rule
                changed = true
            }
        } else {
            list.insert(DailyLimitRule(id: niconicoId, title: niconicoTitle, minutes: niconicoMinutes,
                                       selection: FamilyActivitySelection(), lastDay: niconicoLastDay), at: 0)
            changed = true
        }
        if changed { saveRules(list) }
        let waiting = pending()
        let kept = waiting.filter { !$0.rule.isNiconico }
        if kept.count != waiting.count {
            savePending(kept)
            changed = true
        }
        return changed
    }

    // MARK: 変え方(きびしくするのはすぐ、ゆるめるのは翌日から)

    /// 決まりを足す・直す。きびしくする分はすぐ効かせ、ゆるめる分は翌日 0:00 からの待ちにする
    static func upsert(_ edited: DailyLimitRule, today: String) {
        // ニコニコ動画の決まりは変えられない(止めるアプリ・サイトを足すのは、常時ブロックのほうで)
        guard !edited.isNiconico else { return }
        var list = rules()
        var waiting = pending().filter { $0.rule.id != edited.id }
        guard let index = list.firstIndex(where: { $0.id == edited.id }) else {
            // 新しい決まりは、すぐ効く
            var rule = edited
            rule.effectiveFrom = nil
            list.append(rule)
            saveRules(list)
            savePending(waiting)
            return
        }
        let old = list[index]
        // すぐ効く分: 短いほうの分・合わせた選択・新しい名前
        var now = old
        now.title = edited.title
        now.minutes = min(old.minutes, edited.minutes)
        now.selection.applicationTokens.formUnion(edited.selection.applicationTokens)
        now.selection.webDomainTokens.formUnion(edited.selection.webDomainTokens)
        now.selection.categoryTokens.formUnion(edited.selection.categoryTokens)
        list[index] = now
        // ゆるめる分(長くする・アプリやサイトを外す)が残っていれば、翌日からの待ちにする
        if edited.minutes != now.minutes || edited.selection != now.selection {
            var later = edited
            later.lastDay = old.lastDay
            later.effectiveFrom = DayKey.adding(1, to: today)
            waiting.append(DailyLimitPending(rule: later))
        }
        saveRules(list)
        savePending(waiting)
    }

    /// 決まりを消す(翌日 0:00 から。今日はこのまま)
    static func removeTomorrow(id: String, today: String) {
        // ニコニコ動画の決まりは消せない(1/4 を過ぎると自動で外れる)
        guard id != niconicoId, let rule = rules().first(where: { $0.id == id }) else { return }
        var waiting = pending().filter { $0.rule.id != id }
        var later = rule
        later.effectiveFrom = DayKey.adding(1, to: today)
        waiting.append(DailyLimitPending(rule: later, remove: true))
        savePending(waiting)
    }

    /// その日になった待ちを入れかえ、最後の日を過ぎた決まりを外す。何か変わったら true
    @discardableResult
    static func applyPendingIfDue(today: String) -> Bool {
        var list = rules()
        let before = list
        var waiting: [DailyLimitPending] = []
        for change in pending() where !change.rule.isNiconico {   // ニコニコ動画はゆるめない
            guard let from = change.rule.effectiveFrom, from <= today else {
                waiting.append(change)
                continue
            }
            if change.remove {
                list.removeAll { $0.id == change.rule.id }
            } else if let index = list.firstIndex(where: { $0.id == change.rule.id }) {
                var rule = change.rule
                rule.effectiveFrom = nil
                list[index] = rule
            }
        }
        list.removeAll { !$0.isActive(today: today) }
        waiting.removeAll { change in !list.contains(where: { $0.id == change.rule.id }) }
        let changed = list != before || waiting != pending()
        saveRules(list)
        savePending(waiting)
        return changed
    }

    // MARK: その日に上限に達した決まり

    private struct Reached: Codable { var day: String; var ids: [String] }

    /// 今日上限に達した決まりの id(日付が今日でなければ空)
    static func reachedIds(today: String) -> Set<String> {
        guard let reached = decode(Reached.self, reachedKey), reached.day == today else { return [] }
        return Set(reached.ids)
    }

    static func addReached(id: String, today: String) {
        var ids = reachedIds(today: today)
        ids.insert(id)
        encode(Reached(day: today, ids: ids.sorted()), reachedKey)
    }

    /// 日付が今日でない記録を消す
    static func dropStaleReached(today: String) {
        if let reached = decode(Reached.self, reachedKey), reached.day != today {
            defaults.removeObject(forKey: reachedKey)
        }
    }

    /// 今日ニコニコ動画の上限に達したか(常時ブロックが、ニコニコのサイトを名前で止めるのに使う)
    static func niconicoLimitReached(today: String) -> Bool {
        reachedIds(today: today).contains(niconicoId)
    }

    // MARK: 登録の記録

    static var registeredHash: String? { defaults.string(forKey: registeredHashKey) }
    static var registeredAt: Date? { defaults.object(forKey: registeredAtKey) as? Date }

    static func markRegistered(hash: String, at date: Date) {
        defaults.set(hash, forKey: registeredHashKey)
        defaults.set(date, forKey: registeredAtKey)
    }

    static func forgetRegistration() {
        defaults.removeObject(forKey: registeredHashKey)
    }

    // MARK: 中で使う道具

    private static func decode<T: Decodable>(_ type: T.Type, _ key: String) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private static func encode<T: Encodable>(_ value: T, _ key: String) {
        if let data = try? JSONEncoder().encode(value) {
            defaults.set(data, forKey: key)
        }
    }
}

/// 上限に達した決まりのアプリ・サイトを止める係
enum DailyLimitShield {
    /// 今日上限に達した決まりのアプリ・サイト・カテゴリを止める。何回呼んでも同じ結果
    static func apply(now: Date = Date()) {
        let today = DayKey.today(now: now)
        DailyLimitStore.dropStaleReached(today: today)
        let reached = DailyLimitStore.reachedIds(today: today)
        var apps = Set<ApplicationToken>()
        var webs = Set<WebDomainToken>()
        var categories = Set<ActivityCategoryToken>()
        for rule in DailyLimitStore.activeRules(today: today) where reached.contains(rule.id) {
            let selection = DailyLimitStore.selection(for: rule)
            apps.formUnion(selection.applicationTokens)
            webs.formUnion(selection.webDomainTokens)
            categories.formUnion(selection.categoryTokens)
        }
        let store = ManagedSettingsStore(named: .dailyLimit)
        store.shield.applications = apps.isEmpty ? nil : apps
        store.shield.webDomains = webs.isEmpty ? nil : webs
        if categories.isEmpty {
            store.shield.applicationCategories = nil
            store.shield.webDomainCategories = nil
        } else {
            store.shield.applicationCategories = .specific(categories)
            store.shield.webDomainCategories = .specific(categories)
        }
    }

    static func clear() {
        ManagedSettingsStore(named: .dailyLimit).clearAllSettings()
    }
}

/// 監視 "limit.daily" の登録(アプリと拡張機能の両方から呼ぶ)
enum DailyLimitMonitor {
    static let activityName = "limit.daily"
    static let eventPrefix = "limit."
    /// 登録してすぐの合図を無視する秒数(iOS 26 で、登録してすぐに合図が来る不具合が報告されているため)
    static let ignoreSeconds: TimeInterval = 60

    static var activity: DeviceActivityName { DeviceActivityName(activityName) }

    /// 決まりが変わっていたら登録しなおす。失敗したら理由を返す(うまくいけば nil)
    @discardableResult
    static func register(now: Date = Date()) -> String? {
        let center = DeviceActivityCenter()
        let today = DayKey.today(now: now)
        let rules = DailyLimitStore.activeRules(today: today)
            .filter { !DailyLimitStore.isEmptySelection(DailyLimitStore.selection(for: $0)) }
        guard !rules.isEmpty else {
            center.stopMonitoring([activity])
            DailyLimitStore.forgetRegistration()
            return nil
        }
        let hash = Self.hash(rules)
        // 決まりが同じなら何もしない(登録しなおすたびに、早すぎる合図が来やすくなるため)
        if hash == DailyLimitStore.registeredHash && center.activities.contains(activity) { return nil }

        var events: [DeviceActivityEvent.Name: DeviceActivityEvent] = [:]
        for rule in rules {
            events[DeviceActivityEvent.Name(eventPrefix + rule.id)] = event(for: rule)
        }
        // 毎日 0:00:00〜23:59:59 をくり返す
        let schedule = DeviceActivitySchedule(
            intervalStart: DateComponents(hour: 0, minute: 0, second: 0),
            intervalEnd: DateComponents(hour: 23, minute: 59, second: 59),
            repeats: true
        )
        do {
            center.stopMonitoring([activity])
            try center.startMonitoring(activity, during: schedule, events: events)
            DailyLimitStore.markRegistered(hash: hash, at: now)
            return nil
        } catch {
            DailyLimitStore.forgetRegistration()
            return message(for: error)
        }
    }

    private static func event(for rule: DailyLimitRule) -> DeviceActivityEvent {
        let selection = DailyLimitStore.selection(for: rule)
        let threshold = DateComponents(hour: rule.minutes / 60, minute: rule.minutes % 60)
        if #available(iOS 17.4, *) {
            // その日の 0 時からの使用も数える(昼に決まりを作っても、朝からの分が入る)
            return DeviceActivityEvent(applications: selection.applicationTokens,
                                       categories: selection.categoryTokens,
                                       webDomains: selection.webDomainTokens,
                                       threshold: threshold,
                                       includesPastActivity: true)
        } else {
            return DeviceActivityEvent(applications: selection.applicationTokens,
                                       categories: selection.categoryTokens,
                                       webDomains: selection.webDomainTokens,
                                       threshold: threshold)
        }
    }

    /// 合図を受けてよいか(登録してから 60 秒たっているか)
    static func acceptsEvent(now: Date = Date()) -> Bool {
        guard let at = DailyLimitStore.registeredAt else { return true }
        return now.timeIntervalSince(at) >= ignoreSeconds
    }

    /// イベント名 "limit.ab12cd34" → "ab12cd34"
    static func ruleId(fromEvent name: String) -> String? {
        guard name.hasPrefix(eventPrefix) else { return nil }
        let id = String(name.dropFirst(eventPrefix.count))
        return id.isEmpty ? nil : id
    }

    /// 決まりの中身から作る、並び順に左右されない目印(Set の並びは起動ごとに変わるため、トークンを1つずつ並べ替える)
    static func hash(_ rules: [DailyLimitRule]) -> String {
        let encoder = JSONEncoder()
        func tokens<T: Encodable>(_ set: Set<T>) -> String {
            set.compactMap { try? encoder.encode($0).base64EncodedString() }.sorted().joined(separator: ",")
        }
        let text = rules.sorted { $0.id < $1.id }.map { rule -> String in
            let s = DailyLimitStore.selection(for: rule)
            return "\(rule.id)|\(rule.minutes)|a:\(tokens(s.applicationTokens))|w:\(tokens(s.webDomainTokens))|c:\(tokens(s.categoryTokens))"
        }.joined(separator: "\n")
        // FNV-1a(64ビット)
        var h: UInt64 = 0xcbf29ce484222325
        for byte in ("v1\n" + text).utf8 {
            h ^= UInt64(byte)
            h = h &* 0x100000001b3
        }
        return String(h, radix: 16)
    }

    /// 登録に失敗したときの、画面に出す理由
    static func message(for error: Error) -> String {
        // DeviceActivityCenter.MonitoringError の種類ごとに、わかりやすい言葉にする
        // (種類の名前で引くので、iOS が新しい種類を足しても、そのまま名前を出せる)
        let known = [
            "excessiveActivities": "監視の数が多すぎます(Apple の上限は 20 個)。自動の時間帯が多い日は、少し減らしてください。",
            "intervalTooLong": "時間帯が長すぎます。",
            "intervalTooShort": "時間帯が短すぎます。",
            "invalidDateComponents": "時刻の指定がおかしいです。",
            "unauthorized": "スクリーンタイムの許可がありません。",
        ]
        let reason: String
        if let e = error as? DeviceActivityCenter.MonitoringError {
            let name = String(describing: e)
            reason = known[name] ?? "\(name)(\(error.localizedDescription))"
        } else {
            reason = error.localizedDescription
        }
        return "1日の使用上限を登録できませんでした。\(reason)"
    }
}
#endif
