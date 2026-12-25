import Foundation
import CryptoKit

// アラームの設定・パスワード・自宅の場所を、この端末の中だけに保存する係。
// (どれもサーバー〔Supabase〕には送りません。端末ごとの設定です)

enum AlarmPrefs {
    static let wakeEnabledKey = "alarm.wake.enabled"
    static let wakeSinceKey = "alarm.wake.since"
    static let fallbackOnKey = "alarm.wake.fallbackOn"
    static let fallbackMinutesKey = "alarm.wake.fallbackMinutes"
    static let leaveEnabledKey = "alarm.leave.enabled"
    static let leaveSinceKey = "alarm.leave.since"
    static let presenceKey = "alarm.home.presence"
    static let dismissedKey = "alarm.dismissed"
    static let snoozedKey = "alarm.snoozedUntil"
    static let quietKey = "alarm.quietUntil"
    static let outsideSinceKey = "alarm.home.outsideSince"
    /// 出発ロック(家を出るまでスマホを使えなくする)
    static let lockEnabledKey = "alarm.leaveLock.enabled"
    static let lockSinceKey = "alarm.leaveLock.since"

    /// 計算に使う設定をまとめて読む
    static func snapshot(_ defaults: UserDefaults = .standard) -> AlarmPlanSettings {
        AlarmPlanSettings(
            wakeEnabled: defaults.bool(forKey: wakeEnabledKey),
            wakeSince: date(defaults, wakeSinceKey),
            fallbackWakeMinutes: defaults.bool(forKey: fallbackOnKey)
                ? (defaults.object(forKey: fallbackMinutesKey) as? Int ?? 6 * 60 + 30) : nil,
            leaveEnabled: defaults.bool(forKey: leaveEnabledKey),
            leaveSince: date(defaults, leaveSinceKey),
            presence: presence(defaults),
            dismissed: Set(defaults.stringArray(forKey: dismissedKey) ?? []),
            snoozedUntil: dates(defaults, snoozedKey),
            quietUntil: dates(defaults, quietKey),
            lockEnabled: defaults.bool(forKey: lockEnabledKey),
            lockSince: date(defaults, lockSinceKey)
        )
    }

    /// 回の名前と時刻の表を読む(スヌーズ・パスワードで10分止めた)
    private static func dates(_ defaults: UserDefaults, _ key: String) -> [String: Date] {
        let raw = defaults.dictionary(forKey: key) as? [String: Double] ?? [:]
        return raw.mapValues { Date(timeIntervalSince1970: $0) }
    }

    /// 家を出る: パスワードで止めた。date までは鳴らさず、パスワードの画面も出さない(そのあと家にいれば、また鳴る)
    static func pauseLeave(_ sessionId: String, until date: Date, _ defaults: UserDefaults = .standard) {
        setSnoozed(sessionId, until: date, defaults)
        var raw = defaults.dictionary(forKey: quietKey) as? [String: Double] ?? [:]
        raw[sessionId] = date.timeIntervalSince1970
        defaults.set(raw, forKey: quietKey)
    }

    /// 家の外に出た時刻(家にいる・わからないときは nil)
    static func outsideSince(_ defaults: UserDefaults = .standard) -> Date? { date(defaults, outsideSinceKey) }

    static func setOutsideSince(_ date: Date?, _ defaults: UserDefaults = .standard) {
        if let date {
            defaults.set(date.timeIntervalSince1970, forKey: outsideSinceKey)
        } else {
            defaults.removeObject(forKey: outsideSinceKey)
        }
    }

    static func setLockSince(_ date: Date = Date(), _ defaults: UserDefaults = .standard) {
        defaults.set(date.timeIntervalSince1970, forKey: lockSinceKey)
    }

    /// 「止める」を押した回の、次に鳴らす時刻を覚える(スヌーズ)
    static func setSnoozed(_ sessionId: String, until date: Date, _ defaults: UserDefaults = .standard) {
        var raw = defaults.dictionary(forKey: snoozedKey) as? [String: Double] ?? [:]
        raw[sessionId] = date.timeIntervalSince1970
        defaults.set(raw, forKey: snoozedKey)
    }

    static func setSince(_ kind: AlarmKind, _ date: Date = Date(), _ defaults: UserDefaults = .standard) {
        defaults.set(date.timeIntervalSince1970, forKey: kind == .wake ? wakeSinceKey : leaveSinceKey)
    }

    static func presence(_ defaults: UserDefaults = .standard) -> HomePresence {
        defaults.string(forKey: presenceKey).flatMap(HomePresence.init(rawValue:)) ?? .unknown
    }

    static func setPresence(_ presence: HomePresence, _ defaults: UserDefaults = .standard) {
        defaults.set(presence.rawValue, forKey: presenceKey)
    }

    /// もう鳴らさない回を覚える(朝はパスワードで止めた回。家を出るは「今日は出かけない」・もう出かけた回)
    static func addDismissed(_ sessionId: String, _ defaults: UserDefaults = .standard) {
        var list = Set(defaults.stringArray(forKey: dismissedKey) ?? [])
        list.insert(sessionId)
        defaults.set(Array(list).sorted(), forKey: dismissedKey)
    }

