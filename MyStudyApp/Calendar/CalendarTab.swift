import SwiftUI
import UIKit

// 「カレンダー」タブ。
//   日: 今より前は、左に予定(うすい色)・右に実際(こい色)。
//       これからの分は、まだ「実際」が無いので、このままなら始まる時刻に、横いっぱいの1つのブロックで出す。指でずらせる
//   月: 日ごとに、予定のどれだけできたか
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
    @AppStorage("calendar.minuteHeight") private var minuteHeight = 1.8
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
                bottomCard(base, pace, blocks: blocks, now: now).padding(.horizontal, 16)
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
        if let sample = store.sampleSessions { return sample }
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

    /// タイマーの行と、何時に終わるかの行を、1枚にまとめたカード
    private func bottomCard(_ base: DayPace, _ pace: DayPace, blocks: [ActualBlock], now: Date) -> some View {
        VStack(spacing: 0) {
            if store.isToday, !timer.timers.isEmpty || startCandidate(base, now: now) != nil {
                timerRow(base, now: now)
                Rectangle().fill(Theme.line).frame(height: 1).padding(.leading, 16)
            }
            status(pace, blocks: blocks, now: now)
        }
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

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
                .frame(minHeight: 52)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("タイマーの画面を開きます")
        } else if let entry = startCandidate(pace, now: now) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("タイマーは動いていません").font(.system(size: 12)).foregroundStyle(Theme.secondary)
                    Text(entry.item.title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                }
                Spacer(minLength: 8)
                StartButton(title: "はじめる", height: 38) { hub.startAndOpen(entry.item, from: $0) }
                    .frame(width: 100)
            }
            .padding(.leading, 16)
            .padding(.trailing, 10)
            .padding(.vertical, 8)
        }
    }

    /// 「はじめる」で始める予定: 始まりの時刻がすぎている、まだの予定。無ければ、30分以内に始まる予定
    private func startCandidate(_ pace: DayPace, now: Date) -> DayPace.Entry? {
        let minute = DayKey.minutesOfDay(now)
        let waiting = pace.entries.filter { $0.state == .waiting && !$0.isBuffer }
        return waiting.first { $0.plannedStart <= minute } ?? waiting.first { $0.plannedStart <= minute + 30 }
    }

    /// 何時に終わるか・目標とのちがい・できた割合。大きなボタンは、指でずらしたときだけ出す
    private func status(_ pace: DayPace, blocks: [ActualBlock], now: Date) -> some View {
        let late = store.selectedDate < store.today ? result.lateMinutes : pace.lateMinutes
        let canReset = shiftVersion >= 0 && (!moves.isEmpty || !PlanShiftStore.originals(on: store.selectedDate).isEmpty)
        let changes = store.selectedDate >= store.today && !pace.rescheduled.isEmpty
        let isMoving = !moves.isEmpty || dragging != nil
        return VStack(alignment: .leading, spacing: 8) {
            if let note = note(pace) {
                Text(note).font(.system(size: 13)).foregroundStyle(Theme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(alignment: .center, spacing: 8) {
                title(pace, blocks: blocks, now: now)
                if let late, late != 0, !(store.selectedDate < store.today && result.stoppedEarly) {
                    Pill(text: ClockText.difference(late), color: late > 0 ? .appNow : .appDone)
                        .id(late)
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.4).combined(with: .opacity))
                }
                Spacer(minLength: 0)
                if !isMoving, canReset || changes { shiftMenu(pace, canReset: canReset, changes: changes) }
            }
            .animation(reduceMotion ? nil : .pop(), value: late)
            if isMoving {
                HStack(spacing: 10) {
                    Button("計画に戻す", action: reset)
                        .buttonStyle(OutlineButtonStyle(height: 44))
                    Button("このずれでOK") { accept(pace) }
                        .buttonStyle(PrimaryButtonStyle(height: 44))
                        .disabled(!changes)
                }
                .padding(.top, 4)
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 10)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
    }

    /// 「…」: おくれている分を予定に書きこむ・元の時刻に戻す
    private func shiftMenu(_ pace: DayPace, canReset: Bool, changes: Bool) -> some View {
        Menu {
            Section("予定は、長押しすると指でずらせます") {
                if changes { Button("いまのずれを予定に書きこむ", systemImage: "checkmark") { accept(pace) } }
                if canReset { Button("計画に戻す", systemImage: "arrow.uturn.backward", action: reset) }
            }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.soft)
                .frame(width: 38, height: 38)
                .background(Theme.raised, in: Circle())
        }
        .accessibilityLabel("ずれをどうするか")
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

    /// 説明の1行。今日は、終わる時刻が分かっていれば何も書かない(ごちゃごちゃしないように)
    private func note(_ pace: DayPace) -> String? {
        if store.selectedDate < store.today {
            let result = result
            guard let target = result.targetEnd, let end = result.actualEnd else { return nil }
            return "\(ClockText.text(end)) に終わりました(目標 \(ClockText.text(target)))"
        }
        if dragging != nil || !moves.isEmpty { return "うしろの予定も、いっしょにずれます。" }
        guard pace.projectedEnd == nil else { return nil }
        return pace.isFinished ? "おつかれさまでした。まとめは「今日」タブで見られます。" : "Claude に予定を頼むか、「今日」タブの＋で足せます。"
    }

    // MARK: 予定と実際の表

    private func grid(_ pace: DayPace, actual: [ActualBlock], now: Date) -> some View {
        let nowMinute = store.isToday ? DayKey.minutesOfDay(now) : nil
        // 離脱(夜のあいだなど)は、時間の範囲を決めるのに使わない。0時から始まって、予定が下に行ってしまうため
        let done = actual.filter { !$0.isAway }
        let starts = pace.entries.map { min($0.plannedStart, $0.start) } + done.map(\.start) + (nowMinute.map { [$0] } ?? [])
        let ends = pace.entries.map { max($0.plannedEnd, $0.end) } + done.map(\.end) + (nowMinute.map { [$0] } ?? [])
        let first = max(0, (starts.min() ?? 8 * 60) / 60 * 60)
        let last = max(first + 120, ((ends.max() ?? 22 * 60) + 59) / 60 * 60)
        let height = CGFloat(Double(last - first) * minuteHeight)
        let hourStep = minuteHeight < 1.2 ? 120 : 60

        return VStack(spacing: 6) {
            HStack(spacing: 8) {
                Color.clear.frame(width: 44, height: 1)
                HStack(spacing: 6) {
                    TintedBlock(color: Theme.secondary, radius: 3, bar: 3).frame(width: 14, height: 14)
                    Text("予定")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if store.selectedDate <= store.today {
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 3).fill(Theme.secondary).frame(width: 14, height: 14)
                        Text("実際")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .font(.system(size: 13, weight: .semibold))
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
                            columns(pace, actual: done, away: clipped(actual.filter(\.isAway), first, last), first: first, nowMinute: nowMinute)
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

    /// 離脱の区間を、出している時間の範囲に切りとる
    private func clipped(_ blocks: [ActualBlock], _ first: Int, _ last: Int) -> [ActualBlock] {
        blocks.compactMap { block in
            var block = block
            block.start = max(first, block.start)
            block.end = min(last, block.end)
            return block.end > block.start ? block : nil
        }
    }

    /// 予定と実際。
    /// 左の列 = もう時間がすぎた予定・動いている予定、右の列 = 実際、横いっぱい = これからの予定
    private func columns(_ pace: DayPace, actual: [ActualBlock], away: [ActualBlock], first: Int, nowMinute: Int?) -> some View {
        let now = nowMinute ?? 0
        let future = pace.entries.filter { $0.state == .waiting && $0.start >= now }
        let past = pace.entries.filter { !($0.state == .waiting && $0.start >= now) }
        // 右の列で、今から先に続く分(動いているタイマーの、のこりの時間)
        let rests = nowMinute == nil ? [] : past.filter { [.running, .paused, .waiting].contains($0.state) && $0.end > now }
        let pastLanes = Lanes.assign(past.map { ($0.id, $0.plannedStart, $0.plannedEnd) })
        let actualLanes = Lanes.assign(actual.map { ($0.id, $0.start, $0.end) })
        let futureLanes = Lanes.assign(future.map { ($0.id, $0.start, $0.end) })
        let heldIndex = future.firstIndex { $0.id == dragging } ?? 0
        return GeometryReader { geometry in
            let gap: CGFloat = 8
            let half = max(20, (geometry.size.width - gap) / 2)
            // 離脱がある日は、右の列の左のはしに、細い線の場所を取る
            let gutter: CGFloat = away.isEmpty ? 0 : 8
            let right = half + gap + gutter, rightWidth = half - gutter

            ForEach(past) { entry in
                let place = pastLanes[entry.id] ?? (0, 1)
                let width = half / CGFloat(place.count)
                planBox(entry, isNow: entry.state == .running || entry.state == .paused || (entry.plannedStart <= now && now < entry.plannedEnd))
                    .frame(width: max(8, width - 2), height: height(entry.plannedStart, entry.plannedEnd))
                    .offset(x: width * CGFloat(place.lane), y: y(entry.plannedStart, first))
            }

            ForEach(away) { block in
                let isCovered = actual.contains { $0.start < block.end && block.start < $0.end }
                HStack(alignment: .top, spacing: 6) {
                    Capsule().fill(SubjectStyle.color(for: DayTimeline.awaySubject)).frame(width: 4)
                    if height(block.start, block.end) >= 18, !isCovered {
                        Text("離脱").font(.system(size: 12, weight: .medium)).foregroundStyle(Color.appYellow)
                    }
                }
                .frame(height: height(block.start, block.end), alignment: .top)
                .offset(x: half + gap, y: y(block.start, first))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("離脱 \(ClockText.text(block.start))から\(ClockText.text(block.end))")
            }

            ForEach(rests) { entry in
                TintedBlock(color: SubjectStyle.color(for: entry.item.displaySubject), radius: 10, bar: 0)
                    .overlay(alignment: .bottomLeading) {
                        if height(now, entry.end) > 22 {
                            Text("\(ClockText.text(entry.end))まで").font(.system(size: 12, weight: .medium).monospacedDigit())
                                .foregroundStyle(Theme.text).padding(.horizontal, 8).padding(.vertical, 4)
                        }
                    }
                    .frame(width: rightWidth, height: height(now, entry.end))
                    .offset(x: right, y: y(now, first))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(entry.item.title) このままなら\(ClockText.text(entry.end))に終わります")
            }

            ForEach(Array(actual.enumerated()), id: \.element.id) { index, block in
                let place = actualLanes[block.id] ?? (0, 1)
                let width = rightWidth / CGFloat(place.count)
                actualBox(block)
                    .frame(width: max(8, width - 2), height: height(block.start, block.end), alignment: .topLeading)
                    .clipShape(shape(block.start, block.end))
                    // 開いたとき: 上から下へ、順番に伸びる
                    .scaleEffect(y: shown ? 1 : 0.001, anchor: .top)
                    .animation(shown && !reduceMotion ? .easeOut(duration: 0.7).delay(Double(min(index, 5)) * 0.35) : nil, value: shown)
                    .offset(x: right + width * CGFloat(place.lane), y: y(block.start, first))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("実際 \(ClockText.text(block.start))から\(ClockText.text(block.end)) \(block.title)\(block.overMinutes > 0 ? " 予定より\(block.overMinutes)分のびた" : "")\(block.isLive ? " タイマー中" : "")")
            }

            ForEach(Array(future.enumerated()), id: \.element.id) { index, entry in
                let place = futureLanes[entry.id] ?? (0, 1)
                let area = futureArea(entry, past: past, rests: rests, now: now, half: half, right: right, rightWidth: rightWidth, full: geometry.size.width)
                let width = area.width / CGFloat(place.count)
                futureBox(entry, isHeld: dragging == entry.id)
                    .frame(width: max(8, width - (place.count > 1 ? 2 : 0)), height: height(entry.start, entry.end))
                    .shadow(color: dragging == entry.id ? Color.appBlue.opacity(0.5) : .clear, radius: 16, y: 6)
                    .scaleEffect(dragging == entry.id ? 1.02 : 1)
                    .offset(x: area.x + width * CGFloat(place.lane), y: y(entry.start, first))
                    .zIndex(dragging == entry.id ? 2 : 1)
                    // つかんだ予定は指についてくる。うしろの予定は、上から順番に押されて動く
                    .animation(reduceMotion ? nil : (dragging == entry.id ? .snappy(duration: 0.15)
                               : .spring(response: 0.4, dampingFraction: 0.62).delay(Double(max(0, min(index - heldIndex, 6))) * 0.09)),
                               value: entry.start)
                    .animation(reduceMotion ? nil : .pop(0.25), value: dragging == entry.id)
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// これからの予定を置く横の場所。ふつうは横いっぱい。動いているタイマーの「のこり」などと時間が重なるときだけ、あいている列に置く
    private func futureArea(_ entry: DayPace.Entry, past: [DayPace.Entry], rests: [DayPace.Entry], now: Int,
                            half: CGFloat, right: CGFloat, rightWidth: CGFloat, full: CGFloat) -> (x: CGFloat, width: CGFloat) {
        let hitsRight = rests.contains { entry.start < $0.end }
        let hitsLeft = past.contains { entry.start < $0.plannedEnd && $0.plannedStart < entry.end }
        switch (hitsLeft, hitsRight) {
        case (true, false): return (right, rightWidth)
        case (false, true): return (0, half)
        default: return (0, full)
        }
    }

    /// 時間がすぎた予定・動いている予定(左の列)
    private func planBox(_ entry: DayPace.Entry, isNow: Bool) -> some View {
        let color = SubjectStyle.color(for: entry.item.displaySubject)
        let total = height(entry.plannedStart, entry.plannedEnd)
        return Button { editing = entry.item } label: {
            TintedBlock(color: color, radius: radius(entry.plannedStart, entry.plannedEnd), bar: 4)
                .overlay(alignment: .topLeading) {
                    BlockText(title: entry.item.title, time: range(entry.plannedStart, entry.plannedEnd),
                              color: Theme.text, timeColor: Theme.soft, height: total, strikes: entry.state == .done)
                        .padding(.leading, 4)
                }
                .overlay {
                    if isNow { shape(entry.plannedStart, entry.plannedEnd).strokeBorder(color, lineWidth: 2) }
                }
                .clipShape(shape(entry.plannedStart, entry.plannedEnd))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("予定 \(ClockText.text(entry.plannedStart))から\(ClockText.text(entry.plannedEnd)) \(entry.item.title)")
    }

    /// これからの予定。題名の右に時刻を書く(長押しで、上下にずらせる。短く押すと直す画面)
    private func futureBox(_ entry: DayPace.Entry, isHeld: Bool) -> some View {
        let color = SubjectStyle.color(for: entry.item.displaySubject)
        let total = height(entry.start, entry.end)
        let isMoved = isHeld || moves[entry.id] != nil
        return TintedBlock(color: color, radius: radius(entry.start, entry.end), bar: 4)
            .overlay(alignment: .topLeading) {
                if total >= 11 {
                    let isSmall = total < 28
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(entry.item.title)
                            .font(.system(size: isSmall ? min(12, total - 2) : 15, weight: .semibold))
                            .foregroundStyle(Theme.text)
                            .lineLimit(isSmall ? 1 : max(1, Int((total - 10) / 19)))
                        Spacer(minLength: 0)
                        Text(range(entry.start, entry.end))
                            .font(.system(size: isSmall ? min(11, total - 2) : 13, weight: isMoved ? .semibold : .regular).monospacedDigit())
                            .foregroundStyle(isMoved ? Color.appNow : Theme.soft)
                            .fixedSize()
                    }
                    .padding(.leading, 12)
                    .padding(.trailing, 10)
                    .padding(.vertical, isSmall ? 0 : 6)
                    .frame(maxHeight: total < 34 ? .infinity : nil)
                }
            }
            .overlay {
                if isHeld { shape(entry.start, entry.end).strokeBorder(Color.appLink, lineWidth: 2) }
            }
            .overlay { holdDrag(entry) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("これから \(entry.item.title) \(ClockText.text(entry.start))から\(entry.shift != 0 ? " 予定より\(ClockText.difference(entry.shift))" : "")")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { editing = entry.item }
            .accessibilityHint("上下にスワイプすると5分ずつずらせます")
            .accessibilityAdjustableAction { direction in
                moves[entry.id] = clamp(entry.start + (direction == .increment ? 5 : -5), entry)
            }
    }

    /// 実際の箱の中身(科目の、こい色)
    private func actualBox(_ block: ActualBlock) -> some View {
        let total = height(block.start, block.end)
        let over = min(total, CGFloat(Double(block.overMinutes) * minuteHeight))
        return ZStack(alignment: .bottom) {
            SubjectStyle.fill(for: block.subject)
            if over > 0 {
                Color(hex: 0xFF8A3D).frame(height: max(3, over))
            }
            BlockText(title: block.title, time: range(block.start, block.end) + (block.isPaused ? "・停止中" : ""),
                      color: .white, timeColor: Theme.onBlue, height: total - (over < total - 20 ? over : 0), strikes: false)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            if over > 0, total >= 18 {
                Text("+\(block.overMinutes)分").font(.system(size: 11, weight: .bold).monospacedDigit()).foregroundStyle(.black)
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    .background(Color(hex: 0xFF8A3D), in: Capsule())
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
        HoldDragView(isEnabled: entry.canMove, onTap: { editing = entry.item }) {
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

/// 予定のブロックの下地: 科目のうすい色と、左のこい線(後ろの時刻の線が透けないように、背景の色も敷く)
private struct TintedBlock: View {
    let color: Color
    let radius: CGFloat
    /// 左の線の太さ(0 なら出さない)
    let bar: CGFloat
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack(alignment: .leading) {
            Theme.bg
            color.opacity(scheme == .dark ? 0.3 : 0.18)
            if bar > 0 { color.frame(width: bar) }
        }
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}
