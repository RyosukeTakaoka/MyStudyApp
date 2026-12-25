import DeviceActivity
import Foundation

// 集中モードの時間になったら iPhone が起こしてくれる「監視用の拡張機能」。
// アプリを閉じていても、予定の時間に制限をかけ、終わりの時刻に外します。
class FocusMonitorExtension: DeviceActivityMonitor {
    /// 時間帯が始まったとき
    override func intervalDidStart(for activity: DeviceActivityName) {
        super.intervalDidStart(for: activity)
        // 1日の使用上限の、新しい日の始まり(その日に初めて iPhone を使ったとき。0時ちょうどとは限らない)。
        // 翌日から効く変更を入れかえ、前の日に止めたものを外す。集中モードとは関係ない
        if activity.rawValue == DailyLimitMonitor.activityName {
            let now = Date()
            let today = DayKey.today(now: now)
            DailyLimitStore.ensureNiconicoRule(today: today)
            DailyLimitStore.applyPendingIfDue(today: today)
            DailyLimitMonitor.register(now: now)   // 決まりが変わっていたときだけ登録しなおす
            // 前の日の「達した」を消す(今日の分は残す。昼に登録しなおしたときもこの合図が来るため)
            DailyLimitStore.dropStaleReached(today: today)
            DailyLimitShield.apply(now: now)
            PermanentBlock.apply(now: now)         // 前の日に止めたニコニコのサイトを外す
            LeaveLockShield.sync(now: now)         // 出発ロックが前の日から残っていたら外す(保険)
            return
        }
        // 家を出る時刻になった: 家にいれば、家を出るまで MyStudy 以外を止める
        if LeaveLock.isLeaveActivity(activity.rawValue) {
            LeaveLockShield.windowStarted(name: activity.rawValue)
            return
        }
        // 常時ブロックの合図(2027/1/5 0:00 にニコニコ動画を足す)。集中モードとは関係ない
        if activity.rawValue.hasPrefix("permanent.") {
            PermanentBlock.apply()
            return
        }
        guard let end = FocusPlan.endDate(fromName: activity.rawValue) else { return }
        var flags = FocusFlagsStore.load(AppGroup.defaults)
        // 今かかっている時間帯(タイマーなど)のほうが長く続くなら、そちらのまま
        flags.begin(name: activity.rawValue, end: end, now: Date())
        FocusFlagsStore.save(flags, AppGroup.defaults)
        FocusShield.sync()
    }

    /// 時間帯が終わったとき
    override func intervalDidEnd(for activity: DeviceActivityName) {
        super.intervalDidEnd(for: activity)
        // 1日の使用上限は、終わりでは何もしない(次の日の始まりで外す)
        if activity.rawValue == DailyLimitMonitor.activityName { return }
        if activity.rawValue.hasPrefix("permanent.") {
            PermanentBlock.apply()   // 外すことはしない(かけ直すだけ)
            return
        }
        // 出発ロックの終わり(始まりから4時間)。まだ家にいても、ここで必ず外す
        if LeaveLock.isLeaveActivity(activity.rawValue) {
            LeaveLockShield.windowEnded(name: activity.rawValue)
            return
        }
        var flags = FocusFlagsStore.load(AppGroup.defaults)
        // ほかの集中モードに上書きされていたら、そちらは止めない。
        // 外したあと、まだ続いている自動の時間帯があれば、そちらに切りかえる
        flags.finish(name: activity.rawValue, now: Date(), blocks: FocusBlockStore.load(AppGroup.defaults))
        FocusFlagsStore.save(flags, AppGroup.defaults)
        FocusShield.sync()
    }

    /// 1日の使用上限の時間に達したとき
    override func eventDidReachThreshold(_ event: DeviceActivityEvent.Name, activity: DeviceActivityName) {
        super.eventDidReachThreshold(event, activity: activity)
        guard activity.rawValue == DailyLimitMonitor.activityName,
              let id = DailyLimitMonitor.ruleId(fromEvent: event.rawValue) else { return }
        let now = Date()
        // 登録してすぐ(60秒以内)の合図は無視する(iOS 26 で、時間の前に合図が来る不具合が報告されているため)
        guard DailyLimitMonitor.acceptsEvent(now: now) else { return }
        DailyLimitStore.addReached(id: id, today: DayKey.today(now: now))
        DailyLimitShield.apply(now: now)
        PermanentBlock.apply(now: now)   // ニコニコ動画なら、サイトも名前で止める
    }
}
