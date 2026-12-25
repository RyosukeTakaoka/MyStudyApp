import SwiftUI
import UIKit

// 「カレンダー」タブ。
//   日: 左に予定(点線)、右に実際(ぬりつぶし)。これからの予定は、指でずらして立て直せる
//   月: その日が、目標より何分おそく終わったか
struct CalendarTab: View {
    let store: DayStore
    let timer: StudyTimer
    let planStore: PlanBoardStore
    let ankiStore: AnkiStore
    /// このタブが前に出ているか(出ているときだけ記録を読む)
    let isActive: Bool
    @Binding var showsMonth: Bool

    var body: some View {
        Group {
            if showsMonth {
                CalendarMonthView(store: store) { key in
                    store.select(key)
                    showsMonth = false
                }
            } else {
                CalendarDayView(store: store, timer: timer, planStore: planStore, ankiStore: ankiStore, isActive: isActive) {
                    showsMonth = true
                }
            }
        }
        .frame(maxWidth: 820)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.bg)
    }
}

// MARK: - 日

private struct CalendarDayView: View {
    let store: DayStore
    let timer: StudyTimer
    let planStore: PlanBoardStore
    let ankiStore: AnkiStore
    let isActive: Bool
    let onOpenMonth: () -> Void

    /// 指でずらした予定(まだ保存していない)。予定の id → 新しい始まり
    @State private var moves: [UUID: Int] = [:]
    /// いま指でつかんでいる予定と、動かした分
    @State private var dragging: UUID?
    @State private var dragMinutes = 0
    @State private var records: [StudySession] = []
    @State private var loadedDay: String?
    @State private var editing: PlanItem?
    /// 1分あたりの高さ(つまんで広げると大きくなる)
    @AppStorage("calendar.minuteHeight") private var minuteHeight = 1.5
    @State private var pinchStart: Double?
    /// 「計画に戻す」が使えるか(保存した場所を読み直すための数字)
    @State private var shiftVersion = 0

    var body: some View {
        TimelineView(.everyMinute) { context in
            let now = context.date
            let base = store.pace(timer: timer, now: now)
            let pace = base.applying(moves: liveMoves(base))
            VStack(spacing: 14) {
                header
                VStack(spacing: 8) {
                    title(pace)
                    Text(note(pace)).note()
                }
                grid(pace, now: now)
                if store.selectedDate >= store.today { buttons(pace) }
            }
            .padding(.horizontal, 20)
            .padding(.top, 10)
            .padding(.bottom, 12)
        }
        .task(id: "\(store.selectedDate)|\(store.lastSyncSucceededAt?.timeIntervalSince1970 ?? 0)|\(isActive)") {
            guard isActive else { return }
            let day = store.selectedDate
            if loadedDay != day { records = [] }
            let loaded = await store.records(from: day, to: day)
            guard day == store.selectedDate else { return }
            records = loaded
            loadedDay = day
        }
        .onChange(of: store.selectedDate) { _, _ in moves = [:] }
        .sheet(item: $editing) { item in
            PlanItemEditor(store: store, planStore: planStore, ankiStore: ankiStore, item: item)
        }
    }

    // MARK: 見出し

