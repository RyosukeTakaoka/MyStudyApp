import SwiftUI

/// 週の画面: 「今週は予定の87%を実際にできています」と、予定(灰色)・実際(青)の棒グラフ。
/// グラフを左右にスワイプすると、週が変わる。棒をタップすると、その日の中身がグラフの下に出る
struct WeekPaceView: View {
    let dayStore: DayStore
    @State private var weekStart: String
    @State private var pace: WeekPace?
    /// 棒の中身に使う、その週の予定
    @State private var items: [PlanItem] = []
    /// タップした日(nil なら、中身は出さない)
    @State private var selectedDay: String?
    @State private var showsPlanActual = false
    /// 棒と数字の動き(false のあいだは、動きが始まる前の形)
    @State private var shown = !OpenMotion.shared.willPlay(.plans)
    /// スワイプで出ていく前の週(左右どちらへ出るか)
    @State private var leaving: (pace: WeekPace, side: CGFloat)?
    @State private var leaves = false
    /// スワイプで変えたばかりか(読み終わったら、棒を伸ばす)
    @State private var growsAfterLoad = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(dayStore: DayStore) {
        self.dayStore = dayStore
        _weekStart = State(initialValue: DayKey.mondayOfWeek(dayStore.today))
    }

    private var isThisWeek: Bool { weekStart == DayKey.mondayOfWeek(dayStore.today) }

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("\(DayKey.monthDayText(weekStart))〜\(DayKey.monthDayText(DayKey.adding(6, to: weekStart)))")
                            .monospacedDigit()
                            .id(weekStart)
                            .transition(.opacity)
                        Spacer()
                        arrow("chevron.left", "前の週", -7)
                        arrow("chevron.right", "次の週", 7)
                    }
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.secondary)
                    if let pace {
                        title(pace)
                        if let text = pace.overText {
                            Pill(text: text)
                                .scaleEffect(shown ? 1 : 0.4)
                                .opacity(shown ? 1 : 0)
                                .animation(shown && !reduceMotion ? .pop().delay(0.9) : nil, value: shown)
                        }
                    }
                }
                if let pace {
                    chart(pace) { select($0, proxy: proxy) }
                        .id(Self.chartID)
                    if let selectedDay, let day = pace.days.first(where: { $0.dayKey == selectedDay }) {
                        WeekDayDetail(day: day, lines: WeekPace.lines(items: items, on: selectedDay), today: dayStore.today) {
                            select(selectedDay, proxy: proxy)
                        }
                        .transition(.opacity)
                    }
                    VStack(spacing: 12) {
                        ValueRow(title: isThisWeek ? "今週の予定" : "この週の予定", value: NowNext.durationText(pace.planned), valueColor: Theme.text)
                        ValueRow(title: isThisWeek ? "ここまでの実際" : "実際", value: NowNext.durationText(pace.actual), valueColor: Theme.text)
                        if isThisWeek, pace.plannedSoFar > 0 {
                            ValueRow(title: "このペースなら、今週は", value: hoursText(pace.projected), valueColor: Theme.text)
                        }
                    }
                    .card()
                    Button("日ごと・科目ごとに見る") { showsPlanActual = true }
                        .buttonStyle(OutlineButtonStyle())
                        .disabled(dayStore.sampleSessions != nil)
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 60)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        }
        .task(id: "\(weekStart)|\(dayStore.lastSyncSucceededAt?.timeIntervalSince1970 ?? 0)") { await load() }
        .playsOpenMotion(.plans, shown: $shown)
        .refreshable { await load() }
        .sheet(isPresented: $showsPlanActual) { PlanActualView(weekStart: weekStart) }
    }

    private func arrow(_ icon: String, _ label: String, _ days: Int) -> some View {
        Button { move(days) } label: {
            Image(systemName: icon).font(.system(size: 15, weight: .semibold)).frame(width: 44, height: 44)
                .background(Theme.card, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private static let chartID = "week-chart"

    /// 棒をタップしたとき。同じ日をもう一度タップすると、閉じる
    private func select(_ dayKey: String, proxy: ScrollViewProxy) {
        UISelectionFeedbackGenerator().selectionChanged()
        let opens = selectedDay != dayKey
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) {
            selectedDay = opens ? dayKey : nil
            // グラフを上に寄せて、棒と中身がいっしょに見えるようにする
            if opens { proxy.scrollTo(Self.chartID, anchor: .top) }
        }
    }

    private func chart(_ pace: WeekPace, onTapDay: @escaping (String) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ZStack {
                PaceBars(pace: pace, today: dayStore.today, barWidth: 16, isShown: shown,
                         selectedDay: selectedDay, onTapDay: onTapDay)
                    .opacity(leaving == nil || shown ? 1 : 0)
                if let leaving {
                    PaceBars(pace: leaving.pace, today: dayStore.today, barWidth: 16)
                        .offset(x: leaves ? leaving.side * 120 : 0)
                        .opacity(leaves ? 0 : 1)
                        .accessibilityHidden(true)
                }
            }
            .frame(height: 224)
            HStack(spacing: 14) {
                legend("予定") { RoundedRectangle(cornerRadius: 3).fill(Theme.dim.opacity(0.55)) }
                legend("実際") { RoundedRectangle(cornerRadius: 3).fill(Color.appBlue) }
                legend("のびた分") { RoundedRectangle(cornerRadius: 3).fill(Color.appNow) }
            }
            .font(.system(size: 12))
            .foregroundStyle(Theme.soft)
            Text("棒をタップでその日の中身、左右にスワイプで週が変わります")
                .font(.system(size: 12)).foregroundStyle(Theme.secondary)
                .lineLimit(1).minimumScaleFactor(0.7)
        }
        .card(padding: EdgeInsets(top: 16, leading: 16, bottom: 16, trailing: 16))
        .contentShape(Rectangle())
        .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { value in
            // 横に大きく動かしたときだけ(上下のスクロールとまちがえないように)
            guard abs(value.translation.width) > 50, abs(value.translation.width) > abs(value.translation.height) * 1.5 else { return }
            move(value.translation.width < 0 ? 7 : -7)
        })
    }

    private func legend(_ text: String, @ViewBuilder mark: () -> some View) -> some View {
        HStack(spacing: 4) {
            mark().frame(width: 12, height: 12)
            Text(text).lineLimit(1).fixedSize()
        }
    }

    /// 週を変える。いまの棒は横へ出ていき、新しい棒が下から伸びる
    private func move(_ days: Int) {
        selectedDay = nil
        if !reduceMotion, let pace {
            leaving = (pace, days > 0 ? -1 : 1)
            leaves = false
            shown = false
            growsAfterLoad = true
            withAnimation(.easeOut(duration: 0.35)) { leaves = true }
        }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.3)) { weekStart = DayKey.adding(days, to: weekStart) }
    }

    @ViewBuilder
    private func title(_ pace: WeekPace) -> some View {
        if let percent = pace.percent {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 0) {
                    Text(isThisWeek ? "今週は予定の " : "この週は予定の ")
                    RollingText(text: "\(percent)%", size: 22, isShown: shown).foregroundStyle(Color.appDone)
                    Text(" を")
                }
                Text(isThisWeek ? "実際にできています" : "実際にできました")
            }
            .font(.system(size: 22, weight: .bold))
            .foregroundStyle(Theme.text)
            .accessibilityElement(children: .combine)
        } else if pace.planned > 0 {
            Text("予定は\(hoursText(pace.planned))です").headline()
        } else {
            Text("この週の予定は\nまだありません").headline()
        }
    }

    private func hoursText(_ minutes: Int) -> String { "\(Int((Double(minutes) / 60).rounded()))時間" }

    private func load() async {
        let start = weekStart
        let items = await dayStore.items(from: start, to: DayKey.adding(6, to: start))
        guard start == weekStart else { return }
        self.items = items
        pace = WeekPace.build(items: items, weekStart: start, now: Date())
        guard growsAfterLoad else { return }
        // 前の週が出ていってから、新しい棒を伸ばす
        try? await Task.sleep(for: .milliseconds(260))
        guard start == weekStart else { return }
        growsAfterLoad = false
        leaving = nil
        shown = true
    }
}

