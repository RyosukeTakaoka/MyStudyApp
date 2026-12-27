import Foundation

// 予定のことを、アプリの画面の上に出す知らせ(見た目は PlanBanner.swift)。
//
// 出すのは2つのとき:
// ・予定が始まる時刻になった(休憩・ごはん・勉強など、まだチェックしていない時間つきの予定ぜんぶ)。
//   予定はすき間なく並んでいるので、「終わりました」ではなく「次に何が始まるか」を知らせる(12/27 本人の希望)。
//   前の予定をもうチェックしてあっても出す
// ・Anki の枚数がそろって、予定が自動で完了になった
//
// アプリを閉じているときは、同じ時刻に iPhone のふつうの通知が出る(ReminderPlan.swift)。
// このファイルは、画面にもデータベースにも頼らない、ただの計算です。
struct PlanNotice: Equatable {
    enum Kind { case start, restStart, completed }

    var kind: Kind
    /// 1行目「17:20 休み時間です」「17:35 次の予定です」「予定が完了しました」
    var heading: String
    /// 2行目(予定の題名)
    var title: String
    /// 3行目。始まりなら「17:35まで」、完了なら「つぎ 10:05〜 休憩5分」(無ければ nil)
    var detail: String?

    /// アプリを開き直したとき、これより前に始まった予定は知らせない
    static let lookBack: TimeInterval = 30 * 60

    /// from より後、now までに始まって、まだ終わっていない予定。
    /// アプリを閉じていたあいだにいくつも始まっていたら、いちばん最後に始まったものだけ(同じ時刻ならみんな)
    static func due(items: [PlanItem], from: Date, now: Date) -> [PlanItem] {
        let earliest = max(from, now.addingTimeInterval(-lookBack))
        let started = items.compactMap { item -> (item: PlanItem, start: Date)? in
            guard item.isBlock, !item.done, !item.isSleep, let start = date(of: item, minutes: item.startMinutes),
                  earliest < start, start <= now else { return nil }
            if let end = date(of: item, minutes: item.endMinutes), end <= now { return nil }
            return (item, start)
        }
        guard let last = started.map({ $0.start }).max() else { return [] }
        return started.filter { $0.start == last }.map { $0.item }
    }

    /// 予定が始まる時刻になったときの知らせ
    static func started(_ items: [PlanItem], now: Date) -> PlanNotice? {
        guard let first = items.first, let minutes = first.startMinutes,
              let start = date(of: first, minutes: minutes) else { return nil }
        let isRest = IdleRules.isRestBlock(first)
        let late = Int(now.timeIntervalSince(start) / 60)
        let time = TimeOfDay.text(minutes)
        let heading = late < 1 ? "\(time) \(isRest ? "休み時間です" : "次の予定です")" : "\(time) に始まりました(\(late)分前)"
        return PlanNotice(kind: isRest ? .restStart : .start, heading: heading, title: titleText(items),
                          detail: first.endMinutes.map { "\(TimeOfDay.text($0))まで" })
    }

    /// Anki の枚数がそろって、予定が完了になったときの知らせ
    static func completed(_ done: [PlanItem], items: [PlanItem], now: Date) -> PlanNotice? {
        guard !done.isEmpty else { return nil }
        return PlanNotice(kind: .completed,
                          heading: done.count == 1 ? "予定が完了しました" : "予定が\(done.count)つ完了しました",
                          title: titleText(done), detail: nextText(after: done, items: items, now: now))
    }

    private static func date(of item: PlanItem, minutes: Int?) -> Date? {
        minutes.flatMap { DayKey.date(dayKey: item.date, minutes: $0) }
    }

    private static func titleText(_ items: [PlanItem]) -> String {
        (items.first?.title ?? "") + (items.count > 1 ? "(ほか\(items.count - 1)つ)" : "")
    }

    /// 次にやる予定。まだチェックしていない、今日の時間つきの予定のうち、終わった予定のあと(早く終わったら、今のあと)のもの
    private static func nextText(after ended: [PlanItem], items: [PlanItem], now: Date) -> String? {
        let today = DayKey.today(now: now)
        let nowMinutes = DayKey.minutesOfDay(now)
        let from = min(nowMinutes, ended.filter { $0.date == today }.compactMap(\.endMinutes).max() ?? nowMinutes)
        let endedIds = Set(ended.map(\.id))
        let next = PlanItem.sortedForDisplay(items).first { item in
            guard item.date == today, item.isBlock, !item.done, !endedIds.contains(item.id),
                  let start = item.startMinutes else { return false }
            return start >= from
        }
        guard let next, let start = next.startMinutes else { return nil }
        return "つぎ \(TimeOfDay.text(start))〜 \(next.title)"
    }
}
