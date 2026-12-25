import DeviceActivity
import FamilyControls
import Foundation
import Observation

// 出発ロック(家を出る時刻を過ぎたら、家を出るまで MyStudy 以外を使えなくする)をアプリから操作する係。
// 時間帯は AlarmCoordinator が予定から決めて update() で渡す。家の中・外が変わったときも、そこから呼ばれる。
@MainActor
@Observable
final class LeaveLockController {
    static let shared = LeaveLockController()

    /// 家を出るまで使ってよいアプリ(MyStudy を選ぶ)
    var selection = LeaveLockSelectionStore.load() {
        didSet {
            LeaveLockSelectionStore.save(selection)
            LeaveLockShield.sync()
        }
    }
    /// 今かかっている時間帯(かかっていなければ nil)
    private(set) var activeWindow: LeaveLockWindow?
    /// これからの時間帯(設定画面に出す)
    private(set) var windows: [LeaveLockWindow] = []
    /// 時間帯の登録に失敗したときの理由
    private(set) var problem: String?

    /// 使える状態か(iPhone・iPad で、使ってよいアプリを選んである)。
    /// スクリーンタイムの許可はここでは見ない(起動してすぐは、許可してあっても「まだ」と返ることがあり、
    /// そのたびにロックが外れてしまうため。許可が無ければ、制限はかからないだけで害はない)
    var isReady: Bool { !DeviceKind.isMac && !selection.applicationTokens.isEmpty }

    /// 時間帯と「家にいるか」を入れかえて、制限をすぐに合わせる
    func update(windows newWindows: [LeaveLockWindow], isHome: Bool, now: Date = Date()) {
        guard !DeviceKind.isMac else { return }
        let ready = isReady
        windows = ready ? newWindows : []
        LeaveLockStore.save(LeaveLockState(isOn: ready, isHome: isHome, windows: windows), AppGroup.defaults)
        refresh(now: now)
        register(windows)
    }

    /// 今の時刻に合わせて、かける/外す(アプリを開いているあいだは30秒ごとに呼ばれる)
    func refresh(now: Date = Date()) {
        guard !DeviceKind.isMac else { return }
        let active = isReady ? LeaveLockStore.load(AppGroup.defaults).activeWindow(at: now) : nil
        if active != activeWindow { activeWindow = active }
        LeaveLockShield.sync(now: now)
    }

    /// 始まりと終わりに監視の拡張機能を起こしてもらう(アプリを閉じていても、かかる・外れるように)
    private func register(_ windows: [LeaveLockWindow]) {
        let wanted = windows
        DeviceActivityQueue.async { center in
            let existing = Set(center.activities.map(\.rawValue).filter(LeaveLock.isLeaveActivity))
            let names = Set(wanted.map(\.activityName))
            let removed = existing.subtracting(names)
            if !removed.isEmpty { center.stopMonitoring(removed.map { DeviceActivityName($0) }) }
            var message: String?
            for window in wanted where !existing.contains(window.activityName) {
                do {
                    try center.startMonitoring(DeviceActivityName(window.activityName),
                                               during: ScreenTimeController.schedule(start: window.start, end: window.end))
                } catch {
                    message = "出発ロックの時間を登録できませんでした(\(error.localizedDescription))。家を出る時刻にアプリを開けば、かかります。"
                }
            }
            let result = message
            Task { @MainActor in LeaveLockController.shared.problem = result }
        }
    }
}