    private var header: some View {
        HStack {
            Button { store.goToPreviousDay() } label: {
                Image(systemName: "chevron.left").frame(width: 44, height: 36, alignment: .leading)
            }
            .accessibilityLabel("前の日")
            Spacer()
            Button(action: onOpenMonth) {
                HStack(spacing: 5) {
                    Text(DayKey.displayText(store.selectedDate))
                        .font(.system(size: 15, weight: .bold))
                    Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.secondary)
                }
                .foregroundStyle(Theme.text)
            }
            .accessibilityHint("月のカレンダーを開きます")
            Spacer()
            Button { store.goToNextDay() } label: {
                Image(systemName: "chevron.right").frame(width: 44, height: 36, alignment: .trailing)
            }
            .accessibilityLabel("次の日")
        }
        .font(.system(size: 15, weight: .semibold))
        .foregroundStyle(Theme.secondary)
        .buttonStyle(.plain)
    }

    private var dayName: String {
        DayKey.relativeLabel(store.selectedDate, today: store.today) ?? "この日"
    }

    @ViewBuilder
    private func title(_ pace: DayPace) -> some View {
        if store.selectedDate < store.today {
            let result = result
            if let end = result.actualEnd {
                (Text("\(dayName)は ") + Text(ClockText.text(end)).foregroundStyle(Theme.lateColor(result.lateMinutes ?? 0))
                    + Text(" に終わりました。")).headline()
            } else {
                Text("\(dayName)の記録はありません").headline()
            }
        } else if let end = pace.projectedEnd {
            (Text("\(dayName)は ") + Text(ClockText.text(end)).foregroundStyle(Color.appYellow)
                + Text(store.isToday ? " に終わります。" : " に終わる予定です。")).headline()
        } else if pace.isFinished {
            Text("今日の予定は、ここまでです。").headline()
        } else {
            Text("\(dayName)の予定はまだありません").headline()
        }
    }

    private var result: DayResult {
        DayResult.compute(dayKey: store.selectedDate, items: store.items, sessions: records,
                          target: DayGoalStore.shared.prefs.targetEnd(on: store.selectedDate))
    }

    private func note(_ pace: DayPace) -> String {
        if store.selectedDate < store.today {
            let result = result
            guard let target = result.targetEnd, let late = result.lateMinutes else { return "左が予定、右が実際に勉強した時間です。" }
            return late == 0 ? "目標の\(ClockText.text(target))ちょうどでした。"
                : "目標の\(ClockText.text(target))より\(NowNext.durationText(abs(late)))\(late > 0 ? "おそく" : "早く")終わりました。"
        }
        guard let target = pace.targetEnd, let late = pace.lateMinutes else {
            return pace.isFinished ? "おつかれさまでした。まとめは「今日」タブで見られます。" : "Claude に予定を頼むか、「今日」タブの＋で足せます。"
        }
        var text = late == 0 ? "目標の\(ClockText.text(target))に間に合うペースです。"
            : "目標の\(ClockText.text(target))より\(NowNext.durationText(abs(late)))\(late > 0 ? "おそい" : "早い")ペースです。"
        if pace.missedCount > 0 { text += "時間がすぎた予定が\(pace.missedCount)つあります(この時刻には入れていません)。" }
        return text + "予定は長押しして、指でずらせます。"
    }

    // MARK: 予定と実際の表

    private struct Block: Identifiable {
        var id: UUID
        var start: Int
        var end: Int
        var title: String
        var subject: String
    }

    private func grid(_ pace: DayPace, now: Date) -> some View {
        let actual = actualBlocks(now: now)
        let nowMinute = store.isToday ? DayKey.minutesOfDay(now) : nil
        let starts = pace.entries.map { min($0.plannedStart, $0.start) } + actual.map(\.start) + (nowMinute.map { [$0] } ?? [])
        let ends = pace.entries.map { max($0.plannedEnd, $0.end) } + actual.map(\.end) + (nowMinute.map { [$0] } ?? [])
        let first = max(0, (starts.min() ?? 8 * 60) / 60 * 60)
        let last = max(first + 120, ((ends.max() ?? 22 * 60) + 59) / 60 * 60)
        let height = CGFloat(Double(last - first) * minuteHeight)
        let hourStep = minuteHeight < 1.2 ? 120 : 60

        return VStack(spacing: 6) {
            HStack(spacing: 10) {
                Color.clear.frame(width: 40, height: 1)
                Text("予定").frame(maxWidth: .infinity, alignment: .leading)
                Text("実際").frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.system(size: 13))
            .foregroundStyle(Theme.secondary)

            ScrollViewReader { proxy in
                ScrollView {
                    ZStack(alignment: .topLeading) {
                        // スクロールで移動する先の目印(offset で動かした文字は、目印にならないため)
                        VStack(spacing: 0) {
                            ForEach(Array(stride(from: first, to: last, by: hourStep)), id: \.self) { minute in
                                Color.clear.frame(height: CGFloat(Double(min(hourStep, last - minute)) * minuteHeight))
                                    .id("mark\(minute)")
                            }
                        }
                        // 時刻
                        ForEach(Array(stride(from: first, through: last, by: hourStep)), id: \.self) { minute in
                            Text(ClockText.text(minute))
                                .font(.system(size: 11).monospacedDigit())
                                .foregroundStyle(Theme.dim)
                                .offset(y: y(minute, first) - (minute == first ? 0 : 7))
                        }
                        HStack(alignment: .top, spacing: 10) {
                            Color.clear.frame(width: 40)
                            planColumn(pace, first: first, nowMinute: nowMinute)
                            actualColumn(pace, actual: actual, first: first, nowMinute: nowMinute)
                        }
                        if let nowMinute {
                            Rectangle()
                                .fill(Color.appRed)
                                .frame(height: 2)
                                .padding(.leading, 40)
                                .offset(y: y(nowMinute, first) - 1)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                    }
                    .frame(height: height, alignment: .topLeading)
                    .padding(.vertical, 6)
                }
                .scrollIndicators(.hidden)
                .simultaneousGesture(pinch)
                // 開いたとき・日を変えたときは、今の時刻(今日でなければ最初の予定)が見えるところへ
                .task(id: "\(store.selectedDate)|\(isActive)") {
                    guard isActive else { return }
                    let target = max(first, ((nowMinute ?? first) - 60) / hourStep * hourStep)
                    let aligned = first + (target - first) / hourStep * hourStep
                    try? await Task.sleep(for: .milliseconds(60))
                    proxy.scrollTo("mark\(aligned)", anchor: .top)
                }
            }
        }
    }

    private func y(_ minute: Int, _ first: Int) -> CGFloat { CGFloat(Double(minute - first) * minuteHeight) }

    private var pinch: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                let start = pinchStart ?? minuteHeight
                pinchStart = start
                minuteHeight = min(6, max(0.8, start * value.magnification))
            }
            .onEnded { _ in pinchStart = nil }
    }

    /// 左の列: 予定(点線)
    private func planColumn(_ pace: DayPace, first: Int, nowMinute: Int?) -> some View {
        let lanes = Lanes.assign(pace.entries.map { ($0.id, $0.plannedStart, $0.plannedEnd) })
        return GeometryReader { geometry in
            ForEach(pace.entries) { entry in
                let place = lanes[entry.id] ?? (0, 1)
                let width = geometry.size.width / CGFloat(place.count)
                let isNow = entry.state == .running || entry.state == .paused
                    || (nowMinute.map { entry.plannedStart <= $0 && $0 < entry.plannedEnd } ?? false)
                let color = isNow ? SubjectStyle.color(for: entry.item.displaySubject) : Theme.dim
                Button { editing = entry.item } label: {
                    BlockText(title: entry.item.title, color: isNow ? color : Theme.secondary,
                              height: height(entry.plannedStart, entry.plannedEnd), strikes: entry.state == .done)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .dashedBorder(color, radius: radius(entry.plannedStart, entry.plannedEnd))
                .frame(width: max(8, width - 3), height: height(entry.plannedStart, entry.plannedEnd))
                .offset(x: width * CGFloat(place.lane), y: y(entry.plannedStart, first))
                .accessibilityLabel("予定 \(ClockText.text(entry.plannedStart))から\(ClockText.text(entry.plannedEnd)) \(entry.item.title)")
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// 右の列: 実際(ぬりつぶし)と、このままなら始まる時刻(点線)
    private func actualColumn(_ pace: DayPace, actual: [Block], first: Int, nowMinute: Int?) -> some View {
        let future = pace.entries.filter { $0.state == .waiting && $0.start >= (nowMinute ?? 0) || $0.state == .waiting && nowMinute == nil }
        let running = pace.entries.filter { $0.state == .running || $0.state == .paused }
        let lanes = Lanes.assign(actual.map { ($0.id, $0.start, $0.end) } + future.map { ($0.id, $0.start, $0.end) })
        return GeometryReader { geometry in
            // のこりの時間(タイマーの下に続く点線)
            if let nowMinute {
                ForEach(running) { entry in
                    if entry.end > nowMinute {
                        let color = SubjectStyle.color(for: entry.item.displaySubject)
                        RestShape(radius: 12)
                            .stroke(color, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                            .padding(1)
                            .frame(width: geometry.size.width - 3, height: height(nowMinute, entry.end))
                            .offset(y: y(nowMinute, first))
                            .accessibilityLabel("\(entry.item.title) このままなら\(ClockText.text(entry.end))に終わります")
                    }
                }
            }
            ForEach(actual) { block in
                let place = lanes[block.id] ?? (0, 1)
                let width = geometry.size.width / CGFloat(place.count)
                let live = timer.timers.first { $0.itemId == block.id }
                Group {
                    if let live {
                        LiveTimeText(timer: live).font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white).padding(8)
                    } else {
                        BlockText(title: block.title, color: Theme.bg, height: height(block.start, block.end), strikes: false)
                    }
                }
                .frame(width: max(8, width - 3), height: height(block.start, block.end), alignment: .topLeading)
                .background(SubjectStyle.color(for: block.subject),
                            in: RoundedRectangle(cornerRadius: radius(block.start, block.end), style: .continuous))
                .clipped()
                .offset(x: width * CGFloat(place.lane), y: y(block.start, first))
                .accessibilityLabel("実際 \(ClockText.text(block.start))から\(ClockText.text(block.end)) \(block.title)")
            }
            ForEach(future) { entry in
                let place = lanes[entry.id] ?? (0, 1)
                let width = geometry.size.width / CGFloat(place.count)
                let isHeld = dragging == entry.id
                let color = entry.shift != 0 ? Color.appYellow : Theme.dim
                BlockText(title: shiftText(entry, held: isHeld), color: entry.shift != 0 ? .appYellow : Theme.secondary,
                          height: height(entry.start, entry.end), strikes: false, weight: .regular)
                    .frame(width: max(8, width - 3), height: height(entry.start, entry.end), alignment: .topLeading)
                    .background(isHeld ? Theme.yellowFill : Theme.bg.opacity(0.01),
                                in: RoundedRectangle(cornerRadius: radius(entry.start, entry.end), style: .continuous))
                    .dashedBorder(color, radius: radius(entry.start, entry.end))
                    .contentShape(Rectangle())
                    .scaleEffect(isHeld ? 1.03 : 1)
                    .gesture(dragGesture(entry))
                    .offset(x: width * CGFloat(place.lane), y: y(entry.start, first))
                    .zIndex(isHeld ? 2 : 1)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(entry.item.title) \(ClockText.text(entry.start))から")
                    .accessibilityHint("上下にスワイプすると5分ずつずらせます")
                    .accessibilityAdjustableAction { direction in
                        moves[entry.id] = clamp(entry.start + (direction == .increment ? 5 : -5), entry)
                    }
            }
        }
        .frame(maxWidth: .infinity)
        .animation(.snappy(duration: 0.2), value: moves)
    }

    private func shiftText(_ entry: DayPace.Entry, held: Bool) -> String {
        if held { return "\(ClockText.text(entry.start))〜\(ClockText.text(entry.end))" }
        if entry.shift == 0 { return "\(ClockText.text(entry.start))から" }
        return "\(NowNext.durationText(abs(entry.shift)))\(entry.shift > 0 ? "うしろ" : "前")"
    }

    /// 長押ししてから上下に動かす(5分ずつ)。ふつうに指をすべらせたときは、画面のスクロールになる
    private func dragGesture(_ entry: DayPace.Entry) -> some Gesture {
        LongPressGesture(minimumDuration: 0.25)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .global))
            .onChanged { value in
                guard entry.canMove, case .second(true, let drag) = value else { return }
                if dragging != entry.id {
                    dragging = entry.id
                    dragMinutes = 0
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                }
                guard let drag else { return }
                let minutes = Int((Double(drag.translation.height) / minuteHeight / 5).rounded()) * 5
                if minutes != dragMinutes {
                    dragMinutes = minutes
                    UISelectionFeedbackGenerator().selectionChanged()
                }
            }
            .onEnded { _ in
                if dragging == entry.id, dragMinutes != 0 {
                    let base = store.pace(timer: timer, now: Date())
                    moves = liveMoves(base)
                }
                dragging = nil
                dragMinutes = 0
            }
    }

    /// 保存していないずれ + いま動かしている分
    private func liveMoves(_ base: DayPace) -> [UUID: Int] {
        guard let dragging, dragMinutes != 0, let entry = base.entries.first(where: { $0.id == dragging }) else { return moves }
        var result = moves
        result[dragging] = clamp((moves[dragging] ?? entry.start) + dragMinutes, entry)
        return result
    }

    /// 今より前・夜中0時より後には動かさない
    private func clamp(_ start: Int, _ entry: DayPace.Entry) -> Int {
        let floor = store.isToday ? DayKey.minutesOfDay(Date()) : 0
        return min(max(start, floor), 24 * 60 - 1 - (entry.end - entry.start))
    }

    private func height(_ start: Int, _ end: Int) -> CGFloat { max(4, CGFloat(Double(end - start) * minuteHeight) - 2) }
    private func radius(_ start: Int, _ end: Int) -> CGFloat { min(12, height(start, end) / 3) }

    /// タイマーの記録(睡眠・離脱はふくめない)と、いま動いているタイマー
    private func actualBlocks(now: Date) -> [Block] {
        let timeline = DayTimeline.build(sessions: records, dayKey: store.selectedDate)
        var blocks = timeline.segments
            .filter { $0.subject != DayTimeline.awaySubject && $0.subject != StudyKind.sleepSubject }
            .map { Block(id: $0.id, start: Int($0.startMinute), end: Int($0.endMinute.rounded(.up)), title: $0.title, subject: $0.subject) }
        guard store.isToday else { return blocks }
        for running in timer.timers where !StudyKind.isSleep(subject: running.subject, title: running.title) {
            let end = running.pausedAt ?? now
            let from = DayKey.string(from: running.startedAt) == store.today ? DayKey.minutesOfDay(running.startedAt) : 0
            blocks.append(Block(id: running.itemId, start: from, end: max(from + 1, DayKey.minutesOfDay(end)),
                                title: running.title, subject: running.subject))
        }
        return blocks
    }

    // MARK: 下のボタン

    private func buttons(_ pace: DayPace) -> some View {
        let canReset = shiftVersion >= 0 && (!moves.isEmpty || !PlanShiftStore.originals(on: store.selectedDate).isEmpty)
        return HStack(spacing: 10) {
            Button("計画に戻す", action: reset)
                .buttonStyle(OutlineButtonStyle())
                .disabled(!canReset)
            Button("このずれでOK") { accept(pace) }
                .buttonStyle(PrimaryButtonStyle(height: 50))
                .disabled(pace.rescheduled.isEmpty)
        }
    }

    /// ずれた時刻を、予定に書きこむ
    private func accept(_ pace: DayPace) {
        let changed = pace.rescheduled
        guard !changed.isEmpty else { return }
        let day = store.selectedDate
        PlanShiftStore.remember(store.items.filter { item in changed.contains { $0.id == item.id } }, on: day)
        // 終わりの目標を決めていない日は、はじめの予定の終わりを目標として残す(ずらした分が見えるように)
        if DayGoalStore.shared.prefs.targetEnd(on: day) == nil, let end = pace.plannedEnd {
            DayGoalStore.shared.update { $0.dayEnds[day] = end }
        }
        for item in changed { store.updateItem(item) }
        moves = [:]
        shiftVersion += 1
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    /// まだ保存していないずれを消す。無ければ、前に「このずれでOK」で書きかえた予定を、元の時刻に戻す
    private func reset() {
        if !moves.isEmpty {
            moves = [:]
            return
        }
        let day = store.selectedDate
        for (id, times) in PlanShiftStore.originals(on: day) {
            guard var item = store.items.first(where: { $0.id == id }), !item.done, times.count == 2 else { continue }
            item.startTime = times[0]
            item.endTime = times[1]
            store.updateItem(item)
        }
        PlanShiftStore.forget(on: day)
        shiftVersion += 1
    }
}

/// 箱の中の題名(低い箱では、小さい字の1行にする)
private struct BlockText: View {
    let title: String
    let color: Color
    let height: CGFloat
    let strikes: Bool
    var weight: Font.Weight = .bold

    var body: some View {
        if height >= 11 {
            let small = height < 26
            Text(title)
                .font(.system(size: small ? min(10, height - 3) : 13, weight: weight))
                .strikethrough(strikes)
                .foregroundStyle(color)
                .lineLimit(small ? 1 : max(1, Int((height - 14) / 16)))
                .padding(.horizontal, small ? 6 : 9)
                .padding(.vertical, small ? 0 : 8)
                .frame(maxHeight: small ? .infinity : nil, alignment: .leading)
        }
    }
}

/// タイマーの時間(動いているあいだは、自動で進む)
struct LiveTimeText: View {
    let timer: RunningTimer

    var body: some View {
        if timer.isPaused {
            Text(NowNext.clockText(timer.priorSeconds + timer.accumulatedSeconds)).monospacedDigit()
        } else {
            Text(timer.displayStart, style: .timer).monospacedDigit()
        }
    }
}

/// 上の辺が無い点線(タイマーの「のこり」の部分)
private struct RestShape: Shape {
    let radius: CGFloat

    func path(in rect: CGRect) -> Path {
        let r = min(radius, rect.height / 2, rect.width / 2)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - r))
        path.addQuadCurve(to: CGPoint(x: rect.minX + r, y: rect.maxY), control: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX - r, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.maxY - r), control: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        return path
    }
}
