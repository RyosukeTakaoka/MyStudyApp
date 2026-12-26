import SwiftUI
import WidgetKit

// 新しいデザインのウィジェット:
//   今日の終わり(小・中・iPad の特大・ロック画面) / いま(小) / 今週の予定と実際(大)

// MARK: - データ

struct PaceEntry: TimelineEntry {
    let date: Date
    let dayKey: String
    let pace: DayPace
    let studied: Int
    let target: Int
    let records: [PaceWidgetSnapshot.Record]
    let week: WeekPace?
    let running: RunningTimer?
    let hasData: Bool

    var nowMinute: Int { DayKey.minutesOfDay(date) }
    /// いまの予定(タイマーが動いている予定が先)
    var current: DayPace.Entry? {
        pace.entries.first { $0.state == .running } ?? pace.entries.first { $0.state == .paused }
            ?? pace.entries.first { $0.state == .waiting && $0.start <= nowMinute && nowMinute < $0.end }
    }
    var next: DayPace.Entry? { pace.entries.first { $0.state == .waiting && $0.start > nowMinute && $0.id != current?.id } }
    /// いまの予定が、あと何分か
    var restMinutes: Int? { current.map { max(0, $0.end - nowMinute) } }

    static func sample(date: Date) -> PaceEntry {
        let key = DayKey.today(now: date), now = min(max(DayKey.minutesOfDay(date), 600), 1100)
        func item(_ start: Int, _ end: Int, _ title: String, _ subject: String, done: Bool = false) -> PlanItem {
            PlanItem(id: UUID(), date: key, kind: "block", startTime: TimeOfDay.text(start), endTime: TimeOfDay.text(end), title: title,
                     subject: subject, sortOrder: 0, source: "claude", done: done, doneAt: nil, actualMinutes: done ? 30 : nil, note: nil)
        }
        let items = [item(now - 100, now - 60, "単語", "英語", done: true), item(now - 47, now + 43, "英語リーディング", "英語"),
                     item(now + 60, now + 150, "ゼミ資料", "学校"), item(now + 170, now + 300, "アプリ開発", "その他")]
        let monday = DayKey.mondayOfWeek(key)
        let days = [(360, 330), (300, 310), (360, 280), (300, 270), (360, 300), (240, 200), (240, 200)].enumerated().map { offset, day in
            let dayKey = DayKey.adding(offset, to: monday)
            return WeekPace.Day(dayKey: dayKey, planned: day.0, actual: dayKey < key ? day.1 : (dayKey == key ? 222 : 0))
        }
        let sofar = days.filter { $0.dayKey < key }.reduce(250) { $0 + $1.planned }
        let nowDate = DayKey.date(dayKey: key, minutes: now) ?? date
        let timer = RunningTimer(itemId: items[1].id, title: items[1].title, subject: "英語", startedAt: nowDate.addingTimeInterval(-42 * 60),
                                 plannedEnd: nil, isAuto: false, itemDate: key)
        return PaceEntry(date: date, dayKey: key,
                         pace: DayPace.compute(items: items, dayKey: key, now: nowDate, timers: [timer], target: now + 300),
                         studied: 222, target: 360,
                         records: [.init(start: now - 98, end: now - 62, subject: "英語"), .init(start: now - 42, end: now, subject: "英語")],
                         week: WeekPace(weekStart: monday, days: days, plannedSoFar: sofar), running: nil, hasData: true)
    }
}

struct PaceProvider: TimelineProvider {
    func placeholder(in context: Context) -> PaceEntry { .sample(date: Date()) }

    func getSnapshot(in context: Context, completion: @escaping (PaceEntry) -> Void) {
        let entry = Reader().entry(at: Date())
        completion(context.isPreview && !entry.hasData ? .sample(date: Date()) : entry)
    }

    /// 終わる時刻は、始めていない・一時停止のあいだ少しずつおそくなるので、10分ごとの表示も用意しておく
    func getTimeline(in context: Context, completion: @escaping (Timeline<PaceEntry>) -> Void) {
        let reader = Reader()
        let now = Date()
        let day = reader.snapshot.day(DayKey.today(now: now))
        let changes = WidgetTimeline.refreshDates(items: day.items, dayKey: DayKey.today(now: now), now: now)
        let steps = (1...36).map { now.addingTimeInterval(TimeInterval($0 * 600)) }.filter { $0 < changes.last ?? .distantFuture }
        completion(Timeline(entries: (Set(changes + steps).sorted() + []).reduce(into: [reader.entry(at: now)]) { $0.append(reader.entry(at: $1)) },
                            policy: .atEnd))
    }

