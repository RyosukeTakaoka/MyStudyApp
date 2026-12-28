import Foundation

// 集中モード(スクリーンタイムで、選んだアプリ以外を制限する)の「時間の決まり」。
//
// 集中モードは、いつも「始まりと終わりが決まった時間帯(ウィンドウ)」として扱います。
//   ・block  … 予定ブロックの時間に自動でかかる
//   ・timer  … タイマー中にかかる
//   ・manual … 「今すぐ集中モード」でかかる
// 終わりの時刻を必ず決めておくことで、アプリを開けなくなっても、時間が来れば必ず解除されます。
//
// block は、本人が途中で終えることはできません(12/27 本人の希望。勉強中に自分で外せないように)。
// 予定のチェック・タイマーの一時停止・終了・予定の編集や削除をしても、予定の終了時刻まで続きます。
//
// Claude が予定を変えたときは、勉強の予定が始まったあとでも、新しい予定に合わせます(12/28 本人の希望。keepingStarted)。
//   例: 答練が早く終わったので、Claude が終わりを早めて次の予定を前に詰めた → 制限も新しい終わりの時刻で外れる
//       Claude が、勉強の予定の時間に休憩を入れた → その時間は外れる
// iPhone に届くのは、アプリを開いて同期したときです(閉じたままだと、前の時刻のまま)。
//
// 学校の授業の時間には、block も timer もかけません(12/27 本人の希望)。
// 勉強の予定やタイマーが授業と重なったら、授業の始まりで終わり、授業のあとに残りがあればまたかかります。
//
// 本人がアプリで「生活」「授業」などを足しても、Claude が入れた予定を直しても、制限は外れません(12/27 本人の希望)。
//   ・授業として除くのは、Claude が入れた授業だけ
//   ・Claude が入れた予定をアプリで直した・消したときは、直す前の内容(FocusOriginal)で時間を決める

/// いま集中モードがかかっているかの記録。アプリと監視用の拡張機能の両方が読み書きします。
struct FocusFlags: Codable, Equatable {
    /// いまかかっている集中モードの終わりの時刻(かかっていなければ nil)
    var windowEnd: Date?
    /// いまかかっている集中モードの名前
    var windowName: String?

    func shouldShield(now: Date) -> Bool {
        guard let windowEnd else { return false }
        return windowEnd > now
    }
}

// 時間帯が重なったときの決まり(例: 自動の集中モード 13:20〜19:00 の途中で、タイマーを始めた)
//   ・新しい時間帯は、今の時間帯より長く続くときだけ置きかえる(短いほうに置きかえて、早く外れないように)
//   ・時間帯が終わった・止めたときは、まだ続いている自動の時間帯があれば、そちらに切りかえる
//     (タイマーを止めても、予定の時間の集中モードは続く)
extension FocusFlags {
    /// 新しい時間帯を始める。今かかっている時間帯のほうが長く続くなら、そのまま(false を返す)
    @discardableResult
    mutating func begin(name: String, end: Date, now: Date) -> Bool {
        if let current = windowEnd, windowName != nil, current > now, current >= end {
            return false
        }
        windowEnd = end
        windowName = name
        return true
    }

    /// 時間帯 name が終わった(止めた)とき。今かかっているのが別の時間帯なら、何もしない。
    /// 外したあと、まだ続いている自動の時間帯(blocks)があれば、いちばん長く続くものに切りかえる
    mutating func finish(name: String?, now: Date, blocks: [FocusPlan.Window]) {
        guard name == nil || windowName == name else { return }
        windowEnd = nil
        windowName = nil
        let covering = blocks.filter { block in
            block.name != name && block.canBegin(at: now)
        }
        if let next = covering.max(by: { $0.end < $1.end }) {
            windowEnd = next.end
            windowName = next.name
        }
    }
}

extension FocusFlags {
    /// 今かかっていなければ、今の時刻をふくむ自動の時間帯(blocks)をかける。かけたら true。
    /// (拡張機能が時間の始まりに呼ばれなかったときの保険。アプリを開いたとき・開いているあいだに使う)
    @discardableResult
    mutating func beginCoveringBlock(now: Date, blocks: [FocusPlan.Window]) -> Bool {
        guard !shouldShield(now: now) else { return false }
        let covering = blocks.filter { $0.canBegin(at: now) }
        guard let window = covering.max(by: { $0.end < $1.end }) else { return false }
        windowEnd = window.end
        windowName = window.name
        return true
    }
}

