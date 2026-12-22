import Foundation

// Anki タブを開いているあいだの時間を、タイマーの記録(study_sessions)として残す係。
// 残した記録は「今日」の円グラフと勉強時間に入る(ふつうのタイマーと同じ扱い)。
//
// ・アプリが前に出ていて、Anki タブを開いているあいだだけ数える(ほかのタブ・画面を消した・アプリを閉じた で区切る)
// ・デッキで記録する: 題名はいつも「Anki(いちばん上のデッキ名)」、科目はデッキから決める
//   (経済・民法・会計・行政法規、それ以外は鑑定理論。デッキを開いていないときは「Anki」・鑑定理論)。
//   民法のデッキをやっていれば、予定が「経済Anki→民法Anki」でも、円グラフでは民法に入る
// ・今の時間帯に題名「Anki」の予定があれば、その予定につなげる(予定の実績と、Anki が 0 になったときの自動完了のため)。
//   つなげるのは予定の id と日付だけで、題名・科目はデッキのまま
// ・予定やデッキが変わったら、そこで区切って別の記録にする
// ・30 秒未満は残さない
// ・勉強の予定のタイマーが動いているあいだは数えない(タイマーがその時間を記録しているので、二重にしないため)。
//   タイマーが途中で始まったら、タイマーが始まった時刻で区切る
@MainActor
final class AnkiTimeRecorder {
    /// 記録の名前と、つなげる予定
    struct Target: Equatable {
        var itemId: UUID?
        var itemDate: String?
        var title: String
        var subject: String
    }

    static let minimumSeconds: TimeInterval = 30

    private var startedAt: Date?
    private var target: Target?

    var isRunning: Bool { startedAt != nil }
    /// 今の記録がつながっている予定(題名に Anki がある予定)。無ければ nil
    var linkedItemId: UUID? { startedAt == nil ? nil : target?.itemId }

    /// 数え始める(すでに数えていれば何もしない)
    func start(at now: Date, target newTarget: Target) {
        guard startedAt == nil else { return }
        startedAt = now
        target = newTarget
    }

    /// 数えるのをやめて、記録を返す(短すぎる・数えていない なら nil)
    func finish(at now: Date) -> StudySession? {
        let begin = startedAt
        let current = target
        startedAt = nil
        target = nil
        guard let begin, let current, now.timeIntervalSince(begin) >= Self.minimumSeconds else { return nil }
        return StudySession(itemId: current.itemId ?? UUID(), itemDate: current.itemDate,
                            title: current.title, subject: current.subject,
                            startedAt: begin, endedAt: now, endReason: "stop")
    }

    /// つなげる予定・科目が変わっていたら、そこで区切る(区切った分の記録を返す)
    func update(at now: Date, target newTarget: Target) -> StudySession? {
        guard startedAt != nil, newTarget != target else { return nil }
        let session = finish(at: now)
        start(at: now, target: newTarget)
        return session
    }

    // MARK: - タイマーとの二重記録を防ぐ

    /// 動いている(一時停止していない)勉強のタイマーのうち、いちばん早く始まった時刻。無ければ nil。
    /// これが nil でないあいだは、Anki タブの時間を数えない(タイマーの記録と重なって、二重に数えないように)
    static func studyTimerStart(_ timers: [RunningTimer]) -> Date? {
        timers
            .filter { !$0.isPaused && StudyKind.isStudy(subject: $0.subject, title: $0.title) }
            .map(\.startedAt)
            .min()
    }

    // MARK: - 予定とのつながり

    /// 題名に Anki があるか(大文字・小文字は問わない)
    static func isAnki(_ title: String) -> Bool {
        title.range(of: "anki", options: .caseInsensitive) != nil
    }

    /// 今の時刻の記録の名前・科目を決める(題名・科目はデッキで。予定は id と日付だけつなげる)
    static func target(items: [PlanItem], now: Date, deckName: String?) -> Target {
        let today = DayKey.today(now: now)
        let todayItems = items.filter { $0.date == today }
        let deckLabel = deckName.map { $0.components(separatedBy: "::").first ?? $0 }
        var target = Target(itemId: nil, itemDate: today,
                            title: deckLabel.map { "Anki(\($0))" } ?? "Anki",
                            subject: subject(forDeck: deckName))
        if let current = NowNext.compute(items: todayItems, nowMinutes: DayKey.minutesOfDay(now)).current,
           isAnki(current.title) {
            target.itemId = current.id
            target.itemDate = current.date
        }
        return target
    }

    /// デッキの名前から科目を決める
    static func subject(forDeck name: String?) -> String {
        guard let name else { return "鑑定理論" }
        if name.contains("経済") { return "経済" }
        if name.contains("民法") { return "民法" }
        if name.contains("会計") { return "会計" }
        if name.contains("行政") { return "行政法規" }
        return "鑑定理論"
    }

    /// 今日の Anki のカードが全部終わったときに、完了にする予定。
    /// 今日の「時間つきの予定」で、題名に Anki があり、まだチェックしていないもの(これから始まる予定もふくむ)。
    /// 「なければ○○」のように、Anki のあとに別のことをする予定は、ほかのことが残るので入れない。
    /// 「今日」は Anki の日(4:00 区切り)。夜 0 時をすぎて終わったときに、次の日の予定を完了にしないため
    static func blocksToComplete(items: [PlanItem], now: Date) -> [PlanItem] {
        let today = AnkiDay.key(of: now)
        return items.filter { item in
            item.date == today && item.isBlock && !item.done && isAnki(item.title)
                && !item.title.contains("なければ")
        }
    }

    // MARK: - 自動で完了にした予定(同じ予定を 2 回完了にしない。自分でチェックを外したら、そのままにする)

    private static let autoCompletedKey = "anki.autoCompletedItems"

    static func wasAutoCompleted(_ itemId: UUID, defaults: UserDefaults = .standard) -> Bool {
        (defaults.stringArray(forKey: autoCompletedKey) ?? []).contains(itemId.uuidString)
    }

    static func markAutoCompleted(_ itemId: UUID, defaults: UserDefaults = .standard) {
        var ids = defaults.stringArray(forKey: autoCompletedKey) ?? []
        guard !ids.contains(itemId.uuidString) else { return }
        ids.append(itemId.uuidString)
        defaults.set(Array(ids.suffix(200)), forKey: autoCompletedKey)   // 古いものは捨てる
    }
}
