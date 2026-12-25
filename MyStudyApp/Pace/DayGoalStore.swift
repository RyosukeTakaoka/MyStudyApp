import Foundation
import Observation
import Supabase
import WidgetKit

/// 「1日を終えたい時刻」などの設定を持つ場所。変えると、端末に保存し、ウィジェットを描き直し、サーバーにも送る。
/// (サーバーに置き場所がまだ無いときは、端末の中だけで使う)
@MainActor
@Observable
final class DayGoalStore {
    static let shared = DayGoalStore()

    private(set) var prefs: DayGoalPrefs
    /// 見本の画面(サインインしないで見る)では、保存も送信もしない
    @ObservationIgnored private var pushTask: Task<Void, Never>?
    private(set) var isGuest = false

    init(prefs: DayGoalPrefs = .load()) {
        self.prefs = prefs
    }

    func startGuest(_ sample: DayGoalPrefs) {
        isGuest = true
        prefs = sample
    }

    func endGuest() {
        isGuest = false
        prefs = .load()
    }

    /// ログアウトしたとき
    func clear() {
        DayGoalPrefs.clearSaved()
        PlanShiftStore.clearSaved()
        prefs = DayGoalPrefs()
    }

    func update(_ change: (inout DayGoalPrefs) -> Void) {
        var next = prefs
        change(&next)
        next.updatedAt = Date()
        next.dropOldDays(today: DayKey.today())
        prefs = next
        guard !isGuest else { return }
        next.save()
        // ＋−を続けて押したときに、何度も送らないように、少し待ってから1回だけ送る
        pushTask?.cancel()
        pushTask = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            WidgetCenter.shared.reloadAllTimelines()
            try? await Self.push(next)
        }
    }

    /// ほかの端末で変えたものと合わせる(新しいほうを残す)
    func sync() async {
        guard !isGuest else { return }
        guard let rows: [DayGoalPrefs] = try? await supabase.from("study_prefs")
            .select("day_end_minutes, wake_minutes, daily_minutes, day_ends, updated_at").execute().value else { return }
        if let remote = rows.first, remote.updatedAt > prefs.updatedAt.addingTimeInterval(1) {
            prefs = remote
            remote.save()
            WidgetCenter.shared.reloadAllTimelines()
        } else if prefs.updatedAt > (rows.first?.updatedAt ?? .distantPast).addingTimeInterval(1) {
            try? await Self.push(prefs)
        }
    }

    private static func push(_ prefs: DayGoalPrefs) async throws {
        // 誰の行かは、サーバーがログインしている人から決める(user_id の初期値 = auth.uid())
        try await supabase.from("study_prefs").upsert(prefs, onConflict: "user_id", returning: .minimal).execute()
    }
}

/// 「このずれでOK」で書きかえる前の時刻。「計画に戻す」で元に戻すために、端末に取っておく
enum PlanShiftStore {
    private static let key = "planShift.originals"
    typealias Times = [String]   // [始まり, 終わり]

    static func originals(on dayKey: String) -> [UUID: Times] {
        let day = all()[dayKey] ?? [:]
        return Dictionary(uniqueKeysWithValues: day.compactMap { key, value in UUID(uuidString: key).map { ($0, value) } })
    }

    /// 最初の時刻だけを覚える(何度ずらしても、いちばん初めの計画に戻れるように)
    static func remember(_ items: [PlanItem], on dayKey: String) {
        var saved = all().filter { $0.key >= DayKey.adding(-3, to: DayKey.today()) }
        var day = saved[dayKey] ?? [:]
        for item in items where day[item.id.uuidString] == nil {
            guard let start = item.startTime, let end = item.endTime else { continue }
            day[item.id.uuidString] = [start, end]
        }
        saved[dayKey] = day
        UserDefaults.standard.set(saved, forKey: key)
    }

    static func forget(on dayKey: String) {
        var saved = all()
        saved[dayKey] = nil
        UserDefaults.standard.set(saved, forKey: key)
    }

    static func clearSaved() { UserDefaults.standard.removeObject(forKey: key) }

    private static func all() -> [String: [String: Times]] {
        UserDefaults.standard.dictionary(forKey: key) as? [String: [String: Times]] ?? [:]
    }
}

extension DayStore {
    /// 表示している日の「このままなら何時に終わるか」
    func pace(timer: StudyTimer, now: Date, dayKey: String? = nil) -> DayPace {
        let key = dayKey ?? selectedDate
        let list = key == selectedDate ? items : savedItems(on: key)
        return DayPace.compute(items: list, dayKey: key, now: key < today ? nil : now,
                               timers: timer.timers, target: DayGoalStore.shared.prefs.targetEnd(on: key))
    }

    /// その日の勉強の目標時間(Claude が決めた時間 → 自分で決めた時間 → 平日4時間・土日8時間)
    var targetMinutes: Int {
        day?.targetMinutes ?? DayGoalStore.shared.prefs.dailyMinutes ?? DayInfo.defaultTargetMinutes(for: selectedDate)
    }

    /// その日の勉強時間(動いているタイマーの分もふくむ)
    func studiedMinutes(timer: StudyTimer, now: Date) -> Int {
        items.filter { $0.isStudy && !$0.isSleep }.reduce(0) { sum, item in
            if let running = timer.timer(for: item.id) { return sum + Int(running.displaySeconds(now: now) / 60) }
            return sum + max(0, item.actualMinutes ?? 0)
        }
    }

    /// 表示した日のタイマーの記録(端末の分 + サーバーの分)
    func records(from: String, to: String) async -> [StudySession] {
        if let sampleSessions { return sampleSessions }
        let local = SessionHistory.shared.sessions.filter {
            let key = DayKey.string(from: $0.startedAt)
            return key >= from && key <= DayKey.adding(1, to: to)
        }
        guard let start = DayKey.date(dayKey: from, minutes: 0),
              let end = DayKey.date(dayKey: DayKey.adding(1, to: to), minutes: 4 * 60) else { return local }
        // 1回に返ってくるのは1000件までなので、10日ずつに分けて読む
        var remote: [StudySession] = []
        var cursor = start
        while cursor < end {
            let next = min(cursor.addingTimeInterval(10 * 24 * 3600), end)
            guard let part = try? await RemoteAPI().fetchSessions(from: cursor, to: next) else { break }
            remote += part
            cursor = next
        }
        var seen = Set<UUID>()
        return (remote + local).filter { seen.insert($0.id).inserted }
    }
}
