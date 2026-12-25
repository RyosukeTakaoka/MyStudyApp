import Foundation

// 「家を出る時刻を過ぎたら、家を出るまでスマホを使えなくする」(出発ロック)の決まりと、保存場所。
//
// 集中モード(勉強の時間の制限)とは別の制限です。集中モードがオフでも動きます。
//   ・かかる: 家を出る時刻(予定の「家→TAC」「家→学校」)になったとき、家の円の中にいれば
//   ・外れる: 家の円の外に出たとき / 「今日は出かけない」を選んだとき / 始まりから 4 時間たったとき
//   ・家にいるかわからないときは、かけない
// 時間が来たことは監視の拡張機能が受け取るので、アプリを閉じていてもかかります。
// iPhone の機能には触らないファイルなので、計算だけを確かめられます。

/// 出発ロックの時間帯1つ
struct LeaveLockWindow: Codable, Equatable, Identifiable, Sendable {
    /// 家を出るアラームの回と同じ名前("leave|0825|2026-12-26")。出発時刻を変えると、別の回になる
    var id: String
    /// 家を出る時刻
    var start: Date
    /// 遅くともこの時刻には外れる
    var end: Date

    /// 監視に登録する名前: "leave.<始まり(秒)>.<終わり(秒)>"
    var activityName: String {
        "\(LeaveLock.activityPrefix)\(Int(start.timeIntervalSince1970)).\(Int(end.timeIntervalSince1970))"
    }
}

/// 出発ロックの今の状態。アプリが書き、監視の拡張機能も読む(App Group)
struct LeaveLockState: Codable, Equatable, Sendable {
    /// 使える状態か(使ってよいアプリを選んである)。設定がオフなら、時間帯(windows)が空になる
    var isOn = false
    /// 家の円の中にいるとわかっているか(わからない・外 = false)
    var isHome = false
    /// 今日・明日の時間帯(「今日は出かけない」にした回・出かけた回は入っていない)
    var windows: [LeaveLockWindow] = []

    /// 今かけるべき時間帯(なければ nil)
    func activeWindow(at now: Date) -> LeaveLockWindow? {
        guard isOn, isHome else { return nil }
        return windows.first { $0.start <= now && now < $0.end }
    }
}

enum LeaveLock {
    static let activityPrefix = "leave."
    /// いちばん長くかけておく時間。場所がわからなくなっても、アプリが開けなくなっても、ここで必ず外れる
    static let maxDuration: TimeInterval = 4 * 60 * 60

    static func isLeaveActivity(_ name: String) -> Bool { name.hasPrefix(activityPrefix) }

    /// 名前から、始まりの時刻を読む
    static func startDate(fromName name: String) -> Date? {
        let parts = name.split(separator: ".")
        guard parts.count == 3, parts[0] == "leave", let seconds = Int(parts[1]) else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(seconds))
    }
}

/// LeaveLockState の保存場所(App Group の UserDefaults)
enum LeaveLockStore {
    private static let key = "leaveLock.state"

    static func load(_ defaults: UserDefaults) -> LeaveLockState {
        guard let data = defaults.data(forKey: key),
              let state = try? JSONDecoder().decode(LeaveLockState.self, from: data)
        else { return LeaveLockState() }
        return state
    }

    static func save(_ state: LeaveLockState, _ defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(state) {
            defaults.set(data, forKey: key)
        }
    }
}