    /// 共有の場所から1回だけ読んで、いろいろな時刻の表示を作る
    private struct Reader {
        let snapshot = SharedStore.readSnapshot()
        let shared = PaceWidgetStore.read()
        let timers = TimerWidgetKind.savedTimers()
        let prefs = DayGoalPrefs.load()

        func entry(at date: Date) -> PaceEntry {
            let key = DayKey.today(now: date)
            let day = snapshot.day(key)
            let studied = day.items.filter { $0.isStudy && !$0.isSleep }.reduce(0) { sum, item in
                if let running = timers.first(where: { $0.itemId == item.id }) { return sum + Int(running.displaySeconds(now: date) / 60) }
                return sum + max(0, item.actualMinutes ?? 0)
            }
            var records = shared.dayKey == key ? shared.records : []
            for timer in timers where !timer.isPaused && DayKey.today(now: timer.startedAt) == key {
                records.append(.init(start: DayKey.minutesOfDay(timer.startedAt), end: DayKey.minutesOfDay(date), subject: timer.subject))
            }
            return PaceEntry(date: date, dayKey: key,
                             pace: DayPace.compute(items: day.items, dayKey: key, now: date, timers: timers, target: prefs.targetEnd(on: key)),
                             studied: studied, target: day.targetMinutes ?? prefs.dailyMinutes ?? DayInfo.defaultTargetMinutes(for: key),
                             records: records, week: shared.week.flatMap { $0.weekStart == DayKey.mondayOfWeek(key) ? $0 : nil },
                             running: timers.first { !$0.isPaused } ?? timers.first, hasData: !snapshot.days.isEmpty)
        }
    }
}

// MARK: - ウィジェット

struct DayEndWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "DayEndWidget", provider: PaceProvider()) { entry in
            PaceFrame(entry: entry) { DayEndView(entry: entry) }
        }
        .configurationDisplayName("今日の終わり")
        .description("このままなら、今日が何時に終わるかを出します。")
        .supportedFamilies([.systemSmall, .systemMedium, .systemExtraLarge, .accessoryCircular, .accessoryRectangular])
    }
}

struct NowWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "NowWidget", provider: PaceProvider()) { entry in
            PaceFrame(entry: entry) { NowView(entry: entry) }
        }
        .configurationDisplayName("いま")
        .description("いまの予定と、のこりの時間を出します。")
        .supportedFamilies([.systemSmall])
    }
}

struct WeekPaceWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "WeekPaceWidget", provider: PaceProvider()) { entry in
            PaceFrame(entry: entry) { WeekView(entry: entry) }
        }
        .configurationDisplayName("今週の予定と実際")
        .description("今週の予定のうち、どれだけできているかを棒グラフで出します。")
        .supportedFamilies([.systemLarge])
    }
}

/// 背景と、まだデータが無いときの文
private struct PaceFrame<Content: View>: View {
    let entry: PaceEntry
    @ViewBuilder let content: () -> Content

