import Foundation

/// 編集画面で入力中の内容
struct ItemDraft: Equatable {
    var date: String
    var isBlock = true
    var title = ""
    var subject = "その他"
    var note = ""
    var start: Date
    var hasEnd = true
    var end: Date
    /// 手で直した実績(分)の入力欄。空ならタイマーの記録のまま
    var actualText = ""
    /// つなぐ週のやることの題名("" = つながない)
    var goalTitle = ""
    /// 埋める箱(箱に出る番号。空なら「おまかせ」= その曜日の箱か、空いているいちばん小さい番号)
    var goalBoxes: [Int] = []
    /// Anki の種類と枚数
    var ankiTargets: [AnkiTargetDraft] = []
    /// 直す前の種類と枚数(変えていなければ、そのまま残す。nil = サーバーが題名から決める)
    private var originalAnkiTargets: [AnkiPlanTarget]?

    static let standardSubjects = ["鑑定理論", "行政法規", "民法", "経済", "会計", "学校", "授業", "その他", "生活", "睡眠"]

    /// 科目の選択肢(いつもの科目 + 今の科目がそれ以外なら、それも)
    static func subjects(including current: String) -> [String] {
        standardSubjects.contains(current) ? standardSubjects : standardSubjects + [current]
    }

    /// 足すとき: 今の時刻の次のきりのよい時刻から1時間
    init(date: String, now: Date = Date()) {
        self.date = date
        let minutes = (DayKey.minutesOfDay(now) / 15 + 1) * 15
        let startMinutes = min(minutes, 23 * 60)
        start = DayKey.date(dayKey: date, minutes: startMinutes) ?? now
        end = DayKey.date(dayKey: date, minutes: min(startMinutes + 60, 23 * 60 + 59)) ?? now
    }

    /// 直すとき: 元の予定から
    init(item: PlanItem) {
        date = item.date
        isBlock = item.isBlock
        title = item.title
        subject = item.displaySubject   // 一覧に出ている科目と同じものを選んでおく
        note = item.note ?? ""
        let startMinutes = item.startMinutes ?? 9 * 60
        start = DayKey.date(dayKey: item.date, minutes: startMinutes) ?? Date()
        hasEnd = item.endMinutes != nil || !item.isBlock
        end = DayKey.date(dayKey: item.date, minutes: TimeOfDay.minutes(from: item.endTime) ?? min(startMinutes + 60, 23 * 60 + 59)) ?? Date()
        actualText = item.actualOverride.map(String.init) ?? ""
        goalTitle = item.weekGoalTitle ?? ""
        goalBoxes = item.weekGoalBoxes
        originalAnkiTargets = item.ankiTargets
        ankiTargets = (item.ankiTargets ?? []).map(AnkiTargetDraft.init(target:))
    }

    /// 手で直した実績(分)。空・読めないときは nil(タイマーの記録のまま)
    var actualOverrideValue: Int? {
        let text = actualText.trimmingCharacters(in: .whitespaces)
        guard let minutes = Int(text), minutes >= 0 else { return nil }
        return min(minutes, 24 * 60)
    }

    var trimmedTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// 保存できない理由(問題なければ nil)
    var problem: String? {
        if trimmedTitle.isEmpty { return "題名を入れてください。" }
        let actual = actualText.trimmingCharacters(in: .whitespaces)
        if !actual.isEmpty && actualOverrideValue == nil { return "実績は 0 以上の数(分)で入れてください。" }
        if ankiTargets.contains(where: { $0.fixed == nil && !$0.untilZero && $0.count == nil }) {
            return "Anki の枚数は 1〜999 で入れてください。"
        }
        if isBlock && hasEnd && DayKey.minutesOfDay(end) <= DayKey.minutesOfDay(start) {
            return "終了は開始より後の時刻にしてください。"
        }
        return nil
    }

    /// 勉強ではない、始まりと終わりの決まった予定か(生活・授業・睡眠など。集中モードがかからない時間)
    private var isTimedBreak: Bool {
        isBlock && hasEnd && !StudyKind.usesFocus(subject: subject, title: trimmedTitle)
    }

    /// 本人が「生活」「授業」などの時間つきの予定を足して、集中モードから抜けられないようにする(12/27 本人の希望)。
    /// 足せない・その形に変えられないときの理由(問題なければ nil)。もともとその形の予定は直せる
    func breakProblem(original: PlanItem?) -> String? {
        guard isTimedBreak else { return nil }
        if let original, ItemDraft(item: original).isTimedBreak { return nil }
        return "勉強ではない時間つきの予定(生活・授業・睡眠など)は、アプリからは入れられません。必要なときは Claude に頼んでください。時刻のない「やること」なら入れられます。"
    }

    /// データベースに入れる形の時刻("16:30:00")
    var startTimeText: String? { isBlock ? Self.timeText(start) : nil }
    var endTimeText: String? { isBlock && hasEnd ? Self.timeText(end) : nil }
    /// データベースに入れる形のつなぎ先(つながないなら nil と空)
    var goalTitleOrNil: String? { goalTitle.isEmpty ? nil : goalTitle }
    var goalBoxesToSave: [Int] { goalTitle.isEmpty ? [] : goalBoxes.sorted() }