/// 棒グラフでタップした日の中身: 予定・実際・のびた分と、その日の勉強の予定の一覧
private struct WeekDayDetail: View {
    let day: WeekPace.Day
    let lines: [WeekPace.Line]
    let today: String
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(DayKey.displayText(day.dayKey)).font(.system(size: 17, weight: .bold)).foregroundStyle(Theme.text)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Button(action: onClose) {
                    Image(systemName: "xmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.soft)
                        .frame(width: 30, height: 30)
                        .background(Theme.raised, in: Circle())
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("この日の中身を閉じる")
                .padding(-7)
            }
            ValueRow(title: "予定", value: NowNext.durationText(day.planned), valueColor: Theme.text)
            if day.dayKey <= today || day.actual > 0 {
                ValueRow(title: "実際", value: actualText, valueColor: Theme.text)
                if let over = day.over, over > 0 {
                    ValueRow(title: "そのうち、のびた分", value: NowNext.durationText(over), valueColor: .appNow)
                }
            }
            if lines.isEmpty {
                Text("この日は、時間を決めた勉強の予定がありません。").note()
            } else {
                Theme.line.frame(height: 0.5)
                ForEach(lines) { row($0) }
            }
        }
        .card()
    }

    private var actualText: String {
        let text = NowNext.durationText(day.actual)
        guard day.planned > 0 else { return text }
        return "\(text)(予定の\(Int((Double(day.actual) / Double(day.planned) * 100).rounded()))%)"
    }

    private func row(_ line: WeekPace.Line) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(line.item.startMinutes.map(TimeOfDay.text) ?? "—")
                .font(.system(size: 13).monospacedDigit()).foregroundStyle(Theme.secondary)
                .frame(width: 40, alignment: .leading)
            VStack(alignment: .leading, spacing: 3) {
                Text(line.item.title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(detail(line)).foregroundStyle(Theme.secondary)
                    if line.over > 0 {
                        Text("+\(NowNext.durationText(line.over))").fontWeight(.semibold).foregroundStyle(Color.appNow)
                            .fixedSize()
                    }
                }
                .font(.system(size: 13).monospacedDigit())
            }
            Spacer(minLength: 0)
            SubjectTag(subject: line.item.displaySubject)
        }
        .accessibilityElement(children: .combine)
    }

    /// 「予定60分・実際87分」。まだ時間が来ていない予定は、予定だけ
    private func detail(_ line: WeekPace.Line) -> String {
        let planned = line.planned > 0 ? "予定\(NowNext.durationText(line.planned))" : "予定の長さなし"
        if line.actual > 0 { return "\(planned)・実際\(NowNext.durationText(line.actual))" }
        if line.item.done { return "\(planned)・できた(時間の記録なし)" }
        let isOver = day.dayKey < today || (day.dayKey == today && (line.item.endMinutes ?? .max) <= DayKey.minutesOfDay(Date()))
        return isOver ? "\(planned)・記録なし" : planned
    }
}

