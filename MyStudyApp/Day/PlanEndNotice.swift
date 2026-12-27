import Foundation

// 「予定が終わった」ことを、アプリの画面の上に出す知らせ(見た目は PlanBanner.swift)。
//
// 出すのは2つのとき:
// ・終了時刻が来た(まだチェックしていない、時間つきの予定)
// ・Anki の枚数がそろって、予定が自動で完了になった
// 自分でチェックした・完了にした予定では出さない(自分でわかっているので)。
//
// このファイルは、画面にもデータベースにも頼らない、ただの計算です。
struct PlanEndNotice: Equatable {
    enum Kind { case timeUp, completed }

    var kind: Kind
    /// 1行目「終わりの時間です(10:00)」「予定が完了しました」
    var heading: String
    /// 2行目(予定の題名)
    var title: String
    /// 3行目「つぎ 10:05〜 休憩5分」(今日の予定がもう無ければ nil)
    var next: String?

    /// アプリを開き直したとき、これより前に終わった予定は知らせない
    static let lookBack: TimeInterval = 30 * 60

    /// from より後、now までに終了時刻が来た予定。
    /// アプリを閉じていたあいだにいくつも終わっていたら、いちばん最後に終わったものだけ(同じ時刻ならみんな)
    static func due(items: [PlanItem], from: Date, now: Date) -> [PlanItem] {
        let start = max(from, now.addingTimeInterval(-lookBack))
        let ended = items.compactMap { item -> (item: PlanItem, end: Date)? in
            guard item.isBlock, !item.done, !item.isSleep, let end = endDate(of: item),
                  start < end, end <= now else { return nil }
            return (item, end)
        }
        guard let last = ended.map({ $0.end }).max() else { return [] }
        return ended.filter { $0.end == last }.map { $0.item }
    }

    /// 終了時刻が来たときの知らせ
    static func timeUp(_ ended: [PlanItem], items: [PlanItem], now: Date) -> PlanEndNotice? {
        guard let first = ended.first, let end = endDate(of: first), let endMinutes = first.endMinutes else { return nil }
        let late = Int(now.timeIntervalSince(end) / 60)
        let time = TimeOfDay.text(endMinutes)
        return PlanEndNotice(kind: .timeUp,
                             heading: late < 1 ? "終わりの時間です(\(time))" : "\(time) に終わりました(\(late)分前)",
                             title: titleText(ended), next: nextText(after: ended, items: items, now: now))
    }

    /// Anki の枚数がそろって、予定が完了になったときの知らせ
    static func completed(_ done: [PlanItem], items: [PlanItem], now: Date) -> PlanEndNotice? {
        guard !done.isEmpty else { return nil }
        return PlanEndNotice(kind: .completed,
                             heading: done.count == 1 ? "予定が完了しました" : "予定が\(done.count)つ完了しました",
                             title: titleText(done), next: nextText(after: done, items: items, now: now))
    }

    private static func endDate(of item: PlanItem) -> Date? {
        item.endMinutes.flatMap { DayKey.date(dayKey: item.date, minutes: $0) }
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