/// 登録した自動の時間帯の一覧(アプリと拡張機能の両方が読む。重なったときの切りかえに使う)
enum FocusBlockStore {
    private static let key = "focus.blockWindows"

    static func load(_ defaults: UserDefaults) -> [FocusPlan.Window] {
        guard let data = defaults.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([FocusPlan.Window].self, from: data)) ?? []
    }

    static func save(_ windows: [FocusPlan.Window], _ defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(windows) {
            defaults.set(data, forKey: key)
        }
    }

    // 時間帯を登録したときの、Claude が入れた予定の id。
    // 始まった予定が一覧から消えたとき、Claude が入れ直したのか(新しい id の予定がある)、本人が消したのかを見分ける
    private static let planIdsKey = "focus.blockPlanIds"

    /// まだ保存していなければ nil
    static func loadPlanIds(_ defaults: UserDefaults) -> Set<UUID>? {
        defaults.stringArray(forKey: planIdsKey).map { Set($0.compactMap(UUID.init(uuidString:))) }
    }

    static func savePlanIds(_ items: [PlanItem], _ defaults: UserDefaults) {
        defaults.set(items.filter { $0.isBlock && $0.source == "claude" }.map(\.id.uuidString), forKey: planIdsKey)
    }

    static func forgetPlanIds(_ defaults: UserDefaults) { defaults.removeObject(forKey: planIdsKey) }
}

/// Claude が入れた予定の、アプリで直す前の内容(集中モードの時間を決めるのに使う分だけ)
struct FocusOriginal: Codable, Equatable {
    let id: UUID
    let date: String
    let startTime: String?
    let endTime: String?
    let title: String
    let subject: String

    /// Claude が入れた、時間つきの予定だけ(それ以外は nil)
    init?(_ item: PlanItem) {
        guard item.isBlock, item.source == "claude" else { return nil }
        id = item.id
        date = item.date
        startTime = item.startTime
        endTime = item.endTime
        title = item.title
        subject = item.subject
    }

    /// 集中モードの時間を決めるための予定の形
    var item: PlanItem {
        PlanItem(id: id, date: date, kind: "block", startTime: startTime, endTime: endTime,
                 title: title, subject: subject, sortOrder: 0, source: "claude", done: false)
    }
}

/// アプリで直した予定の、直す前の内容を取っておく場所
enum FocusOriginalStore {
    /// アプリで直した・消した予定の、直す前の内容
    private static let editedKey = "focus.originals"
    /// 前に見たときの、Claude が入れた予定(ほかの端末で直されたことに気づくため)
    private static let knownKey = "focus.knownPlans"

    static func edited(_ defaults: UserDefaults) -> [FocusOriginal] { load(editedKey, defaults) }

    /// この端末で、Claude が入れた予定を直す直前に呼ぶ
    static func remember(_ item: PlanItem, _ defaults: UserDefaults) {
        guard let original = FocusOriginal(item) else { return }
        var saved = edited(defaults)
        guard !saved.contains(where: { $0.id == original.id }) else { return }
        saved.append(original)
        save(saved, editedKey, defaults)
    }

    /// 同期のたびに呼ぶ。ほかの端末(Mac など)で直された予定も見つけて足し、過ぎた日の分は消す
    @discardableResult
    static func update(items: [PlanItem], today: String, _ defaults: UserDefaults) -> [FocusOriginal] {
        let saved = FocusPlan.originals(saved: edited(defaults), known: load(knownKey, defaults), items: items, today: today)
        save(saved, editedKey, defaults)
        save(items.compactMap(FocusOriginal.init), knownKey, defaults)
        return saved
    }

    private static func load(_ key: String, _ defaults: UserDefaults) -> [FocusOriginal] {
        guard let data = defaults.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([FocusOriginal].self, from: data)) ?? []
    }

    private static func save(_ originals: [FocusOriginal], _ key: String, _ defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(originals) {
            defaults.set(data, forKey: key)
        }
    }
}

/// 学校の授業の時間の一覧(タイマーを始めたときに、授業に食いこまないように見る)
enum FocusClassStore {
    private static let key = "focus.classTimes"

