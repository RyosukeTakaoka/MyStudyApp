import SwiftUI

/// 月のカレンダー(日曜はじまり)。日ごとの細い線 = 予定のうち、できた割合(のびた日はオレンジ)。
/// 日付を押すと、そのマスが広がって、その日の予定が出る
struct CalendarMonthView: View {
    let store: DayStore
    /// 「この日を開く」が押されたとき(その日の「日」の画面を開く)
    let onSelect: (String) -> Void

    @State private var monthStart: String
    @State private var items: [PlanItem] = []
    @State private var results: [String: DayResult] = [:]
    @State private var isLoading = false
    /// マスの場所(広がる動きの始まりに使う)
    @State private var frames: [String: CGRect] = [:]
    /// 広げている日と、広がりぐあい
    @State private var zoomed: String?
    @State private var zoom = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)

    init(store: DayStore, onSelect: @escaping (String) -> Void) {
        self.store = store
        self.onSelect = onSelect
        _monthStart = State(initialValue: CalendarMath.monthStart(of: store.selectedDate))
    }

    var body: some View {
        let stats = CalendarMath.stats(items)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                LazyVGrid(columns: columns, spacing: 4) {
                    ForEach(["日", "月", "火", "水", "木", "金", "土"], id: \.self) { day in
                        Text(day).font(.system(size: 12)).foregroundStyle(Theme.secondary).padding(.bottom, 4)
                    }
                    ForEach(Array(CalendarMath.grid(monthStart: monthStart).enumerated()), id: \.offset) { _, key in
                        if let key { cell(key) } else { Color.clear.frame(height: 56) }
                    }
                }
                percentCard
                summary(stats: stats)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .coordinateSpace(name: "month")
        .overlay { zoomCard }
        .task(id: "\(monthStart)|\(store.lastSyncSucceededAt?.timeIntervalSince1970 ?? 0)") { await load() }
    }

    private var header: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(String(monthStart.prefix(4)))年").font(.system(size: 15)).foregroundStyle(Theme.secondary)
                Text("\(Int(monthStart.dropFirst(5).prefix(2)) ?? 0)月").font(.system(size: 34, weight: .bold)).foregroundStyle(Theme.text)
                    .accessibilityAddTraits(.isHeader)
            }
            if isLoading { ProgressView().controlSize(.small).padding(.bottom, 12) }
            Spacer()
            arrow("chevron.left", "前の月", -1)
            arrow("chevron.right", "次の月", 1)
        }
    }

    private func arrow(_ icon: String, _ label: String, _ value: Int) -> some View {
        Button { monthStart = CalendarMath.addingMonths(value, to: monthStart) } label: {
            Image(systemName: icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.soft)
                .frame(width: 44, height: 44)
                .background(Theme.card, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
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

    // MARK: 日付のマス

    private func cell(_ key: String) -> some View {
        let isToday = key == store.today
        let result = results[key]
        let percent = result?.percent
        let isLate = !(result?.stoppedEarly ?? false) && (result?.lateMinutes ?? 0) > 0
        return Button { open(key) } label: {
            VStack(spacing: 6) {
                Text("\(Int(key.suffix(2)) ?? 0)")
                    .font(.system(size: 17, weight: .semibold).monospacedDigit())
                    .foregroundStyle(isToday ? Color.white : (percent != nil ? Theme.text : Theme.secondary))
                // 予定のうち、できた割合
                ZStack(alignment: .leading) {
                    Capsule().fill(isToday ? Color.white.opacity(0.3) : Theme.line)
                    if let percent {
                        Capsule().fill(isToday ? Color.white : (isLate ? Color.appNow : .appLink)).frame(width: 24 * CGFloat(percent) / 100)
                    }
                }
                .frame(width: 24, height: 4)
                .opacity(percent != nil || isToday ? 1 : 0)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 56)
            .background(isToday ? Color.appBlue : Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                if key == store.selectedDate, !isToday {
                    RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.appLink, lineWidth: 1.5)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(ShrinkStyle())
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("month")) } action: { frames[key] = $0 }
        .accessibilityLabel(DayKey.displayText(key))
        .accessibilityValue(percent.map { "予定の\($0)%" } ?? (isToday ? "今日" : ""))
    }

    private struct ShrinkStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label.scaleEffect(configuration.isPressed ? 0.9 : 1)
                .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
        }
    }

    // MARK: 広がるカード

    private func open(_ key: String) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        zoom = 0
        zoomed = key
        withAnimation(reduceMotion ? nil : .timingCurve(0.3, 0.9, 0.3, 1, duration: 0.42)) { zoom = 1 }
    }

    private func close() {
        guard !reduceMotion else { zoomed = nil; return }
        withAnimation(.easeInOut(duration: 0.28)) { zoom = 0 } completion: {
            if zoom == 0 { zoomed = nil }
        }
    }

    @ViewBuilder
    private var zoomCard: some View {
        if let key = zoomed {
            GeometryReader { geometry in
                let area = CGRect(x: 16, y: 8, width: geometry.size.width - 32, height: max(0, geometry.size.height - 24))
                let from = frames[key] ?? area.insetBy(dx: area.width * 0.4, dy: area.height * 0.4)
                ZStack(alignment: .topLeading) {
                    Color.black.opacity(0.6 * zoom).onTapGesture(perform: close).accessibilityHidden(true)
                    dayCard(key)
                        .opacity(zoom)
                        .frame(width: area.width, height: area.height, alignment: .top)
                        .background(Theme.card)
                        // 押したマスの形から、カードいっぱいまで広げる
                        .clipShape(GrowShape(from: from.offsetBy(dx: -area.minX, dy: -area.minY), progress: zoom))
                        .offset(x: area.minX, y: area.minY)
                }
            }
            .accessibilityAddTraits(.isModal)
        }
    }

    private struct GrowShape: Shape {
        let from: CGRect
        var progress: Double
        var animatableData: Double {
            get { progress }
            set { progress = newValue }
        }

        func path(in rect: CGRect) -> Path {
            func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * CGFloat(progress) }
            let now = CGRect(x: mix(from.minX, rect.minX), y: mix(from.minY, rect.minY),
                             width: max(1, mix(from.width, rect.width)), height: max(1, mix(from.height, rect.height)))
            return Path(roundedRect: now, cornerRadius: mix(14, 24), style: .continuous)
        }
    }

    private func dayCard(_ key: String) -> some View {
        let blocks = DayPace.timed(items.filter { $0.date == key })
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(DayKey.displayText(key)).font(.system(size: 15)).foregroundStyle(Theme.secondary)
                    Text(endText(key, planned: blocks.map(\.end).max())).font(.system(size: 22, weight: .bold)).foregroundStyle(Theme.text)
                    if let late = results[key]?.lateMinutes, late != 0, results[key]?.stoppedEarly == false {
                        Pill(text: ClockText.lateText(late), color: late > 0 ? .appNow : .appDone).padding(.top, 4)
                    }
                }
                Spacer()
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.soft)
                        .frame(width: 44, height: 44).background(Theme.raised, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("閉じる")
            }
            .padding(16)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(blocks, id: \.item.id) { block in
                        Rectangle().fill(Theme.raised).frame(height: 1)
                        HStack(spacing: 12) {
                            Text(ClockText.text(block.start)).font(.system(size: 15).monospacedDigit()).foregroundStyle(Theme.secondary)
                                .frame(width: 48, alignment: .leading)
                            Text(block.item.title).font(.system(size: 17)).foregroundStyle(Theme.text)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            mark(block.item, length: block.end - block.start)
                        }
                        .padding(.horizontal, 16).padding(.vertical, 12)
                        .frame(minHeight: 56)
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            Button("この日を開く") { onSelect(key) }
                .buttonStyle(PrimaryButtonStyle())
                .padding(16)
        }
    }

    @ViewBuilder
    private func mark(_ item: PlanItem, length: Int) -> some View {
        let over = PaceMath.over(item)
        if over > 0 {
            Text("+\(over)分").font(.system(size: 13, weight: .semibold).monospacedDigit()).foregroundStyle(Color.appNow)
        } else if item.done {
            Text("できた").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.appDone)
        } else if let actual = item.actualMinutes, actual > 0 {
            Text("\(actual)分 / \(length)分").font(.system(size: 13).monospacedDigit()).foregroundStyle(Theme.secondary)
        }
    }

    private func endText(_ key: String, planned: Int?) -> String {
        if key < store.today {
            if let end = results[key]?.actualEnd { return "\(ClockText.text(end)) に終わりました" }
            return "記録はありません"
        }
        guard let planned else { return "予定はまだありません" }
        return "\(ClockText.text(planned)) に終わる予定"
    }

    // MARK: 下のカード

    /// 「12月の25日間 / 予定の 84% をできています」
    @ViewBuilder
    private var percentCard: some View {
        let last = min(CalendarMath.monthEnd(monthStart), store.today)
        let study = items.filter { $0.isStudy && $0.date <= last }
        let planned = PaceMath.plannedSoFar(study, now: Date())
        if last >= monthStart, planned > 0 {
            let percent = min(100, Int((Double(study.reduce(0) { $0 + PaceMath.achieved($1) }) / Double(planned) * 100).rounded()))
            VStack(alignment: .leading, spacing: 2) {
                Text("\(Int(monthStart.dropFirst(5).prefix(2)) ?? 0)月の\(DayKey.keys(from: monthStart, to: last).count)日間")
                    .font(.system(size: 13)).foregroundStyle(Theme.soft)
                (Text("予定の ") + Text("\(percent)%").foregroundStyle(Color.appDone)
                    + Text(last == store.today ? " をできています" : " をできました"))
                    .font(.system(size: 22, weight: .bold).monospacedDigit())
                    .foregroundStyle(Theme.text)
            }
            .card(padding: EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
        }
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
