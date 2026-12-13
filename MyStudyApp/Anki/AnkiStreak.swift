import Foundation

// Anki の勉強画面を「続けて」開いている時間(連続記録)の計算。画面の部品から分けて、テストできるようにしている。
//
// ・勉強画面を開いたら数え始める
// ・ほかの画面へ移った・アプリを閉じた・3 分以上なにも操作しなかった で、ゼロに戻る
//   (3 分さわらなかったときは、最後にさわった時刻までを 1 回の記録にする)
// ・いちばん長かった記録(自己ベスト)と、今日のベストを iPhone に残す
// ・30 秒を超えたら円グラフに入る(AnkiTimeRecorder が 30 秒未満を残さないのと同じ線)。
//   そのあとは 5 分・10 分… の節目ごとに知らせる
struct AnkiStreak: Equatable {
    /// これだけ操作がなければ、ゼロに戻す
    static let idleLimit: TimeInterval = 180
    /// これを超えると円グラフに入る
    static let graphSeconds: TimeInterval = 30   // AnkiTimeRecorder.minimumSeconds と同じ
    /// 知らせる節目(秒)
    static let milestones: [TimeInterval] = [30, 5 * 60, 10 * 60, 15 * 60, 20 * 60, 30 * 60, 45 * 60,
                                              60 * 60, 90 * 60, 120 * 60, 180 * 60]

    /// 数えている途中で起きたこと(画面で、ふるえ・表示を出すのに使う)
    enum Event: Equatable {
        /// 30 秒を超えて、円グラフに入った
        case enteredGraph
        /// 節目(秒)を超えた
        case milestone(TimeInterval)
        /// 自己ベストを超えた
        case newBest
        /// 今日のベストを超えた(自己ベストはまだ)
        case newTodayBest
        /// 3 分さわらなかったので、ゼロに戻った(そのときの長さ)
        case idleReset(TimeInterval)
    }

    private(set) var startedAt: Date?
    private(set) var lastActivityAt: Date?
    /// 自己ベスト(秒)
    private(set) var bestSeconds: TimeInterval = 0
    /// 今日のベスト(秒)と、その日付
    private(set) var todayBestSeconds: TimeInterval = 0
    private(set) var todayKey: String = ""
    /// 今回の記録を始めたときのベスト(これを超えたら「更新中」)
    private(set) var bestAtStart: TimeInterval = 0
    private(set) var todayBestAtStart: TimeInterval = 0
    /// 前に数えたときの長さ(節目を超えた瞬間を見つけるため)
    private var lastSeconds: TimeInterval = 0

    var isRunning: Bool { startedAt != nil }

    /// 今の連続時間(秒)
    func seconds(at now: Date) -> TimeInterval {
        guard let startedAt else { return 0 }
        return max(0, now.timeIntervalSince(startedAt))
    }

    /// 自己ベストを更新中か(初めての記録は「更新」と呼ばない)
    func isBeatingBest(at now: Date) -> Bool {
        bestAtStart > 0 && seconds(at: now) > bestAtStart
    }

    /// 今日のベストを更新中か
    func isBeatingTodayBest(at now: Date) -> Bool {
        todayBestAtStart > 0 && seconds(at: now) > todayBestAtStart
    }

    /// 次の節目(すべて超えていたら nil)
    func nextMilestone(at now: Date) -> TimeInterval? {
        let s = seconds(at: now)
        return Self.milestones.first { $0 > s }
    }

    /// あと何秒で円グラフに入るか(もう入っていれば 0)
    func secondsUntilGraph(at now: Date) -> TimeInterval {
        max(0, Self.graphSeconds - seconds(at: now))
    }

    /// あと何分操作しないとゼロに戻るか(秒)。数えていなければ nil
    func secondsUntilIdleReset(at now: Date) -> TimeInterval? {
        guard let lastActivityAt, startedAt != nil else { return nil }
        return max(0, Self.idleLimit - now.timeIntervalSince(lastActivityAt))
    }

    // MARK: - 動き

    /// 画面を開いた・さわった・答えた。数えていなければ、ここから数え始める
    @discardableResult
    mutating func activity(at now: Date) -> [Event] {
        var events = tick(at: now)
        if startedAt == nil {
            begin(at: now)
            events = events.filter { if case .idleReset = $0 { return true } else { return false } }
        }
        lastActivityAt = now
        return events
    }

