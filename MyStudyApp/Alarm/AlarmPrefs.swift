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
            snoozedUntil: snoozed(defaults)
        )
    }

    /// 「止める」を押した回と、次に鳴らす時刻
    static func snoozed(_ defaults: UserDefaults = .standard) -> [String: Date] {
        let raw = defaults.dictionary(forKey: snoozedKey) as? [String: Double] ?? [:]
        return raw.mapValues { Date(timeIntervalSince1970: $0) }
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

    /// パスワードで止めた回を覚える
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
        let snoozed = defaults.dictionary(forKey: snoozedKey) as? [String: Double] ?? [:]
        let keptKeys = AlarmPlanner.pruneDismissed(Set(snoozed.keys), today: today)
        if keptKeys.count != snoozed.count {
            defaults.set(snoozed.filter { keptKeys.contains($0.key) }, forKey: snoozedKey)
        }
    }

    private static func date(_ defaults: UserDefaults, _ key: String) -> Date? {
        guard defaults.object(forKey: key) != nil else { return nil }
        return Date(timeIntervalSince1970: defaults.double(forKey: key))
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
