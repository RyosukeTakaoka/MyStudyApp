import CoreLocation
import Observation

// 自宅のまわり(半径 100m の円)の「中にいるか・外にいるか」を iPhone に見張ってもらう係。
//
// ・場所をずっと調べ続けるのではなく、iPhone の「範囲の見張り」(CLMonitor)に円を1つ登録するだけです。
//   円を出入りしたときだけ、アプリが(閉じていても)裏で起こされて知らせを受け取ります。
// ・自宅の場所は、この端末の中だけに保存します。サーバー(Supabase)には送りません。
// ・アプリに残るのは「家にいる / いない」だけです。
// ・位置情報の係(iOS の中の別のプログラム)への頼みごとは、返事が来るまで待つものがあります。
//   iPhone の電源を入れた直後などは 10 秒以上かかることがあり、画面の係(メインのスレッド)で待つと、
//   iOS に「固まっている」と見なされてアプリを終わらされます(0x8BADF00D。2026-12-22 に起動の途中で起きた)。
//   そのため、起動のときは許可を調べる部品(CLLocationManager)を作らず、使うときに裏で係の返事を待ってから作ります。
@MainActor
@Observable
final class HomeMonitor {
    static let shared = HomeMonitor()

    private static let monitorName = "MyStudyHome"
    private static let conditionId = "home"
    /// 円の半径(m)
    static let radius: Double = 100

    /// 許可と「今の場所」を受け持つ係。prepare() で作る(起動のときは作らない)
    @ObservationIgnored private var helper: LocationHelper?
    private var monitor: CLMonitor?
    /// 見張りを作っている途中の仕事(起動と設定画面が重なっても、1つしか作らないため)
    @ObservationIgnored private var monitorTask: Task<CLMonitor, Never>?
    private var listenTask: Task<Void, Never>?

    /// 許可を調べ終わったか(調べ終わるまで、画面に「許可してください」を出さない)
    private(set) var isReady = false
    private(set) var authorization: CLAuthorizationStatus = .notDetermined
    /// 「正確な位置情報」がオンか(オフだと範囲の見張りが働かない)
    private(set) var isPrecise = true
    private(set) var presence: HomePresence = AlarmPrefs.presence()
    private(set) var home: HomePlace? = HomePlace.load()
    private(set) var problem: String?
    private(set) var isLocating = false

    /// 許可を調べる部品を用意する(アラームの設定画面を開いたとき・許可を求めるときに呼ぶ)
    @discardableResult
    func prepare() async -> LocationHelper {
        if let helper { return helper }
        // 位置情報の係が返事をするまで、裏で待つ(画面は固まらない)。返事が来たあとなら、すぐ作れる
        await Task.detached(priority: .userInitiated) {
            _ = CLLocationManager().authorizationStatus
        }.value
        // 待っているあいだに、ほかで作られていたらそれを使う
        if let helper { return helper }
        let made = LocationHelper()
        helper = made
        made.onAuthorizationChange = { [weak self] in
            self?.refreshAuthorization()
        }
        refreshAuthorization()
        isReady = true
        return made
    }

    /// 「常に許可」になっているか(アプリを閉じていても見張れる)
    var hasAlways: Bool { authorization == .authorizedAlways }

    private func refreshAuthorization() {
        guard let helper else { return }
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
    func requestPermission() async {
        let helper = await prepare()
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
        isLocating = true
        defer { isLocating = false }
        let helper = await prepare()
        if helper.manager.authorizationStatus == .notDetermined {
            await requestPermission()
            problem = "位置情報の許可を出してから、もう一度押してください。"
            return
        }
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
            // これも係の返事を待つので、裏で作る。
            // 同じ名前の見張りは同時に1つしか作れないので、作っている途中なら、それができるのを待つ
            let name = Self.monitorName
            let making = monitorTask ?? Task.detached { await CLMonitor(name) }
            monitorTask = making
            monitor = await making.value
            self.monitor = monitor
        }
        if !(await monitor.identifiers).contains(Self.conditionId) {
            let center = CLLocationCoordinate2D(latitude: home.latitude, longitude: home.longitude)
            await monitor.add(CLMonitor.CircularGeographicCondition(center: center, radius: home.radius),
                              identifier: Self.conditionId)
        }
        if let record = await monitor.record(for: Self.conditionId) {
            await apply(record.lastEvent.state, at: record.lastEvent.date)
        }
        if listenTask == nil {
            listenTask = Task { [weak self] in
                do {
                    for try await event in await monitor.events where event.identifier == Self.conditionId {
                        await self?.apply(event.state, at: event.date)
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
    private func apply(_ state: CLMonitor.Event.State, at date: Date) async {
        let next: HomePresence
        switch state {
        case .satisfied: next = .inside
        case .unsatisfied: next = .outside
        default: return   // わからないときは、前の状態のまま
        }
        guard next != presence else { return }
        if next == .inside, let since = AlarmPrefs.outsideSince() {
            // 「外にいる」とわかったあとに、それより前の「中にいる」の記録を読んだときは使わない
            // (アプリを完全に終わらせていて、家を出た知らせが届かなかったとき)
            guard date > since else { return }
            // 5分以上出かけて帰ってきた: 今日の出発はもう済んだので、アラームも出発ロックも、もうかけない
            if date.timeIntervalSince(since) >= Self.realTrip { AlarmCoordinator.shared.returnedHome(now: date) }
        }
        setPresence(next, at: date)
        await AlarmCoordinator.shared.reschedule()
    }

    /// これより長く外にいたら「出かけた」とみなす(短いときは、忘れ物で戻ったか、場所のずれ)
    private static let realTrip: TimeInterval = 5 * 60

    private func setPresence(_ value: HomePresence, at date: Date = Date()) {
        presence = value
        AlarmPrefs.setPresence(value)
        AlarmPrefs.setOutsideSince(value == .outside ? date : nil)
    }

    enum OutsideCheck { case outside, inside, unknown }

    /// 今の場所を1回だけ調べて、家の円の外にいるか確かめる。外なら、アラームも出発ロックも外れる。
    /// (家を出た知らせは、数分遅れたり、アプリを完全に終わらせていると届かなかったりするため)
    func checkIfOutside() async -> OutsideCheck {
        guard let home else { return .unknown }
        if presence == .outside { return .outside }
        guard !isLocating else { return .unknown }
        isLocating = true
        defer { isLocating = false }
        let helper = await prepare()
        guard let spot = await helper.currentLocation(), spot.accuracy >= 0, spot.accuracy <= 200 else { return .unknown }
        let distance = CLLocation(latitude: spot.latitude, longitude: spot.longitude)
            .distance(from: CLLocation(latitude: home.latitude, longitude: home.longitude))
        // 場所には誤差があるので、誤差の分を足しても円の外のときだけ「外」とする
        guard distance > home.radius + spot.accuracy else { return .inside }
        AlarmLog.add("場所を確かめた: 家の外")
        setPresence(.outside)
        await AlarmCoordinator.shared.reschedule()
        return .outside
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
