import Foundation
import Observation
#if canImport(AlarmKit)
import AlarmKit
import AppIntents
import SwiftUI
#endif

// アラームを iPhone に予約する係。
//
// ・予定(端末に保存してある今日・明日の分)と設定から、鳴らす時刻を決めて(AlarmPlanner)、
//   iPhone の「アラーム」の仕組み(AlarmKit。iOS 26 から)に予約します。
//   AlarmKit のアラームは、マナーモードや集中モードのときも鳴ります。
// ・鳴っているときの「スヌーズ」を押すと、押した時刻から決まった間隔(朝2分・家を出る5分)のあとに
//   また鳴ります。パスワードを入れるまでくり返します。
//   家を出るアラームは、パスワードを入れても10分だけ止まり、まだ家にいればまた鳴ります。
//   本当に出かけない日は「今日は出かけない」で終わりにします。
//   予約するのは、1つの回につき「次に鳴る1回」だけです(AlarmKit は、鳴っている最中に次のアラームが
//   来ると両方の音が消えてしまうため)。止めずに放っておくと、1回目が鳴り続けます。
// ・予約は、アプリを開いたとき・同期が終わったとき・家の円を出入りしたときに、毎回やり直します。
@MainActor
@Observable
final class AlarmCoordinator {
    static let shared = AlarmCoordinator()

    /// 今日・明日の、これから鳴る回(パスワードで止めた回はふくまない)
    private(set) var sessions: [AlarmSession] = []
    /// 予約できなかったときの説明
    private(set) var problem: String?

    private var isApplying = false
    private var applyAgain = false

    /// この iPhone でアラームが使えるか(iOS 26 から)
    static var isSupported: Bool {
        #if canImport(AlarmKit)
        if #available(iOS 26.0, *) { return true }
        #endif
        return false
    }

    /// 予約し直す(何度呼んでもよい。変わっていないアラームはそのまま残す)
    func reschedule() async {
        if isApplying {
            applyAgain = true
            return
        }
        isApplying = true
        repeat {
            applyAgain = false
            await applyOnce(now: Date())
        } while applyAgain
        isApplying = false
    }

    /// 端末に保存してある、今日・明日の予定
    private func plan(now: Date) -> (days: [String], items: [PlanItem]) {
        let today = DayKey.today(now: now)
        let days = [today, DayKey.adding(1, to: today)]
        return (days, SwiftDataStore.shared.items(on: days).map(\.item))
    }

    /// 今の予定と設定から、今日・明日の回を決める
    private func plannedSessions(now: Date) -> [AlarmSession] {
        AlarmPrefs.pruneDismissed(today: DayKey.today(now: now))
        let (days, items) = plan(now: now)
        let sleeps = SleepCache.load() ?? []
        return AlarmPlanner.sessions(days: days, items: items, sleeps: sleeps,
                                     settings: AlarmPrefs.snapshot(), now: now)
    }