    static func load(_ defaults: UserDefaults) -> [DateInterval] {
        guard let data = defaults.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([DateInterval].self, from: data)) ?? []
    }

    static func save(_ classes: [DateInterval], _ defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(classes) {
            defaults.set(data, forKey: key)
        }
    }
}

/// FocusFlags の保存場所(App Group の UserDefaults)
enum FocusFlagsStore {
    private static let key = "focus.flags"

    static func load(_ defaults: UserDefaults) -> FocusFlags {
        guard let data = defaults.data(forKey: key),
              let flags = try? JSONDecoder().decode(FocusFlags.self, from: data)
        else { return FocusFlags() }
        return flags
    }

    static func save(_ flags: FocusFlags, _ defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(flags) {
            defaults.set(data, forKey: key)
        }
    }
}

enum FocusPlan {
    /// スクリーンタイムの決まりで、自動の時間帯は15分以上でないと登録できない
    static let minimumSeconds: TimeInterval = 15 * 60
    /// 一度に登録できる数には上限(20)があるので、余裕をもって少なめにする
    static let maxBlockWindows = 15

    struct Window: Codable, Equatable {
        let name: String
        let start: Date
        /// 時間帯の終わり(自動の時間帯は、予定の終了時刻)
        let end: Date
        /// 前の版(12/27 より前)が保存した時間帯だけに入っている、予定の終了時刻。
        /// 前の版は end が 23:59 で、自分で押して終える形だった。今の版では作らない
        var plannedEnd: Date? = nil

        /// アプリが新しくかけてよい時刻か(始まり〜予定の終わり)
        func canBegin(at now: Date) -> Bool {
            start <= now && now < (plannedEnd ?? end)
        }
    }

    /// 名前の形: "focus.<種類>.<終わりの時刻(秒)>.<id>"(拡張機能は名前から終わりの時刻を読む)
    static func name(kind: String, end: Date, id: String) -> String {
        "focus.\(kind).\(Int(end.timeIntervalSince1970)).\(id)"
    }

    static func kind(fromName name: String) -> String? {
        let parts = name.split(separator: ".")
        return parts.count >= 4 && parts[0] == "focus" ? String(parts[1]) : nil
    }