    var body: some View {
        Group {
            if entry.hasData {
                content()
            } else {
                Text("アプリを開いてログインしてください").font(.caption).foregroundStyle(Theme.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .themedWidget()
    }
}

extension View {
    /// ウィジェットを、アプリの「画面の明るさ」と同じ色にする
    func themedWidget() -> some View { modifier(ThemedWidget()) }

    /// ダイナミックアイランドは、いつも黒なので、中の色もダークにそろえる
    func onIsland() -> some View { environment(\.colorScheme, .dark) }
}

private struct ThemedWidget: ViewModifier {
    @Environment(\.colorScheme) private var device

    func body(content: Content) -> some View {
        let scheme = AppAppearance.current.scheme(device: device)
        content
            .environment(\.colorScheme, scheme)
            .containerBackground(for: .widget) { Theme.card.environment(\.colorScheme, scheme) }
    }
}

// MARK: - 今日の終わり

private struct DayEndView: View {
    let entry: PaceEntry
    @Environment(\.widgetFamily) private var family

    private var end: String { entry.pace.projectedEnd.map(ClockText.text) ?? "—" }
    private var late: Int { entry.pace.lateMinutes ?? 0 }
    private var lateText: String {
        guard entry.pace.projectedEnd != nil else { return entry.pace.isFinished ? "今日は終わり" : "予定なし" }
        return late == 0 ? "目標どおり" : "\(NowNext.durationText(abs(late)))\(late > 0 ? "おそい" : "はやい")"
    }

    var body: some View {
        switch family {
        case .accessoryCircular:
            VStack(spacing: 0) {
                Text("終わり").font(.system(size: 10))
                Text(end).font(.system(size: 17, weight: .bold)).monospacedDigit().minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { AccessoryWidgetBackground() }
            .clipShape(Circle())
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 2) {
                if let current = entry.current {
                    Text("\(current.item.title) あと\(NowNext.durationText(entry.restMinutes ?? 0))").font(.system(size: 15, weight: .bold)).lineLimit(1)
                }
                Text(entry.next.map { "次 \($0.item.title) \(ClockText.text($0.start))" } ?? "終わり \(end)").font(.system(size: 13)).lineLimit(1)
                if entry.current == nil { Text(lateText).font(.system(size: 13)) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        case .systemMedium:
            medium
        case .systemExtraLarge:
            extraLarge
        default:
            VStack(alignment: .leading, spacing: 4) {
                Text("今日の終わり").font(.system(size: 12)).foregroundStyle(Theme.secondary)
                Spacer(minLength: 0)
                Text(end).font(.system(size: 42, weight: .bold)).tracking(-1).monospacedDigit().minimumScaleFactor(0.6).lineLimit(1)
                    .foregroundStyle(Theme.text)
                Text(lateText).font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.lateColor(late))
                Spacer(minLength: 0)
                Text(studiedText).font(.system(size: 12).monospacedDigit()).foregroundStyle(Theme.secondary)
            }
        }
    }

    private var studiedText: String { "\(ClockText.hours(entry.studied)) / \(ClockText.hours(entry.target))" }

    private var medium: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("予定").foregroundStyle(Theme.secondary)
                Spacer()
                Text("終わり \(end)").fontWeight(.bold).foregroundStyle(Theme.lateColor(late))
            }
            .font(.system(size: 12).monospacedDigit())
            PlanStrip(entry: entry, showsPlan: true).frame(height: 26)
            Text("実際").font(.system(size: 12)).foregroundStyle(Theme.secondary)
            PlanStrip(entry: entry, showsPlan: false).frame(height: 26)
            Spacer(minLength: 0)
            HStack {
                Text(entry.next.map { "次 \($0.item.title) \(ClockText.text($0.start))" } ?? "次の予定はありません").lineLimit(1)
                Spacer()
                Text(studiedText)
            }
            .font(.system(size: 12).monospacedDigit())
            .foregroundStyle(Theme.text)
        }
    }

    private var extraLarge: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(DayKey.displayText(entry.dayKey)).foregroundStyle(Theme.secondary)
                Spacer()
                Text(lateText).fontWeight(.bold).foregroundStyle(Theme.lateColor(late))
            }
            .font(.system(size: 14))
            HStack(alignment: .lastTextBaseline) {
                Text(end).font(.system(size: 72, weight: .bold)).tracking(-2).monospacedDigit().foregroundStyle(Theme.text)
                Text("今日が終わる時刻").font(.system(size: 14)).foregroundStyle(Theme.secondary)
                Spacer()
                Text(studiedText).font(.system(size: 26, weight: .bold)).monospacedDigit().foregroundStyle(Theme.text)
            }
            Text("予定").font(.system(size: 12)).foregroundStyle(Theme.secondary)
            PlanStrip(entry: entry, showsPlan: true).frame(height: 34)
            Text("実際").font(.system(size: 12)).foregroundStyle(Theme.secondary)
            PlanStrip(entry: entry, showsPlan: false).frame(height: 34)
            StripHours(range: StripRange(entry))
            Spacer(minLength: 0)
            HStack {
                if let current = entry.current {
                    Text("いま \(current.item.title) あと\(NowNext.durationText(entry.restMinutes ?? 0))").fontWeight(.bold)
                } else {
                    Text(entry.next.map { "次 \($0.item.title) \(ClockText.text($0.start))" } ?? "").fontWeight(.bold)
                }
                Spacer()
                if let percent = entry.week?.percent { Text("今週 \(percent)%").fontWeight(.bold).foregroundStyle(Color.appDone) }
            }
            .font(.system(size: 15))
            .foregroundStyle(Theme.text)
        }
    }
}