    /// 古い「止めた回」の記録を捨てる
    static func pruneDismissed(today: String, _ defaults: UserDefaults = .standard) {
        let list = Set(defaults.stringArray(forKey: dismissedKey) ?? [])
        let kept = AlarmPlanner.pruneDismissed(list, today: today)
        if kept != list { defaults.set(Array(kept).sorted(), forKey: dismissedKey) }
        for key in [snoozedKey, quietKey] {
            let raw = defaults.dictionary(forKey: key) as? [String: Double] ?? [:]
            let keptKeys = AlarmPlanner.pruneDismissed(Set(raw.keys), today: today)
            if keptKeys.count != raw.count {
                defaults.set(raw.filter { keptKeys.contains($0.key) }, forKey: key)
            }
        }
    }

    private static func date(_ defaults: UserDefaults, _ key: String) -> Date? {
        guard defaults.object(forKey: key) != nil else { return nil }
        return Date(timeIntervalSince1970: defaults.double(forKey: key))
    }
}

/// アラームの記録(何時に予約した・スヌーズを押した・止めた)。うまく鳴らなかったときに、あとで調べるため。
/// この端末の中だけに、新しい 120 行まで残す(サーバーには送らない)
enum AlarmLog {
    private static let key = "alarm.log"
    private static let lastPlanKey = "alarm.log.lastPlan"
    static let limit = 120

    /// 新しい順の記録
    static func entries(_ defaults: UserDefaults = .standard) -> [String] {
        (defaults.stringArray(forKey: key) ?? []).reversed()
    }

    static func add(_ text: String, now: Date = Date(), _ defaults: UserDefaults = .standard) {
        var list = defaults.stringArray(forKey: key) ?? []
        list.append("\(stamp(now)) \(text)")
        if list.count > limit { list.removeFirst(list.count - limit) }
        defaults.set(list, forKey: key)
    }

    static func clear(_ defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key)
        defaults.removeObject(forKey: lastPlanKey)
    }

    /// 予約の中身が前と変わったときだけ書く(アプリを開くたびに同じ行が増えないように)
    static func notePlan(_ planned: [PlannedAlarm], now: Date, _ defaults: UserDefaults = .standard) {
        let summary = planned.isEmpty
            ? "予約なし"
            : "予約: " + planned.sorted { $0.fire < $1.fire }
                .map { "\(kindText($0.kind)) \(DayKey.shortText($0.day)) \(clock($0.fire))" }
                .joined(separator: "、")
        guard defaults.string(forKey: lastPlanKey) != summary else { return }
        defaults.set(summary, forKey: lastPlanKey)
        add(summary, now: now, defaults)
    }

    static func kindText(_ kind: AlarmKind) -> String { kind == .wake ? "起きる" : "家を出る" }

    /// "6:32:10"
    static func clock(_ date: Date, calendar: Calendar = DayKey.gregorian()) -> String {
        let c = calendar.dateComponents([.hour, .minute, .second], from: date)
        return String(format: "%d:%02d:%02d", c.hour ?? 0, c.minute ?? 0, c.second ?? 0)
    }

    /// "12/18 6:32:10"
    private static func stamp(_ date: Date, calendar: Calendar = DayKey.gregorian()) -> String {
        let c = calendar.dateComponents([.month, .day], from: date)
        return "\(c.month ?? 0)/\(c.day ?? 0) \(clock(date, calendar: calendar))"
    }
}

/// 自宅の場所(半径 100m の円の中心)。この端末の中だけに保存する
struct HomePlace: Codable, Equatable {
    var latitude: Double
    var longitude: Double
    var radius: Double
    var registeredAt: Date

    private static let key = "alarm.home.place"

    static func load(_ defaults: UserDefaults = .standard) -> HomePlace? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(HomePlace.self, from: $0) }
    }

    func save(_ defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }

    static func clear(_ defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key)
    }
}

/// アラームを止めるパスワード。そのままは保存せず、「ハッシュ」(元に戻せない形)にして保存する
enum AlarmPassword {
    private static let hashKey = "alarm.password.hash"
    private static let saltKey = "alarm.password.salt"
    static let minimumLength = 4

    static var isSet: Bool { UserDefaults.standard.string(forKey: hashKey) != nil }

    static func set(_ password: String) {
        let salt = Data((0..<16).map { _ in UInt8.random(in: 0...255) })
        UserDefaults.standard.set(salt.base64EncodedString(), forKey: saltKey)
        UserDefaults.standard.set(hash(password, salt: salt), forKey: hashKey)
    }

    static func verify(_ password: String) -> Bool {
        guard let saved = UserDefaults.standard.string(forKey: hashKey),
              let saltText = UserDefaults.standard.string(forKey: saltKey),
              let salt = Data(base64Encoded: saltText) else { return false }
        return hash(password, salt: salt) == saved
    }

    private static func hash(_ password: String, salt: Data) -> String {
        SHA256.hash(data: salt + Data(password.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
