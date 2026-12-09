import CoreLocation
import Observation

// 自宅のまわり(半径 100m の円)の「中にいるか・外にいるか」を iPhone に見張ってもらう係。
//
// ・場所をずっと調べ続けるのではなく、iPhone の「範囲の見張り」(CLMonitor)に円を1つ登録するだけです。
//   円を出入りしたときだけ、アプリが(閉じていても)裏で起こされて知らせを受け取ります。
// ・自宅の場所は、この端末の中だけに保存します。サーバー(Supabase)には送りません。
// ・アプリに残るのは「家にいる / いない」だけです。
@MainActor
@Observable
final class HomeMonitor {
    static let shared = HomeMonitor()

    private static let monitorName = "MyStudyHome"
    private static let conditionId = "home"
    /// 円の半径(m)
    static let radius: Double = 100

    private let helper = LocationHelper()
    private var monitor: CLMonitor?
    private var listenTask: Task<Void, Never>?

    private(set) var authorization: CLAuthorizationStatus = .notDetermined
    /// 「正確な位置情報」がオンか(オフだと範囲の見張りが働かない)
    private(set) var isPrecise = true
    private(set) var presence: HomePresence = AlarmPrefs.presence()
    private(set) var home: HomePlace? = HomePlace.load()
    private(set) var problem: String?
    private(set) var isLocating = false

    init() {
        refreshAuthorization()
        helper.onAuthorizationChange = { [weak self] in
            self?.refreshAuthorization()
        }
    }

    /// 「常に許可」になっているか(アプリを閉じていても見張れる)
    var hasAlways: Bool { authorization == .authorizedAlways }

    private func refreshAuthorization() {
        authorization = helper.manager.authorizationStatus
        isPrecise = helper.manager.accuracyAuthorization == .fullAccuracy
        // 「使用中のみ」になったら、続けて「常に」をお願いする
        if authorization == .authorizedWhenInUse && wantsAlways {
            wantsAlways = false
            helper.manager.requestAlwaysAuthorization()
        }
    }

    private var wantsAlways = false

    /// 位置情報の許可を求める(まず「使用中のみ」、そのあと「常に」)
    func requestPermission() {
        switch helper.manager.authorizationStatus {
        case .notDetermined:
            wantsAlways = true
            helper.manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse:
            helper.manager.requestAlwaysAuthorization()
        default:
            break
        }
    }

    /// 今いる場所を自宅にする(1回だけでよい)
    func registerHere() async {
        problem = nil
        if helper.manager.authorizationStatus == .notDetermined {
            requestPermission()
            problem = "位置情報の許可を出してから、もう一度押してください。"
            return
        }
        isLocating = true
        defer { isLocating = false }
        guard let location = await helper.currentLocation() else {
            problem = "今の場所がわかりませんでした。電波のよい所で、もう一度押してください。"
            return
        }
        guard location.accuracy <= 200 else {
            problem = "場所の精度が低すぎます(約 \(Int(location.accuracy))m)。「正確な位置情報」をオンにして、もう一度押してください。"
            return
        }
        let place = HomePlace(latitude: location.latitude, longitude: location.longitude,
                              radius: Self.radius, registeredAt: Date())
        place.save()
        home = place
        // 登録した瞬間は家にいる
        setPresence(.inside)
        // 登録し直す前の時刻のアラームは作らない
        AlarmPrefs.setSince(.leave)
        if let monitor {
            await monitor.remove(Self.conditionId)
        }
        await startIfNeeded()
        await AlarmCoordinator.shared.reschedule()
    }

    /// 自宅の登録を消す
    func forgetHome() async {
        await stop()
        HomePlace.clear()
        home = nil
        setPresence(.unknown)
        await AlarmCoordinator.shared.reschedule()
    }

    /// 見張りを始める(アプリの起動のたびに呼ぶ。閉じていて円の出入りで起こされたときも、ここで知らせを受け取る)
    func startIfNeeded() async {
        guard UserDefaults.standard.bool(forKey: AlarmPrefs.leaveEnabledKey), let home else {
            await stop()
            return
        }
        let monitor: CLMonitor
        if let existing = self.monitor {
            monitor = existing
        } else {
            monitor = await CLMonitor(Self.monitorName)
            self.monitor = monitor
        }
        if !(await monitor.identifiers).contains(Self.conditionId) {
            let center = CLLocationCoordinate2D(latitude: home.latitude, longitude: home.longitude)
            await monitor.add(CLMonitor.CircularGeographicCondition(center: center, radius: home.radius),
                              identifier: Self.conditionId)
        }
        if let record = await monitor.record(for: Self.conditionId) {
            await apply(record.lastEvent.state)
        }
        if listenTask == nil {
            listenTask = Task { [weak self] in
                do {
                    for try await event in await monitor.events where event.identifier == Self.conditionId {
                        await self?.apply(event.state)
                    }
                } catch {
                    // 見張りが止まった(次にアプリを開いたときに、また始める)
                }
                self?.listenTask = nil
            }
        }
    }

    /// 見張りをやめる(TAC のアラームをオフにしたとき)
    func stop() async {
        listenTask?.cancel()
        listenTask = nil
        if let monitor {
            await monitor.remove(Self.conditionId)
        }
    }

    /// 円の中・外が変わったら、アラームを予約し直す(外に出たら、家を出るアラームはすぐ消える)
    private func apply(_ state: CLMonitor.Event.State) async {
        let next: HomePresence
        switch state {
        case .satisfied: next = .inside
        case .unsatisfied: next = .outside
        default: return   // わからないときは、前の状態のまま
        }
        guard next != presence else { return }
        setPresence(next)
        await AlarmCoordinator.shared.reschedule()
    }

    private func setPresence(_ value: HomePresence) {
        presence = value
        AlarmPrefs.setPresence(value)
    }
}

/// 位置情報の許可と「今の場所を1回だけ調べる」を受け持つ係(iPhone の仕組みの決まった書き方)
final class LocationHelper: NSObject, CLLocationManagerDelegate {
    struct Spot: Sendable {
        var latitude: Double
        var longitude: Double
        var accuracy: Double
    }

    let manager = CLLocationManager()
    var onAuthorizationChange: (@MainActor () -> Void)?
    private var continuation: CheckedContinuation<Spot?, Never>?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
    }

    /// 今の場所を1回だけ調べる
    @MainActor
    func currentLocation() async -> Spot? {
        guard continuation == nil else { return nil }
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
            manager.requestLocation()
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let callback = onAuthorizationChange
        Task { @MainActor in callback?() }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let spot = locations.last.map {
            Spot(latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude, accuracy: $0.horizontalAccuracy)
        }
        Task { @MainActor in self.finish(spot) }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in self.finish(nil) }
    }

    @MainActor
    private func finish(_ spot: Spot?) {
        continuation?.resume(returning: spot)
        continuation = nil
    }
}