    static func endDate(fromName name: String) -> Date? {
        let parts = name.split(separator: ".")
        guard parts.count >= 4, parts[0] == "focus", let seconds = Int(parts[2]) else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(seconds))
    }

    /// 予定ブロックから、自動で集中モードにする時間帯を作る(予定1つにつき1つ。予定の開始〜終了)。
    ///   ・勉強の予定・終わりの時刻がある・まだ終わっていないブロックだけ(生活・食事・睡眠などでは作らない)
    ///   ・チェックが付いていても作る(チェックで集中モードを外せないように)
    ///   ・学校の授業の時間は除く(重なったら、授業の前とあとに分ける)。本人がアプリで足した授業では除かない
    ///   ・アプリで直した・消した予定は、直す前の内容(originals)で作る
    ///   ・Claude が入れた勉強の予定に、Claude が入れた生活などの予定が重なったら、その時間は除く。
    ///     (本人が足した勉強の予定からは、授業の時間だけを除く)
    ///   ・15分未満の予定は、すぐ前が勉強の予定で埋まっているときだけ、始まりを前に広げて15分にする
    ///     (生活や授業の時間に食いこむときは作らない)
    ///   ・近いものから maxBlockWindows 個まで
    static func blockWindows(
        items: [PlanItem],
        originals: [FocusOriginal] = [],
        now: Date,
        calendar: Calendar = DayKey.gregorian()
    ) -> [Window] {
        // 食事・睡眠・移動などの生活の予定では、集中モードにしない
        let planned = focusItems(items, originals: originals)
        let classes = classTimes(items: items, originals: originals, calendar: calendar)
        // Claude が入れた、勉強ではない予定(授業もふくむ)
        let breaks = planned.filter { item in
            item.source == "claude" && !StudyKind.usesFocus(subject: item.subject, title: item.title)
        }.compactMap { time(of: $0, calendar: calendar) }
        let blocks: [(item: PlanItem, start: Date, end: Date)] = planned.flatMap { item in
            guard StudyKind.usesFocus(subject: item.subject, title: item.title),
                  let time = time(of: item, calendar: calendar)
            else { return [(item: PlanItem, start: Date, end: Date)]() }
            let free = item.source == "claude" ? breaks : classes
            return removing(free, from: time).map { (item: item, start: $0.start, end: $0.end) }
        }
        let spans = blocks.map { (start: $0.start, end: $0.end) }
        let windows: [Window] = blocks.compactMap { block in
            guard block.end > now else { return nil }
            var start = block.start
            if block.end.timeIntervalSince(start) < minimumSeconds {
                start = block.end.addingTimeInterval(-minimumSeconds)
                guard isCovered(from: start, to: block.start, by: spans) else { return nil }
            }
            // 開始時刻も名前に入れる(予定の開始だけを直したときも、登録しなおされるように)
            let id = "\(idPrefix(block.item.id))-\(Int(block.start.timeIntervalSince1970))"
            return Window(name: name(kind: "block", end: block.end, id: id), start: start, end: block.end)
        }
        return Array(windows.sorted { $0.start < $1.start }.prefix(maxBlockWindows))
    }

    /// 集中モードの時間を決めるのに使う予定。アプリで直した・消した予定は、直す前の内容に戻す
    static func focusItems(_ items: [PlanItem], originals: [FocusOriginal]) -> [PlanItem] {
        let editedIds = Set(originals.map(\.id))
        return items.filter { !editedIds.contains($0.id) } + originals.map(\.item)
    }

    /// 直す前の内容の一覧を新しくする。
    /// known(前に見たときの、Claude が入れた予定)が「アプリで入れた予定」に変わっていたら、ほかの端末で直されたので足す
    static func originals(saved: [FocusOriginal], known: [FocusOriginal], items: [PlanItem], today: String) -> [FocusOriginal] {
        let savedIds = Set(saved.map(\.id))
        let editedIds = Set(items.filter { $0.source != "claude" }.map(\.id))
        let found = known.filter { editedIds.contains($0.id) && !savedIds.contains($0.id) }
        return (saved + found).filter { $0.date >= today }
    }

    /// 時刻の決まった予定の、始まり〜終わり(終わりの時刻が無ければ nil)
    private static func time(of item: PlanItem, calendar: Calendar) -> DateInterval? {
        guard item.isBlock,
              let startMinutes = item.startMinutes, let endMinutes = item.endMinutes,
              let start = DayKey.date(dayKey: item.date, minutes: startMinutes, calendar: calendar),
              let end = DayKey.date(dayKey: item.date, minutes: endMinutes, calendar: calendar),
              end > start
        else { return nil }
        return DateInterval(start: start, end: end)
    }

    /// 学校の授業の時間(始まりの順)。Claude が入れた授業だけ(本人が足した授業で制限を外せないように)
    static func classTimes(
        items: [PlanItem],
        originals: [FocusOriginal] = [],
        calendar: Calendar = DayKey.gregorian()
    ) -> [DateInterval] {
        focusItems(items, originals: originals)
            .filter { $0.source == "claude" && StudyKind.isClassTime(subject: $0.subject, title: $0.title) }
            .compactMap { time(of: $0, calendar: calendar) }
            .sorted { $0.start < $1.start }
    }

    /// time から others(授業など)の時間を除いた残り(始まりの順)
    private static func removing(_ others: [DateInterval], from time: DateInterval) -> [DateInterval] {
        var rest: [DateInterval] = []
        var start = time.start
        for other in others.sorted(by: { $0.start < $1.start }) where other.end > start && other.start < time.end {
            if other.start > start { rest.append(DateInterval(start: start, end: other.start)) }
            start = other.end
        }
        if start < time.end { rest.append(DateInterval(start: start, end: time.end)) }
        return rest
    }

    /// from〜to が、spans(勉強の予定の時間)ですき間なく埋まっているか
    private static func isCovered(from: Date, to: Date, by spans: [(start: Date, end: Date)]) -> Bool {
        var reached = from
        for span in spans.sorted(by: { $0.start < $1.start }) where span.start <= reached && span.end > reached {
            reached = span.end
        }
        return reached >= to
    }

    /// まだ終わっていない自動の時間帯(これから始まるものも)。前の版の形のものは入れない
    static func remainingWindows(_ saved: [Window], now: Date) -> [Window] {
        saved.filter { $0.plannedEnd == nil && kind(fromName: $0.name) == "block" && now < $0.end }
    }

    /// もう始まっている自動の時間帯(まだ終わっていないもの)。前の版の形のものは入れない
    static func startedWindows(_ saved: [Window], now: Date) -> [Window] {
        remainingWindows(saved, now: now).filter { $0.canBegin(at: now) }
    }

    /// 名前に入れる、予定の id のはじめの8文字
    private static func idPrefix(_ id: UUID) -> String { String(id.uuidString.prefix(8)) }

    /// 自動の時間帯の名前が、どの予定から作ったものか(予定の id のはじめの8文字)
    private static func itemPrefix(fromName name: String) -> String? {
        name.split(separator: ".").dropFirst(3).first?.split(separator: "-").first.map(String.init)
    }

    /// 新しく作った時間帯(windows)に、もう始まっている時間帯(saved)のうち、残すものを足す。
    ///   ・本人が変えたとき → 残す(消しても直しても、元の終了時刻まで続ける)
    ///   ・Claude が変えたとき → 残さない(新しい予定に合わせる)
    /// 見分け方(アプリで直すと、必ず source が "app" になり、直す前の内容が originals に残る):
    ///   ・予定が今も Claude のもの、または直す前の内容が残っているもの → windows がもう Claude の予定どおりなので、残さない
    ///   ・本人が足した予定・元がわからない予定 → 残す
    ///   ・予定が一覧に無い → 同じ日に Claude の新しい予定が増えていれば、Claude の入れ直し。増えていなければ本人が消したとみて残す
    /// planIds は、saved を登録したときの Claude の予定の id(わからなければ nil。消えた予定は残す)
    static func keepingStarted(
        _ windows: [Window],
        saved: [Window],
        items: [PlanItem],
        originals: [FocusOriginal],
        planIds: Set<UUID>?,
        now: Date
    ) -> [Window] {
        let editedPrefixes = Set(originals.map { idPrefix($0.id) })
        let sources = Dictionary(items.map { (idPrefix($0.id), $0.source) }, uniquingKeysWith: { first, _ in first })
        let started = startedWindows(saved, now: now).filter { window in
            guard let prefix = itemPrefix(fromName: window.name) else { return true }
            if editedPrefixes.contains(prefix) { return false }
            if let source = sources[prefix] { return source != "claude" }
            guard let planIds else { return true }
            let day = DayKey.today(now: window.start)
            return !items.contains { $0.isBlock && $0.source == "claude" && $0.date == day && !planIds.contains($0.id) }
        }
        let names = Set(started.map(\.name))
        let rest = windows.filter { !names.contains($0.name) }
        return Array((started + rest).prefix(maxBlockWindows)).sorted { $0.start < $1.start }
    }

    /// スクリーンタイムに登録するときの始まり。もう始まっていれば今にする(ただし、終わりまで15分以上になるように)
    static func registrationStart(_ window: Window, now: Date) -> Date {
        max(window.start, registrationStart(end: window.end, now: now))
    }

    /// 今から end までの時間帯を登録するときの始まり(授業がすぐ始まるときなど、15分より短ければ前に広げる)
    static func registrationStart(end: Date, now: Date) -> Date {
        min(now, end.addingTimeInterval(-minimumSeconds))
    }

    /// タイマー中の集中モードの終わりの時刻。
    /// 予定の終了時刻があればそこまで(短すぎれば1時間)、最長3時間。
    /// 学校の授業(classes)が始まる時刻には必ず終える。今が授業中なら nil(かけない)
    static func timerWindowEnd(plannedEnd: Date?, now: Date, classes: [DateInterval] = []) -> Date? {
        guard !classes.contains(where: { $0.start <= now && now < $0.end }) else { return nil }
        var end = now.addingTimeInterval(60 * 60)
        if let plannedEnd, plannedEnd.timeIntervalSince(now) >= minimumSeconds {
            end = plannedEnd
        }
        end = min(end, now.addingTimeInterval(3 * 60 * 60))
        let nextClass = classes.map(\.start).filter { $0 > now }.min()
        return min(end, nextClass ?? end)
    }
}