    /// 1 秒ごとに呼ぶ。3 分さわっていなければゼロに戻し、節目・ベスト更新を知らせる
    @discardableResult
    mutating func tick(at now: Date) -> [Event] {
        guard let startedAt, let lastActivityAt else { return [] }
        rollDay(at: now)
        if now.timeIntervalSince(lastActivityAt) >= Self.idleLimit {
            // 最後にさわったときまでを 1 回の記録にする
            let length = max(0, lastActivityAt.timeIntervalSince(startedAt))
            finish(length: length)
            return [.idleReset(length)]
        }
        let current = seconds(at: now)
        var events: [Event] = []
        for mark in Self.milestones where lastSeconds < mark && current >= mark {
            events.append(mark == Self.graphSeconds ? .enteredGraph : .milestone(mark))
        }
        if bestAtStart > 0, lastSeconds <= bestAtStart, current > bestAtStart {
            events.append(.newBest)
        } else if todayBestAtStart > 0, lastSeconds <= todayBestAtStart, current > todayBestAtStart,
                  !(bestAtStart > 0 && current > bestAtStart) {
            events.append(.newTodayBest)
        }
        lastSeconds = current
        bestSeconds = max(bestSeconds, current)
        todayBestSeconds = max(todayBestSeconds, current)
        return events
    }

    /// ほかの画面へ移った・アプリを閉じた。今の長さを記録して、ゼロに戻す
    mutating func stop(at now: Date) {
        guard startedAt != nil else { return }
        // 3 分さわっていなかったなら、最後にさわったときまで
        let end: Date
        if let lastActivityAt, now.timeIntervalSince(lastActivityAt) >= Self.idleLimit {
            end = lastActivityAt
        } else {
            end = now
        }
        rollDay(at: now)
        finish(length: seconds(at: end))
    }

    private mutating func begin(at now: Date) {
        rollDay(at: now)
        startedAt = now
        lastActivityAt = now
        lastSeconds = 0
        bestAtStart = bestSeconds
        todayBestAtStart = todayBestSeconds
    }

    private mutating func finish(length: TimeInterval) {
        bestSeconds = max(bestSeconds, length)
        todayBestSeconds = max(todayBestSeconds, length)
        startedAt = nil
        lastActivityAt = nil
        lastSeconds = 0
    }

    /// 日付が変わったら、今日のベストを 0 に戻す
    private mutating func rollDay(at now: Date) {
        let key = DayKey.today(now: now)
        if key != todayKey {
            todayKey = key
            todayBestSeconds = 0
            todayBestAtStart = 0
        }
    }

    // MARK: - iPhone に残す

    private static let bestKey = "anki.streak.best"
    private static let todayBestKey = "anki.streak.todayBest"
    private static let todayKeyKey = "anki.streak.todayKey"

    static func load(defaults: UserDefaults = .standard, now: Date = Date()) -> AnkiStreak {
        var streak = AnkiStreak()
        streak.bestSeconds = defaults.double(forKey: bestKey)
        let savedDay = defaults.string(forKey: todayKeyKey) ?? ""
        if savedDay == DayKey.today(now: now) {
            streak.todayKey = savedDay
            streak.todayBestSeconds = defaults.double(forKey: todayBestKey)
        } else {
            streak.todayKey = DayKey.today(now: now)
        }
        return streak
    }

    func save(defaults: UserDefaults = .standard) {
        defaults.set(bestSeconds, forKey: Self.bestKey)
        defaults.set(todayBestSeconds, forKey: Self.todayBestKey)
        defaults.set(todayKey, forKey: Self.todayKeyKey)
    }

    // MARK: - 表示

    /// 秒 → "12:34" / "1:02:03"
    static func clock(_ seconds: TimeInterval) -> String {
        let s = Int(seconds)
        if s >= 3600 { return String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60) }
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    /// 節目の秒 → "10分" / "1時間" / "1時間30分"
    static func milestoneText(_ seconds: TimeInterval) -> String {
        let m = Int(seconds) / 60
        if m == 0 { return "\(Int(seconds))秒" }
        if m < 60 { return "\(m)分" }
        return m % 60 == 0 ? "\(m / 60)時間" : "\(m / 60)時間\(m % 60)分"
    }

    /// 長さに応じた段階(0〜4)。色と炎の大きさに使う
    static func level(_ seconds: TimeInterval) -> Int {
        switch seconds {
        case ..<graphSeconds: 0
        case ..<(10 * 60): 1
        case ..<(30 * 60): 2
        case ..<(60 * 60): 3
        default: 4
        }
    }
}
