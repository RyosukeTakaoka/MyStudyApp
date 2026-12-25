#if canImport(ManagedSettings)
import FamilyControls
import Foundation
import ManagedSettings

// 出発ロックの制限を、実際にかけたり外したりする係(アプリと監視の拡張機能の両方で使う)。
// 集中モード・常時ブロック・1日の使用上限とは別の名前なので、これを外しても、ほかの制限はそのまま残る。

extension ManagedSettingsStore.Name {
    static let leaveHome = Self("leaveHome")
}

/// 家を出るまで使ってよいアプリ(MyStudy)の選択の保存場所
enum LeaveLockSelectionStore {
    private static let key = "leaveLock.selection"

    static func load() -> FamilyActivitySelection {
        guard let data = AppGroup.defaults.data(forKey: key),
              let selection = try? JSONDecoder().decode(FamilyActivitySelection.self, from: data)
        else { return FamilyActivitySelection() }
        return selection
    }

    static func save(_ selection: FamilyActivitySelection) {
        if let data = try? JSONEncoder().encode(selection) {
            AppGroup.defaults.set(data, forKey: key)
        }
    }
}

enum LeaveLockShield {
    /// 保存してある状態に合わせて、制限をかける/外す(何回呼んでも同じ)
    static func sync(now: Date = Date()) {
        let store = ManagedSettingsStore(named: .leaveHome)
        let allowed = LeaveLockSelectionStore.load().applicationTokens
        // 使ってよいアプリが無いままかけると、このアプリも開けず、自分で外せなくなるので、かけない
        guard !allowed.isEmpty, LeaveLockStore.load(AppGroup.defaults).activeWindow(at: now) != nil else {
            store.clearAllSettings()
            return
        }
        store.shield.applicationCategories = .all(except: allowed)
        store.shield.webDomainCategories = .all()
    }

    /// 監視の拡張機能: 時間帯が始まった
    static func windowStarted(name: String) {
        // 合図が少し早く来ても、始まりの時刻として扱う
        sync(now: max(Date(), LeaveLock.startDate(fromName: name) ?? Date()))
    }

    /// 監視の拡張機能: 時間帯が終わった(または登録をやめた)。その時間帯だけを消してから合わせる
    static func windowEnded(name: String) {
        var state = LeaveLockStore.load(AppGroup.defaults)
        state.windows.removeAll { $0.activityName == name }
        LeaveLockStore.save(state, AppGroup.defaults)
        sync()
    }
}
#endif