/// 帯に出す時間の範囲(9時〜22時。はみ出す日は広げる)
private struct StripRange {
    let first: Int
    let last: Int

    init(_ entry: PaceEntry) {
        first = min(9 * 60, (entry.pace.entries.map(\.plannedStart) + entry.records.map(\.start)).min() ?? 540) / 60 * 60
        last = (max(22 * 60, (entry.pace.entries.map(\.end) + entry.records.map(\.end)).max() ?? 1320) + 59) / 60 * 60
    }

    func x(_ minute: Int, _ width: CGFloat) -> CGFloat { width * CGFloat(minute - first) / CGFloat(last - first) }
}

private struct PlanStrip: View {
    let entry: PaceEntry
    let showsPlan: Bool

    var body: some View {
        let range = StripRange(entry)
        GeometryReader { geometry in
            let width = geometry.size.width
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 7).fill(Theme.bg)
                if showsPlan {
                    ForEach(entry.pace.entries) { item in
                        RoundedRectangle(cornerRadius: 5)
                            .strokeBorder(item.id == entry.current?.id ? Color.appLink : Theme.dim, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                            .frame(width: max(4, range.x(item.plannedEnd, width) - range.x(item.plannedStart, width) - 1))
                            .offset(x: range.x(item.plannedStart, width))
                    }
                } else {
                    ForEach(entry.records.indices, id: \.self) { index in
                        let record = entry.records[index]
                        RoundedRectangle(cornerRadius: 5)
                            .fill(SubjectStyle.color(for: record.subject))
                            .frame(width: max(3, range.x(record.end, width) - range.x(record.start, width) - 1))
                            .offset(x: range.x(record.start, width))
                    }
                }
                Rectangle().fill(Color.appNow).frame(width: 2).offset(x: range.x(entry.nowMinute, width) - 1)
            }
            .clipShape(RoundedRectangle(cornerRadius: 7))
        }
        .accessibilityHidden(true)
    }
}

private struct StripHours: View {
    let range: StripRange

    var body: some View {
        HStack {
            ForEach(0..<6, id: \.self) { index in
                Text("\((range.first + (range.last - range.first) * index / 5) / 60)")
                if index < 5 { Spacer() }
            }
        }
        .font(.system(size: 11).monospacedDigit())
        .foregroundStyle(Theme.dim)
    }
}

// MARK: - いま

private struct NowView: View {
    let entry: PaceEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(entry.current == nil ? "次" : "いま").font(.system(size: 12)).foregroundStyle(Theme.secondary)
            if let current = entry.current {
                Text(current.item.title).font(.system(size: 20, weight: .bold)).lineLimit(3).minimumScaleFactor(0.7).foregroundStyle(Theme.text)
                Spacer(minLength: 0)
                Text("あと\(NowNext.durationText(entry.restMinutes ?? 0))").font(.system(size: 15, weight: .bold)).monospacedDigit()
                    .foregroundStyle(SubjectStyle.color(for: current.item.displaySubject))
                ThinBar(value: Double(current.plannedMinutes - (entry.restMinutes ?? 0)) / Double(max(1, current.plannedMinutes)),
                        color: SubjectStyle.color(for: current.item.displaySubject))
            } else if let next = entry.next {
                Text(next.item.title).font(.system(size: 20, weight: .bold)).lineLimit(3).minimumScaleFactor(0.7).foregroundStyle(Theme.text)
                Spacer(minLength: 0)
                Text("\(ClockText.text(next.start))から").font(.system(size: 15, weight: .bold)).foregroundStyle(Color.appNow)
            } else {
                Text("のこりの予定は\nありません").font(.system(size: 16, weight: .bold)).foregroundStyle(Theme.text)
            }
        }
    }
}

// MARK: - 今週

private struct WeekView: View {
    let entry: PaceEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("今週").font(.system(size: 13)).foregroundStyle(Theme.secondary)
                Spacer()
                if let percent = entry.week?.percent {
                    Text("\(percent)%").font(.system(size: 30, weight: .bold)).foregroundStyle(percent >= 80 ? Color.appDone : Color.appNow)
                }
            }
            if let week = entry.week {
                PaceBars(pace: week, today: entry.dayKey)
                Text("このままなら週の終わりに \(Int((Double(week.projected) / 60).rounded()))時間")
                    .font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.text)
            } else {
                Text("アプリを開くと、今週の予定と実際が出ます。").font(.system(size: 13)).foregroundStyle(Theme.secondary)
            }
        }
    }
}