/// 月の画面: このペースなら、いつ終わるか
struct MonthPaceView: View {
    let dayStore: DayStore
    let planStore: PlanBoardStore
    @State private var month: String
    @State private var pace: MonthPace?

    init(dayStore: DayStore, planStore: PlanBoardStore) {
        self.dayStore = dayStore
        self.planStore = planStore
        _month = State(initialValue: CalendarMath.monthStart(of: dayStore.today))
    }

    private var isThisMonth: Bool { month == CalendarMath.monthStart(of: dayStore.today) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(CalendarMath.monthTitle(month))
                    Spacer()
                    arrow("chevron.left", "前の月", -1)
                    arrow("chevron.right", "次の月", 1)
                }
                .font(.system(size: 13))
                .foregroundStyle(Theme.secondary)
                if let pace {
                    summary(pace)
                    if pace.weeks.contains(where: { $0.planned > 0 || $0.actual > 0 }) { weeks(pace) }
                    if isThisMonth { catchUp(pace) }
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 60)
                }
                ForEach(terms) { term in
                    TermPlanView(term: term).padding(.top, 10)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(maxWidth: 820)
            .frame(maxWidth: .infinity)
        }
        .task(id: "\(month)|\(dayStore.lastSyncSucceededAt?.timeIntervalSince1970 ?? 0)") {
            let key = month
            let items = await dayStore.items(from: key, to: CalendarMath.monthEnd(key))
            guard key == month else { return }
            pace = MonthPace.build(items: items, monthOf: key, now: Date())
        }
    }

    /// この月にかかっている期間の計画
    private var terms: [TermPlan] {
        planStore.terms.filter { $0.startDate <= CalendarMath.monthEnd(month) && $0.endDate >= month }
    }

    private func arrow(_ icon: String, _ label: String, _ value: Int) -> some View {
        Button {
            pace = nil
            month = CalendarMath.addingMonths(value, to: month)
        } label: {
            Image(systemName: icon).frame(width: 40, height: 32)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    @ViewBuilder
    private func summary(_ pace: MonthPace) -> some View {
        let planned = pace.weeks.reduce(0) { $0 + $1.planned }
        if planned == 0 {
            Text("この月の予定は\nまだありません").headline()
        } else if isThisMonth, let finish = pace.finish {
            (Text("このペースなら\n") + Text(DayKey.monthDayText(finish)).foregroundStyle(pace.lateDays > 0 ? Color.appNow : Color.appDone)
                + Text("に終わります")).headline()
            Text(pace.lateDays > 0
                 ? "予定していたのは\(DayKey.monthDayText(pace.last))です。\(pace.lateDays)日おくれています。"
                 : "今月の予定は、\(DayKey.monthDayText(pace.last))までに終わるペースです。").note()
        } else if pace.last < dayStore.today {
            let percent = Int((Double(pace.actual) / Double(planned) * 100).rounded())
            Text("この月は予定の\n\(percent)%をできました").headline()
        } else {
            Text("この月の予定は\n\(planned / 60)時間です").headline()
        }
    }

    private func weeks(_ pace: MonthPace) -> some View {
        let top = Double(max(60, pace.weeks.map { max($0.planned, $0.actual) }.max() ?? 60))
        return VStack(alignment: .leading, spacing: 12) {
            Text(terms.count == 1 ? "期間の計画  \(terms[0].title)" : "週ごとの予定と実際")
                .font(.system(size: 13)).foregroundStyle(Theme.secondary)
            ForEach(pace.weeks) { week in
                HStack(spacing: 10) {
                    Text("第\(week.number)週").font(.system(size: 12)).foregroundStyle(Theme.secondary).frame(width: 40, alignment: .leading)
                    GeometryReader { geometry in
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 6)
                                .strokeBorder(Theme.dim, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                                .frame(width: max(0, geometry.size.width * Double(week.planned) / top))
                            RoundedRectangle(cornerRadius: 6)
                                .fill(Color.appBlue)
                                .frame(width: max(0, geometry.size.width * Double(week.actual) / top))
                        }
                    }
                    .frame(height: 22)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("第\(week.number)週 予定\(NowNext.durationText(week.planned)) 実際\(NowNext.durationText(week.actual))")
            }
        }
        .card()
    }

    @ViewBuilder
    private func catchUp(_ pace: MonthPace) -> some View {
        if pace.lateDays > 0, pace.extraPerDay > 0 {
            VStack(alignment: .leading, spacing: 8) {
                Text("間に合わせるには").font(.system(size: 13)).foregroundStyle(Theme.secondary)
                HStack(alignment: .firstTextBaseline) {
                    Text("1日あたり").font(.system(size: 14, weight: .bold))
                    Text("+\(pace.extraPerDay)分").font(.system(size: 26, weight: .bold)).foregroundStyle(Color.appNow)
                    Text("ふやす").font(.system(size: 14, weight: .bold))
                }
                if let cut = pace.cut {
                    Text("または \(cut.subject)の予定を\(cut.count)つ減らす").note()
                }
            }
            .card()
        }
    }
}