    private func applyOnce(now: Date) async {
        sessions = plannedSessions(now: now)
        // 家を出る時刻を過ぎたら、家を出るまでスマホを使えなくする(出発ロック)の時間帯も、今の予定に合わせる
        let (days, items) = plan(now: now)
        LeaveLockController.shared.update(
            windows: AlarmPlanner.lockWindows(days: days, items: items, settings: AlarmPrefs.snapshot(), now: now),
            isHome: AlarmPrefs.presence() == .inside, now: now)
        #if canImport(AlarmKit)
        if #available(iOS 26.0, *) {
            // 今 iPhone に入っている(鳴っている最中もふくむ)アラーム。鳴っている回には、次を重ねて予約しない
            let alive = await AlarmKitBridge.aliveIds()
            let planned = AlarmPlanner.alarms(for: sessions, now: now, alive: alive)
            AlarmLog.notePlan(planned, now: now)
            do {
                try await AlarmKitBridge.apply(planned)
                problem = nil
            } catch {
                problem = "アラームを予約できませんでした(\(error.localizedDescription))。設定アプリ → MyStudyApp で「アラーム」がオンか確かめてください。"
                AlarmLog.add("予約できなかった: \(error.localizedDescription)", now: now)
            }
        }
        #endif
    }

    /// 睡眠の予定(起きる時刻の予備)を、サーバーから読み直して端末に取っておく
    func refreshSleeps() async {
        let today = DayKey.today()
        let from = DayKey.adding(-1, to: today)
        let to = DayKey.adding(1, to: today)
        guard let fresh = try? await RemoteAPI().fetchSleeps(fromNight: from, toNight: to) else { return }
        let nights = Set(DayKey.keys(from: from, to: to))
        let kept = (SleepCache.load() ?? []).filter { !nights.contains($0.night) }
        SleepCache.save(kept + fresh)
    }

    /// 鳴っているアラームで「スヌーズ」(または「パスワードで止める」)が押されたとき。
    /// その回は、押した時刻から決まった間隔のあとに、また鳴るようにする(スヌーズ)。
    /// ほかに鳴っている・すぐ鳴る同じ回のアラームは、予約し直しで消える
    func alarmStopped(alarmID: String, checksPlace: Bool = false, now: Date = Date()) async {
        let current = plannedSessions(now: now)
        var stoppedKind: AlarmKind?
        if let stopped = current.flatMap(AlarmPlanner.allAlarms(for:))
            .first(where: { $0.id.uuidString == alarmID }),
           stopped.fire <= now.addingTimeInterval(60) {
            // まだ鳴っていない先のアラームを、アプリが消したとき(予約し直し)には、ここに来ない
            let resume = AlarmPlanner.resumeDate(stoppedAt: max(now, stopped.fire), kind: stopped.kind)
            AlarmPrefs.setSnoozed(stopped.sessionId, until: resume)
            stoppedKind = stopped.kind
            AlarmLog.add("スヌーズ(\(AlarmLog.kindText(stopped.kind)) \(AlarmLog.clock(stopped.fire)) の分)→ \(AlarmLog.clock(resume)) にまた鳴らす", now: now)
        } else {
            // 見つからなくても、予約し直しで「次の1回」が入る(alarms の決まり)
            AlarmLog.add("止めるボタン: どの回のアラームか見つからなかった(次の予定の時刻で鳴らす)", now: now)
        }
        await reschedule()
        // 家を出た知らせが iPhone から届いていないことがあるので、止めたときに今の場所を1回だけ確かめる
        // (もう外にいれば、次は鳴らさず、出発ロックも外れる)
        if checksPlace, stoppedKind == .leave { _ = await HomeMonitor.shared.checkIfOutside() }
    }

    /// 今パスワードの画面を出すべき回
    func activeSession(now: Date = Date()) -> AlarmSession? {
        AlarmPlanner.activeSession(sessions, now: now)
    }

    /// パスワードが合っていたら止める。
    /// ・朝: その回のアラームを全部止める
    /// ・家を出る: 10分だけ止める。10分たっても家にいれば、また鳴る(本当に行かない日は skipLeave)
    /// ・まだ鳴り始めていない回を、設定の画面から「先に止める」とき: どちらも、その回は鳴らさない
    func dismiss(session: AlarmSession, password: String, now: Date = Date()) async -> Bool {
        guard AlarmPassword.verify(password) else { return false }
        if session.kind == .leave && session.start <= now {
            let until = now.addingTimeInterval(AlarmPlanner.leavePause)
            AlarmPrefs.pauseLeave(session.id, until: until)
            AlarmLog.add("パスワードで10分止めた(\(session.id))→ 家にいれば \(AlarmLog.clock(until)) にまた鳴らす", now: now)
        } else {
            AlarmPrefs.addDismissed(session.id)
            AlarmLog.add("パスワードで止めた(\(session.id))", now: now)
        }
        await reschedule()
        return true
    }

    /// 「今日は出かけない」: その出発の回のアラームと、出発ロックを終わりにする。
    /// (そのあと出発時刻を組み直したら、新しい時刻ではまた鳴る・かかる)
    func skipLeave(id: String, reason: String, password: String, now: Date = Date()) async -> Bool {
        guard AlarmPassword.verify(password) else { return false }
        AlarmPrefs.addDismissed(id)
        AlarmLog.add("今日は出かけない: \(reason)(\(id))", now: now)
        await reschedule()
        return true
    }

    /// 出かけて、家に帰ってきたとき: もう始まっている出発の回を終わりにする
    /// (忘れ物などで 5 分以内に戻ったときは呼ばれないので、続きから鳴る)
    func returnedHome(now: Date = Date()) {
        let (days, items) = plan(now: now)
        for id in AlarmPlanner.startedLeaveIds(days: days, items: items, now: now) {
            AlarmPrefs.addDismissed(id)
            AlarmLog.add("一度出かけたので、この出発は終わり(\(id))", now: now)
        }
    }

    /// アラームの許可を求める(iOS 26 より前は false)
    func requestAuthorization() async -> Bool {
        #if canImport(AlarmKit)
        if #available(iOS 26.0, *) {
            return await AlarmKitBridge.requestAuthorization()
        }
        #endif
        return false
    }

    /// アラームの許可が「許可しない」になっているか
    var isDenied: Bool {
        #if canImport(AlarmKit)
        if #available(iOS 26.0, *) {
            return AlarmKitBridge.isDenied
        }
        #endif
        return false
    }
}

#if canImport(AlarmKit)
/// アラームにつけておく情報(AlarmKit の決まりで必要)
@available(iOS 26.0, *)
struct MyStudyAlarmData: AlarmMetadata {
    var kind: String
}