    /// データベースに入れる形の、Anki の種類と枚数。さわっていなければ元のまま(nil なら題名から決まる)
    var ankiTargetsToSave: [AnkiPlanTarget]? {
        let targets = ankiTargets.map(\.target)
        return targets == (originalAnkiTargets ?? []) ? originalAnkiTargets : targets
    }

    /// 科目に合うデッキの種類を1つ足す
    mutating func addAnkiTarget(decks: [String]) {
        let used = Set(ankiTargets.map(\.deck))
        let free = decks.filter { !used.contains($0) }
        let deck = free.first { subject.contains($0) } ?? free.first ?? ""
        ankiTargets.append(AnkiTargetDraft(deck: deck, countText: "", untilZero: false))
    }

    /// 箱を押したとき: その箱を選ぶ・選ぶのをやめる(number は箱に出る番号)
    mutating func toggleGoalBox(_ number: Int) {
        if let index = goalBoxes.firstIndex(of: number) {
            goalBoxes.remove(at: index)
        } else {
            goalBoxes.append(number)
            goalBoxes.sort()
        }
    }

    var noteOrNil: String? {
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func timeText(_ date: Date) -> String {
        let minutes = DayKey.minutesOfDay(date)
        return String(format: "%02d:%02d:00", minutes / 60, minutes % 60)
    }

    /// 時刻を手で足す区間の、はじめの時刻(予定の時刻。無ければ今から1時間前〜今)
    func newSessionRange(now: Date = Date()) -> (start: Date, end: Date) {
        if isBlock {
            let end = hasEnd ? end : start.addingTimeInterval(3600)
            if end > start { return (start, end) }
        }
        return (now.addingTimeInterval(-3600), now)
    }

    /// 元の予定に、入力した内容を当てはめる
    func applied(to item: PlanItem) -> PlanItem {
        var item = item
        item.kind = isBlock ? "block" : "task"
        item.startTime = startTimeText
        item.endTime = endTimeText
        item.title = trimmedTitle
        item.subject = subject
        item.note = noteOrNil
        item.weekGoalTitle = goalTitleOrNil
        item.weekGoalBoxes = goalBoxesToSave
        item.ankiTargets = ankiTargetsToSave
        return item
    }
}

/// Anki の種類と枚数 1 つ分の入力
struct AnkiTargetDraft: Identifiable, Equatable {
    var id = UUID()
    /// デッキの名前("" = 全部)
    var deck: String
    /// 枚数の入力欄
    var countText: String
    /// 残りが 0 になるまで
    var untilZero: Bool
    /// カードが決まっているもの(Claude が入れる)。ここでは直さず、そのまま残す
    var fixed: AnkiPlanTarget? = nil

    /// 枚数(1〜999)。空・読めないときは nil
    var count: Int? {
        Int(countText.trimmingCharacters(in: .whitespaces)).flatMap { (1...999).contains($0) ? $0 : nil }
    }

    init(deck: String, countText: String, untilZero: Bool) {
        self.deck = deck
        self.countText = countText
        self.untilZero = untilZero
    }

    init(target: AnkiPlanTarget) {
        self.init(deck: target.deck ?? "", countText: target.count.map(String.init) ?? "", untilZero: target.count == nil)
        if target.cards != nil { fixed = target }
    }

    var target: AnkiPlanTarget {
        fixed ?? AnkiPlanTarget(deck: deck.isEmpty ? nil : deck, count: untilZero ? nil : count)
    }
}

/// 実績の時刻(タイマーの記録 1 区間)を手で直すときの入力
struct SessionDraft: Identifiable, Equatable {
    var id: UUID
    var start: Date
    var end: Date
    /// 元の記録(手で足した区間は nil)
    var base: StudySession?

    init(session: StudySession) {
        id = session.id
        start = session.startedAt
        end = session.endedAt
        base = session
    }

    init(start: Date, end: Date) {
        id = UUID()
        self.start = start
        self.end = end
        base = nil
    }

    /// 秒を切り捨てた時刻(画面は分までなので、さわっていない区間の秒は元のまま残す)
    private static func sameMinute(_ a: Date, _ b: Date) -> Bool {
        Int(a.timeIntervalSince1970 / 60) == Int(b.timeIntervalSince1970 / 60)
    }

    /// 保存する形。題名・科目は元の記録のまま(手で足した区間は、予定から)
    func session(item: PlanItem) -> StudySession {
        if let base {
            // 画面で分を変えていなければ、元の秒まで同じ時刻を使う(さわっていない区間を「直した」にしない)
            let s = Self.sameMinute(start, base.startedAt) ? base.startedAt : start
            let e = Self.sameMinute(end, base.endedAt) ? base.endedAt : end
            return base.with(startedAt: s, endedAt: e)
        }
        return StudySession(id: id, itemId: item.id, itemDate: item.date, title: item.title, subject: item.subject,
                            startedAt: start, endedAt: end, endReason: "stop")
    }

    /// 保存できない理由(問題なければ nil)
    static func problem(_ drafts: [SessionDraft]) -> String? {
        for (i, d) in drafts.enumerated() {
            if d.end <= d.start { return "実績の時刻 \(i + 1) つ目: 終了は開始より後にしてください。" }
            if d.end.timeIntervalSince(d.start) > 24 * 3600 { return "実績の時刻 \(i + 1) つ目: 24 時間より長くはできません。" }
        }
        return nil
    }
}
