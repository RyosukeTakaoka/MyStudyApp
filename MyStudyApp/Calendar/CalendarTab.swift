import SwiftUI
import UIKit

// 「カレンダー」タブ。
//   日: 左に予定(点線)、右に実際(ぬりつぶし)。これからの予定は、指でずらして立て直せる
//   月: その日が、目標より何分おそく終わったか
struct CalendarTab: View {
    let hub: TimerHub
    let planStore: PlanBoardStore
    let ankiStore: AnkiStore
    /// このタブが前に出ているか(出ているときだけ記録を読む)
    let isActive: Bool
    @Binding var showsMonth: Bool
    private var store: DayStore { hub.store }

    var body: some View {
        Group {
            if showsMonth {
                CalendarMonthView(store: store) { key in
                    store.select(key)
                    showsMonth = false
                }
            } else {
                CalendarDayView(hub: hub, planStore: planStore, ankiStore: ankiStore, isActive: isActive) {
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
    let hub: TimerHub
    let planStore: PlanBoardStore
    let ankiStore: AnkiStore
    let isActive: Bool
    let onOpenMonth: () -> Void
    private var store: DayStore { hub.store }
    private var timer: StudyTimer { hub.timer }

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
    /// 開いたときの動き(false のあいだは、実際の箱を縮めておく)
    @State private var shown = !OpenMotion.shared.willPlay(.calendar)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.everyMinute) { context in
            let now = context.date
            let base = store.pace(timer: timer, now: now)
            let pace = base.applying(moves: liveMoves(base))
            let blocks = ActualBlock.build(sessions: allRecords, timers: timer.timers, items: store.items,
                                           dayKey: store.selectedDate, now: now)
            VStack(spacing: 12) {
                header.padding(.horizontal, 16)
                grid(pace, actual: blocks, now: now)
                VStack(spacing: 10) {
                    if store.isToday { timerRow(base, now: now) }
                    status(pace, blocks: blocks, now: now)
                }
                .padding(.horizontal, 16)
            }
            .padding(.top, 8)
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
        .playsOpenMotion(.calendar, shown: $shown)
        .onChange(of: store.selectedDate) { _, _ in moves = [:] }
        .sheet(item: $editing) { item in
            PlanItemEditor(store: store, planStore: planStore, ankiStore: ankiStore, item: item)
        }
        .overlay(alignment: .bottom) { PauseReasonOverlay(hub: hub) }
    }

    /// サーバーから読んだ記録に、この端末の記録を足したもの。
    /// タイマーを止めたしゅんかんに、サーバーの返事を待たずに(電波が無くても)「実際」に出るようにする
    private var allRecords: [StudySession] {
        guard store.sampleSessions == nil else { return records }
        let known = Set(records.map(\.id))
        return records + SessionHistory.shared.sessions(on: store.selectedDate).filter { !known.contains($0.id) }
    }

    // MARK: 見出し

    private var header: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 4) {
                Text(weekdayText).font(.system(size: 15)).foregroundStyle(Theme.secondary)
                Button(action: onOpenMonth) {
                    HStack(spacing: 6) {
                        Text(DayKey.monthDayText(store.selectedDate)).font(.system(size: 34, weight: .bold))
                            .contentTransition(.numericText())
                        Image(systemName: "chevron.down").font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.secondary)
                    }
                    .foregroundStyle(Theme.text)
                }
                .accessibilityHint("月のカレンダーを開きます")
                .accessibilityAddTraits(.isHeader)
            }
            Spacer()
            if !store.isToday {
                Button("今日") { store.goToToday() }
                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.appDone)
                    .frame(minWidth: 44, minHeight: 44)
            }
            arrow("chevron.left", "前の日") { store.goToPreviousDay() }
            arrow("chevron.right", "次の日") { store.goToNextDay() }
        }
        .buttonStyle(.plain)
    }

    private func arrow(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.soft)
                .frame(width: 44, height: 44)
                .background(Theme.card, in: Circle())
        }
        .accessibilityLabel(label)
    }

    /// 「土曜日・今日」
    private var weekdayText: String {
        let weekday = String(DayKey.displayText(store.selectedDate).dropLast().suffix(1)) + "曜日"
        return [weekday, DayKey.relativeLabel(store.selectedDate, today: store.today)].compactMap { $0 }.joined(separator: "・")
    }

    private var dayName: String {
        DayKey.relativeLabel(store.selectedDate, today: store.today) ?? "この日"
    }

    // MARK: 下のカード

    /// タイマーが動いているか・いないかを、はっきり書く行。動いていなければ、いまの予定をすぐ始められる
    @ViewBuilder
    private func timerRow(_ pace: DayPace, now: Date) -> some View {
        let running = timer.activeTimers.first ?? timer.timers.first
        if let running {
            Button { hub.open(running.itemId) } label: {
                HStack(spacing: 10) {
                    Circle().fill(running.isPaused ? Theme.secondary : Color.appLink).frame(width: 8, height: 8)
                    Text(running.isPaused ? "一時停止中" : "タイマー中").font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(running.isPaused ? Theme.secondary : Color.appDone)
                    Text(running.title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                    Spacer(minLength: 8)
                    LiveTimeText(timer: running).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.dim)
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 48)
                .background(Theme.currentFill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityHint("タイマーの画面を開きます")
        } else if let entry = startCandidate(pace, now: now) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("いま、タイマーは動いていません").font(.system(size: 13)).foregroundStyle(Theme.secondary)
                    Text(entry.item.title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                }
                Spacer(minLength: 8)
                StartButton(title: "はじめる", height: 44) { hub.startAndOpen(entry.item, from: $0) }
                    .frame(width: 112)
            }
            .padding(.leading, 16)
            .padding(.trailing, 10)
            .padding(.vertical, 8)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    /// 「はじめる」で始める予定: 始まりの時刻がすぎている、まだの予定。無ければ、30分以内に始まる予定
    private func startCandidate(_ pace: DayPace, now: Date) -> DayPace.Entry? {
        let minute = DayKey.minutesOfDay(now)
        let waiting = pace.entries.filter { $0.state == .waiting && !$0.isBuffer }
        return waiting.first { $0.plannedStart <= minute } ?? waiting.first { $0.plannedStart <= minute + 30 }
    }

    /// 何時に終わるか・目標とのちがい・できた割合。ずらしているときは、ボタンも出す
    private func status(_ pace: DayPace, blocks: [ActualBlock], now: Date) -> some View {
        let late = store.selectedDate < store.today ? result.lateMinutes : pace.lateMinutes
        let canReset = shiftVersion >= 0 && (!moves.isEmpty || !PlanShiftStore.originals(on: store.selectedDate).isEmpty)
        let changes = store.selectedDate >= store.today && !pace.rescheduled.isEmpty
        return VStack(alignment: .leading, spacing: 8) {
            Text(note(pace)).font(.system(size: 13)).foregroundStyle(Theme.soft)
                .fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .center, spacing: 8) {
                title(pace, blocks: blocks, now: now)
                Spacer(minLength: 4)
                if let late, late != 0, !(store.selectedDate < store.today && result.stoppedEarly) {
                    Pill(text: ClockText.difference(late), color: late > 0 ? .appNow : .appDone)
                        .id(late)
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.4).combined(with: .opacity))
                }
            }
            .animation(reduceMotion ? nil : .pop(), value: late)
            if canReset || changes {
                HStack(spacing: 10) {
                    Button("計画に戻す", action: reset)
                        .buttonStyle(OutlineButtonStyle(height: 44))
                        .disabled(!canReset)
                    Button("このずれでOK") { accept(pace) }
                        .buttonStyle(PrimaryButtonStyle(height: 44))
                        .disabled(!changes)
                }
                .padding(.top, 4)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    @ViewBuilder
    private func title(_ pace: DayPace, blocks: [ActualBlock], now: Date) -> some View {
        if store.selectedDate < store.today {
            if let percent = ActualBlock.percent(blocks: blocks, items: store.items, dayKey: store.selectedDate, now: now) {
                HStack(spacing: 0) {
                    big("予定の ")
                    RollingText(text: "\(percent)%", size: 22, isShown: shown).foregroundStyle(Color.appDone)
                    big(" をできました")
                }
            } else {
                big(result.actualEnd == nil ? "\(dayName)の記録はありません" : "予定にない記録だけです")
            }
        } else if let end = pace.projectedEnd {
            HStack(spacing: 0) {
                RollingText(text: ClockText.text(end), size: 22, isShown: shown, duration: shown && dragging != nil ? 0.5 : 1.2)
                    .foregroundStyle(Theme.text)
                big(store.isToday ? " に終わります" : " に終わる予定")
            }
        } else {
            big(pace.isFinished ? "今日の予定は、ここまでです" : "\(dayName)の予定はまだありません")
        }
    }

    private func big(_ text: String) -> some View {
        Text(text).font(.system(size: 22, weight: .bold)).foregroundStyle(Theme.text).lineLimit(1).minimumScaleFactor(0.7)
    }

    private var result: DayResult {
        DayResult.compute(dayKey: store.selectedDate, items: store.items, sessions: allRecords,
                          target: DayGoalStore.shared.prefs.targetEnd(on: store.selectedDate))
    }

    private func note(_ pace: DayPace) -> String {
        if store.selectedDate < store.today {
            let result = result
            guard let target = result.targetEnd, let end = result.actualEnd else { return "左が予定、右が実際に勉強した時間です。" }
            return "\(ClockText.text(end)) に終わりました(目標 \(ClockText.text(target)))"
        }
        if dragging != nil || !moves.isEmpty { return "うしろの予定も、いっしょにずれます。" }
        guard let target = pace.targetEnd, let late = pace.lateMinutes else {
            return pace.isFinished ? "おつかれさまでした。まとめは「今日」タブで見られます。" : "Claude に予定を頼むか、「今日」タブの＋で足せます。"
        }
        var text = late == 0 ? "目標の\(ClockText.text(target))に間に合うペースです。"
            : "目標の\(ClockText.text(target))より\(NowNext.durationText(abs(late)))\(late > 0 ? "おそい" : "早い")ペースです。"
        if pace.missedCount > 0 { text += "時間がすぎた予定が\(pace.missedCount)つあります(この時刻には入れていません)。" }
        return text + (pace.entries.contains(where: \.canMove) ? "予定は長押しして、指でずらせます。" : "")
    }

    // MARK: 予定と実際の表

    private func grid(_ pace: DayPace, actual: [ActualBlock], now: Date) -> some View {
        let nowMinute = store.isToday ? DayKey.minutesOfDay(now) : nil
        let starts = pace.entries.map { min($0.plannedStart, $0.start) } + actual.map(\.start) + (nowMinute.map { [$0] } ?? [])
        let ends = pace.entries.map { max($0.plannedEnd, $0.end) } + actual.map(\.end) + (nowMinute.map { [$0] } ?? [])
        let first = max(0, (starts.min() ?? 8 * 60) / 60 * 60)
        let last = max(first + 120, ((ends.max() ?? 22 * 60) + 59) / 60 * 60)
        let height = CGFloat(Double(last - first) * minuteHeight)
        let hourStep = minuteHeight < 1.2 ? 120 : 60

        return VStack(spacing: 6) {
            HStack(spacing: 8) {
                Color.clear.frame(width: 44, height: 1)
                HStack(spacing: 5) {
                    Color.clear.frame(width: 12, height: 12).dashedBorder(radius: 3, width: 1.5)
                    Text("予定")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 3).fill(Color.appBlue).frame(width: 12, height: 12)
                    Text("実際")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.system(size: 13))
            .foregroundStyle(Theme.soft)
            .padding(.trailing, 16)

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
                        // 時刻と、1時間ごとの線
                        ForEach(Array(stride(from: first, through: last, by: hourStep)), id: \.self) { minute in
                            HStack(spacing: 8) {
                                Text(ClockText.text(minute))
                                    .font(.system(size: 11).monospacedDigit())
                                    .foregroundStyle(Theme.secondary)
                                    .frame(width: 44, alignment: .trailing)
                                Rectangle().fill(Theme.raised).frame(height: 1)
                            }
                            .frame(height: 14)
                            .offset(y: y(minute, first) - 7)
                        }
                        HStack(alignment: .top, spacing: 8) {
                            Color.clear.frame(width: 44)
                            planColumn(pace, first: first, nowMinute: nowMinute)
                            actualColumn(pace, actual: actual, first: first, nowMinute: nowMinute)
                        }
                        .padding(.trailing, 16)
                        if let nowMinute { nowLine.offset(y: y(nowMinute, first) - 6 - (shown ? 0 : 60)) }
                    }
                    .frame(height: height, alignment: .topLeading)
                    .padding(.vertical, 8)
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

    /// 「いま」の線(オレンジ。左のはしに丸)
    private var nowLine: some View {
        HStack(spacing: 0) {
            Circle().fill(Color.appNow).frame(width: 12, height: 12)
            Rectangle().fill(Color.appNow).frame(height: 2)
        }
        .padding(.leading, 42)
        .animation(shown && !reduceMotion ? .timingCurve(0.2, 0.8, 0.2, 1, duration: 2.2) : nil, value: shown)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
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
                Button { editing = entry.item } label: {
                    BlockText(title: entry.item.title, time: range(entry.plannedStart, entry.plannedEnd),
                              color: isNow ? Theme.text : Theme.soft, timeColor: Theme.secondary,
                              height: height(entry.plannedStart, entry.plannedEnd), strikes: entry.state == .done)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .background(Theme.bg.opacity(0.85), in: shape(entry.plannedStart, entry.plannedEnd))
                .dashedBorder(isNow ? .appLink : Theme.dim, radius: radius(entry.plannedStart, entry.plannedEnd), width: 1.5)
                .frame(width: max(8, width - 3), height: height(entry.plannedStart, entry.plannedEnd))
                .offset(x: width * CGFloat(place.lane), y: y(entry.plannedStart, first))
                .accessibilityLabel("予定 \(ClockText.text(entry.plannedStart))から\(ClockText.text(entry.plannedEnd)) \(entry.item.title)")
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// 右の列: 実際(青。のびた分はオレンジ)と、このままなら始まる時刻(点線)
    private func actualColumn(_ pace: DayPace, actual: [ActualBlock], first: Int, nowMinute: Int?) -> some View {
        let future = pace.entries.filter { $0.state == .waiting && $0.start >= (nowMinute ?? 0) }
        let running = pace.entries.filter { $0.state == .running || $0.state == .paused }
        let lanes = Lanes.assign(actual.map { ($0.id, $0.start, $0.end) } + future.map { ($0.id, $0.start, $0.end) })
        let heldIndex = future.firstIndex { $0.id == dragging } ?? 0
        return GeometryReader { geometry in
            // のこりの時間(タイマーの下に続く点線)
            if let nowMinute {
                ForEach(running) { entry in
                    if entry.end > nowMinute {
                        RestShape(radius: 10)
                            .stroke(Color.appLink, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                            .padding(1)
                            .frame(width: geometry.size.width - 3, height: height(nowMinute, entry.end))
                            .overlay(alignment: .bottomLeading) {
                                if height(nowMinute, entry.end) > 30 {
                                    Text("\(ClockText.text(entry.end))まで").font(.system(size: 12).monospacedDigit())
                                        .foregroundStyle(Color.appDone).padding(8)
                                }
                            }
                            .offset(y: y(nowMinute, first))
                            .accessibilityLabel("\(entry.item.title) このままなら\(ClockText.text(entry.end))に終わります")
                    }
                }
            }
            ForEach(Array(actual.enumerated()), id: \.element.id) { index, block in
                let place = lanes[block.id] ?? (0, 1)
                let width = geometry.size.width / CGFloat(place.count)
                actualBox(block)
                    .frame(width: max(8, width - 3), height: height(block.start, block.end), alignment: .topLeading)
                    .clipShape(shape(block.start, block.end))
                    // 開いたとき: 上から下へ、順番に伸びる
                    .scaleEffect(y: shown ? 1 : 0.001, anchor: .top)
                    .animation(shown && !reduceMotion ? .easeOut(duration: 0.7).delay(Double(min(index, 5)) * 0.35) : nil, value: shown)
                    .offset(x: width * CGFloat(place.lane), y: y(block.start, first))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("実際 \(ClockText.text(block.start))から\(ClockText.text(block.end)) \(block.title)\(block.overMinutes > 0 ? " 予定より\(block.overMinutes)分のびた" : "")\(block.isLive ? " タイマー中" : "")")
            }
            ForEach(Array(future.enumerated()), id: \.element.id) { index, entry in
                let place = lanes[entry.id] ?? (0, 1)
                let width = geometry.size.width / CGFloat(place.count)
                let isHeld = dragging == entry.id
                BlockText(title: entry.item.title, time: range(entry.start, entry.end),
                          color: isHeld ? Theme.text : Theme.soft, timeColor: entry.shift > 0 ? .appNow : (entry.shift < 0 ? .appDone : Theme.secondary),
                          height: height(entry.start, entry.end), strikes: false, weight: .medium)
                    .frame(width: max(8, width - 3), height: height(entry.start, entry.end), alignment: .topLeading)
                    .background(isHeld ? Theme.currentFill : Theme.bg.opacity(0.85), in: shape(entry.start, entry.end))
                    .overlay {
                        if isHeld {
                            shape(entry.start, entry.end).strokeBorder(Color.appLink, lineWidth: 2)
                        } else {
                            Color.clear.dashedBorder(entry.shift != 0 ? .appLink.opacity(0.7) : Theme.dim,
                                                     radius: radius(entry.start, entry.end), width: 1.5)
                        }
                    }
                    // 合わせる時刻の線(つかんでいるあいだだけ)
                    .overlay(alignment: .top) {
                        if isHeld {
                            Capsule().fill(Color.appDone).frame(height: 3).shadow(color: .appLink, radius: 6).offset(y: -4)
                        }
                    }
                    .overlay { holdDrag(entry) }
                    .shadow(color: isHeld ? Color.appBlue.opacity(0.6) : .clear, radius: 16, y: 6)
                    .scaleEffect(isHeld ? 1.03 : 1)
                    .offset(x: width * CGFloat(place.lane), y: y(entry.start, first))
                    .zIndex(isHeld ? 2 : 1)
                    // つかんだ予定は指についてくる。うしろの予定は、上から順番に押されて動く
                    .animation(reduceMotion ? nil : (isHeld ? .snappy(duration: 0.15)
                               : .spring(response: 0.4, dampingFraction: 0.62).delay(Double(max(0, min(index - heldIndex, 6))) * 0.09)),
                               value: entry.start)
                    .animation(reduceMotion ? nil : .pop(0.25), value: isHeld)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(entry.item.title) \(ClockText.text(entry.start))から\(entry.shift != 0 ? " 予定より\(ClockText.difference(entry.shift))" : "")")
                    .accessibilityHint("上下にスワイプすると5分ずつずらせます")
                    .accessibilityAdjustableAction { direction in
                        moves[entry.id] = clamp(entry.start + (direction == .increment ? 5 : -5), entry)
                    }
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// 実際の箱の中身
    private func actualBox(_ block: ActualBlock) -> some View {
        let total = height(block.start, block.end)
        let over = min(total, CGFloat(Double(block.overMinutes) * minuteHeight))
        return ZStack(alignment: .bottom) {
            block.isAway ? Theme.raised : Color.appBlue
            if over > 0 {
                Color.appNow.frame(height: max(3, over))
            }
            BlockText(title: block.title, time: block.isAway && total < 40 ? "" : range(block.start, block.end) + (block.isPaused ? "・停止中" : ""),
                      color: block.isAway ? Theme.soft : .white, timeColor: block.isAway ? Theme.secondary : Theme.onBlue,
                      height: total - (over < total - 20 ? over : 0), strikes: false)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            if over > 0, total >= 18 {
                Text("+\(block.overMinutes)分").font(.system(size: 11, weight: .bold).monospacedDigit()).foregroundStyle(.black)
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    .background(Color.appNow, in: Capsule())
                    .padding(3)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            // いま動いている箱は、下のはしが白い線で終わる
            if block.isLive { Color.white.frame(height: 2) }
        }
    }

    private func range(_ start: Int, _ end: Int) -> String { "\(ClockText.text(start))〜\(ClockText.text(end))" }
    private func shape(_ start: Int, _ end: Int) -> RoundedRectangle {
        RoundedRectangle(cornerRadius: radius(start, end), style: .continuous)
    }

    /// 長押ししてから上下に動かす(5分ずつ)。ふつうに指をすべらせたときは、画面のスクロールになる
    private func holdDrag(_ entry: DayPace.Entry) -> some View {
        HoldDragView(isEnabled: entry.canMove) {
            dragging = entry.id
            dragMinutes = 0
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        } onMove: { distance in
            guard dragging == entry.id else { return }
            let minutes = Int((Double(distance) / minuteHeight / 5).rounded()) * 5
            if minutes != dragMinutes {
                dragMinutes = minutes
                UISelectionFeedbackGenerator().selectionChanged()
            }
        } onEnd: { completed in
            if completed, dragging == entry.id, dragMinutes != 0 {
                moves = liveMoves(store.pace(timer: timer, now: Date()))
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
    private func radius(_ start: Int, _ end: Int) -> CGFloat { min(10, height(start, end) / 3) }

    // MARK: 下のボタン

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

/// 箱の中の題名と時刻(低い箱では、小さい字の題名1行だけにする)
private struct BlockText: View {
    let title: String
    let time: String
    let color: Color
    let timeColor: Color
    let height: CGFloat
    let strikes: Bool
    var weight: Font.Weight = .semibold

    var body: some View {
        if height >= 11 {
            let small = height < 28
            let showsTime = height >= 44 && !time.isEmpty
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: small ? min(11, height - 3) : 13, weight: weight))
                    .strikethrough(strikes)
                    .foregroundStyle(color)
                    .lineLimit(small ? 1 : max(1, Int((height - (showsTime ? 30 : 12)) / 16)))
                if showsTime {
                    Text(time).font(.system(size: 12).monospacedDigit()).foregroundStyle(timeColor)
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
            }
            .padding(.horizontal, small ? 6 : 8)
            .padding(.vertical, small ? 0 : 6)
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
