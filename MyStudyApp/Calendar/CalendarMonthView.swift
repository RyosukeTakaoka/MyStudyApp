import SwiftUI

/// 月のカレンダー(月曜はじまり)。日ごとに「目標より何分おそく終わったか」か「できた数」を出す
struct CalendarMonthView: View {
    let store: DayStore
    /// 日付が押されたとき(その日の「日」の画面を開く)
    let onSelect: (String) -> Void

    @State private var monthStart: String
    @State private var items: [PlanItem] = []
    @State private var results: [String: DayResult] = [:]
    @State private var isLoading = false
    /// true = できた数、false = おくれた分
    @AppStorage("calendar.showsDone") private var showsDone = false

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 5), count: 7)

    init(store: DayStore, onSelect: @escaping (String) -> Void) {
        self.store = store
        self.onSelect = onSelect
        _monthStart = State(initialValue: CalendarMath.monthStart(of: store.selectedDate))
    }

    var body: some View {
        let stats = CalendarMath.stats(items)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 14) {
                    Text(CalendarMath.monthTitle(monthStart)).foregroundStyle(Theme.secondary)
                    if isLoading { ProgressView().controlSize(.small) }
                    Spacer()
                    Button { monthStart = CalendarMath.addingMonths(-1, to: monthStart) } label: {
                        Image(systemName: "chevron.left").frame(width: 40, height: 32)
                    }
                    .accessibilityLabel("前の月")
                    Button { monthStart = CalendarMath.addingMonths(1, to: monthStart) } label: {
                        Image(systemName: "chevron.right").frame(width: 40, height: 32)
                    }
                    .accessibilityLabel("次の月")
                }
                .font(.system(size: 13))
                .foregroundStyle(Theme.secondary)
                .buttonStyle(.plain)

                Text(showsDone ? "できた数を\n日ごとに見る" : "おくれた分を\n日ごとに見る").headline()

                Picker("出すもの", selection: $showsDone) {
                    Text("おくれた分").tag(false)
                    Text("できた数").tag(true)
                }
                .pickerStyle(.segmented)

                LazyVGrid(columns: columns, spacing: 5) {
                    ForEach(WeekGoal.weekdayNames, id: \.self) { day in
                        Text(day).font(.system(size: 11)).foregroundStyle(Theme.secondary).padding(.bottom, 4)
                    }
                    ForEach(Array(CalendarMath.mondayGrid(monthStart: monthStart).enumerated()), id: \.offset) { _, key in
                        if let key { cell(key, stat: stats[key]) } else { Color.clear.frame(height: 50) }
                    }
                }
                if !showsDone {
                    HStack(spacing: 14) {
                        Text("予定どおり").foregroundStyle(Color.appGreen)
                        Text("少しおそい").foregroundStyle(Color.appYellow)
                        Text("かなりおそい").foregroundStyle(Color.appRed)
                    }
                    .font(.system(size: 12))
                    Text("数字は、目標より何分おそく終わったかです。「途中」は、予定の半分より多くをのこして終えた日です。日付を押すと、その日のカレンダー(日)が開きます。").note()
                }
                summary(stats: stats)
            }
            .padding(.horizontal, 20)
            .padding(.top, 10)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .task(id: "\(monthStart)|\(store.lastSyncSucceededAt?.timeIntervalSince1970 ?? 0)") { await load() }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        let month = monthStart, end = CalendarMath.monthEnd(month)
        let loaded = await store.items(from: month, to: end)
        guard month == monthStart else { return }
        items = loaded
        // 終わった日だけ計算する(今日は、まだ途中なので出さない)
        let last = min(end, DayKey.adding(-1, to: store.today))
        guard last >= month else { results = [:]; return }
        let sessions = await store.records(from: month, to: last)
        guard month == monthStart else { return }
        let prefs = DayGoalStore.shared.prefs
        var next: [String: DayResult] = [:]
        for key in DayKey.keys(from: month, to: last) {
            next[key] = DayResult.compute(dayKey: key, items: loaded.filter { $0.date == key }, sessions: sessions,
                                          target: prefs.targetEnd(on: key))
        }
        results = next
    }

    private func cell(_ key: String, stat: DayStat?) -> some View {
        let isToday = key == store.today
        let label = showsDone ? doneLabel(stat) : lateLabel(key)
        return Button { onSelect(key) } label: {
            VStack(alignment: .leading, spacing: 0) {
                Text("\(Int(key.suffix(2)) ?? 0)")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(isToday ? Theme.text : Theme.secondary)
                Spacer(minLength: 2)
                Text(label.text)
                    .font(.system(size: 11, weight: .bold).monospacedDigit())
                    .foregroundStyle(label.color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 50)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                if isToday || key == store.selectedDate {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(isToday ? Theme.text : Theme.dim, lineWidth: isToday ? 2 : 1)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(DayKey.displayText(key)) \(label.text)")
    }

    private func lateLabel(_ key: String) -> (text: String, color: Color) {
        guard let result = results[key], let late = result.lateMinutes else { return (" ", Theme.dim) }
        if result.stoppedEarly { return ("途中", Theme.secondary) }
        return (late > 0 ? "+\(late)" : "\(late)", Theme.lateColor(late))
    }

    private func doneLabel(_ stat: DayStat?) -> (text: String, color: Color) {
        guard let stat, stat.total > 0 else { return (" ", Theme.dim) }
        return ("\(stat.done)/\(stat.total)", stat.ratio >= 0.8 ? .appGreen : (stat.ratio > 0 ? .appYellow : Theme.secondary))
    }

    /// その月の集計(完了した数・勉強時間・科目ごと)
    private func summary(stats: [String: DayStat]) -> some View {
        let total = stats.values.reduce(DayStat()) { DayStat(total: $0.total + $1.total, done: $0.done + $1.done, minutes: $0.minutes + $1.minutes) }
        return VStack(spacing: 10) {
            ValueRow(title: "この月の勉強時間", value: NowNext.durationText(total.minutes), valueColor: Theme.text)
            ValueRow(title: "できた予定", value: "\(total.done)/\(total.total)")
            ForEach(CalendarMath.minutesBySubject(items)) { row in
                HStack {
                    SubjectTag(subject: row.subject)
                    Spacer()
                    Text(NowNext.durationText(row.minutes)).font(.system(size: 13).monospacedDigit()).foregroundStyle(Theme.secondary)
                }
            }
        }
        .card()
    }
}
