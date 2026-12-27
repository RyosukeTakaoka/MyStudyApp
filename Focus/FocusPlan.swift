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
// 学校の授業の時間には、block も timer もかけません(12/27 本人の希望)。
// 勉強の予定やタイマーが授業と重なったら、授業の始まりで終わり、授業のあとに残りがあればまたかかります。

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
    ///   ・学校の授業の時間は除く(重なったら、授業の前とあとに分ける)
    ///   ・15分未満の予定は、すぐ前が勉強の予定で埋まっているときだけ、始まりを前に広げて15分にする
    ///     (生活や授業の時間に食いこむときは作らない)
    ///   ・近いものから maxBlockWindows 個まで
    static func blockWindows(
        items: [PlanItem],
        now: Date,
        calendar: Calendar = DayKey.gregorian()
    ) -> [Window] {
        // 食事・睡眠・移動などの生活の予定では、集中モードにしない
        let classes = classTimes(items: items, calendar: calendar)
        let blocks: [(item: PlanItem, start: Date, end: Date)] = items.flatMap { item in
            guard StudyKind.usesFocus(subject: item.subject, title: item.title),
                  let time = time(of: item, calendar: calendar)
            else { return [(item: PlanItem, start: Date, end: Date)]() }
            return removing(classes, from: time).map { (item: item, start: $0.start, end: $0.end) }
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
            let id = "\(block.item.id.uuidString.prefix(8))-\(Int(block.start.timeIntervalSince1970))"
            return Window(name: name(kind: "block", end: block.end, id: id), start: start, end: block.end)
        }
        return Array(windows.sorted { $0.start < $1.start }.prefix(maxBlockWindows))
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

    /// 学校の授業の時間(始まりの順)
    static func classTimes(items: [PlanItem], calendar: Calendar = DayKey.gregorian()) -> [DateInterval] {
        items.filter { StudyKind.isClassTime(subject: $0.subject, title: $0.title) }
            .compactMap { time(of: $0, calendar: calendar) }
            .sorted { $0.start < $1.start }
    }

    /// time から授業の時間を除いた残り(始まりの順)
    private static func removing(_ classes: [DateInterval], from time: DateInterval) -> [DateInterval] {
        var rest: [DateInterval] = []
        var start = time.start
        for lesson in classes.sorted(by: { $0.start < $1.start }) where lesson.end > start && lesson.start < time.end {
            if lesson.start > start { rest.append(DateInterval(start: start, end: lesson.start)) }
            start = lesson.end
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

    /// もう始まっている自動の時間帯(まだ終わっていないもの)。前の版の形のものは入れない
    static func startedWindows(_ saved: [Window], now: Date) -> [Window] {
        saved.filter { $0.plannedEnd == nil && kind(fromName: $0.name) == "block" && $0.canBegin(at: now) }
    }

    /// 新しく作った時間帯に、もう始まっている時間帯を足す。
    /// 始まったあとに予定を消したり、時刻や科目を変えたりしても、元の終了時刻までは続けるため
    static func keepingStarted(_ windows: [Window], saved: [Window], now: Date) -> [Window] {
        let started = startedWindows(saved, now: now)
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