/// AlarmKit を直接さわる部分(iOS 26 から)
@available(iOS 26.0, *)
@MainActor
enum AlarmKitBridge {
    static var isDenied: Bool {
        AlarmManager.shared.authorizationState == .denied
    }

    /// 今 iPhone に入っているアラームの id(鳴る前・鳴っている最中)。
    /// アラームの係の返事を待つので、裏で聞く(起動のときに画面を固まらせないため)
    static func aliveIds() async -> Set<UUID> {
        await Task.detached(priority: .userInitiated) {
            Set(((try? AlarmManager.shared.alarms) ?? []).map(\.id))
        }.value
    }

    static func requestAuthorization() async -> Bool {
        switch AlarmManager.shared.authorizationState {
        case .authorized: return true
        case .denied: return false
        default:
            return ((try? await AlarmManager.shared.requestAuthorization()) ?? .denied) == .authorized
        }
    }

    /// 予約を、決めた一覧と同じにする(いらないものは消し、足りないものは足す)
    static func apply(_ planned: [PlannedAlarm]) async throws {
        let manager = AlarmManager.shared
        let existing = await aliveIds()
        let wanted = Set(planned.map(\.id))
        for id in existing where !wanted.contains(id) {
            try? manager.stop(id: id)
            try? manager.cancel(id: id)
        }
        let soon = Date().addingTimeInterval(5)
        var firstError: Error?
        for alarm in planned where !existing.contains(alarm.id) && alarm.fire > soon {
            do {
                _ = try await manager.schedule(id: alarm.id, configuration: configuration(for: alarm))
            } catch {
                if firstError == nil { firstError = error }
            }
        }
        if let firstError { throw firstError }
    }

    private static func configuration(for alarm: PlannedAlarm) -> AlarmManager.AlarmConfiguration<MyStudyAlarmData> {
        let title: LocalizedStringResource = alarm.kind == .wake ? "起きる時間です" : "家を出る時間です(TAC)"
        let passwordText: LocalizedStringResource = alarm.kind == .wake ? "パスワードで止める" : "パスワードで10分止める"
        // 「スヌーズ」= 音を止めて、間隔のあとにまた鳴る。「パスワードで止める」= アプリを開いてパスワードを入れる
        let snoozeText: LocalizedStringResource = alarm.kind == .wake ? "スヌーズ(2分後)" : "スヌーズ(5分後)"
        let alert = AlarmPresentation.Alert(
            title: title,
            stopButton: AlarmButton(text: snoozeText, textColor: .white, systemImageName: "zzz"),
            secondaryButton: AlarmButton(text: passwordText, textColor: .white, systemImageName: "key.fill"),
            secondaryButtonBehavior: .custom
        )
        let attributes = AlarmAttributes<MyStudyAlarmData>(
            presentation: AlarmPresentation(alert: alert),
            metadata: MyStudyAlarmData(kind: alarm.kind.rawValue),
            tintColor: alarm.kind == .wake ? .appYellow : .appBlue
        )
        return AlarmManager.AlarmConfiguration<MyStudyAlarmData>(
            countdownDuration: nil,
            schedule: .fixed(alarm.fire),
            attributes: attributes,
            stopIntent: AlarmStoppedIntent(alarmID: alarm.id),
            secondaryIntent: OpenAlarmPasswordIntent(alarmID: alarm.id)
        )
    }
}

/// アラームの「スヌーズ」(AlarmKit の止めるボタン)を押したとき(アプリの中で動く)。
/// 押した時刻から決まった間隔のあとに、また鳴るように予約し直す(スヌーズ)
@available(iOS 26.0, *)
struct AlarmStoppedIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "アラームを止めた"
    static var isDiscoverable: Bool = false

    @Parameter(title: "アラームのID")
    var alarmID: String

    init() {}

    init(alarmID: UUID) {
        self.alarmID = alarmID.uuidString
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        await AlarmCoordinator.shared.alarmStopped(alarmID: alarmID, checksPlace: true)
        return .result()
    }
}

/// アラームの「パスワードで止める」を押したとき。アプリを開いて、パスワードの画面を出す。
/// パスワードを入れずに閉じても、「スヌーズ」と同じように、間隔のあとにまた鳴る
@available(iOS 26.0, *)
struct OpenAlarmPasswordIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "アラームのパスワードを入れる"
    static var isDiscoverable: Bool = false
    static var openAppWhenRun: Bool = true

    @Parameter(title: "アラームのID")
    var alarmID: String

    init() {}

    init(alarmID: UUID) {
        self.alarmID = alarmID.uuidString
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        await AlarmCoordinator.shared.alarmStopped(alarmID: alarmID)
        return .result()
    }
}
#endif
