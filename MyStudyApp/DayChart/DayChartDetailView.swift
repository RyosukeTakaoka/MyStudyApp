import SwiftUI

// 「この日の勉強」の円グラフをくわしく見る画面。小さい円グラフ(DayChartSection)をタップすると開く。
// 上の切りかえで3つの見かたを選べる:
// ・時間割: カレンダーの1日表示のように、0時〜24時を縦に並べる。左が予定、右が実測。
//           ブロックをタップすると「何時何分〜何時何分・何分間」と、予定とのずれが下に出る。
//           2本の指で広げるか、右下の ＋ で縦に拡大できる(最大14倍。1〜2分の短い記録も1つずつ見える)
// ・円: いつもの円グラフを、画面の横はばいっぱいに出す。円の上を指でなぞると、指の下の時刻と、そのとき何をしていたかが上に大きく出る。
//       区間が変わるたびに、軽くブルッとする
// ・ふりかえり: 予定とのずれ(「15分おくれて開始」「30分短かった」など)、予定になかった記録、空白の時間(合計つき)
// 記録や予定を書きかえることはしない(見るだけ)。小さい円グラフの見た目は変えない。
struct DayChartDetailView: View {
    let dayKey: String
    let timeline: DayTimeline

    enum Mode: String, CaseIterable, Identifiable {
        case timetable = "時間割"
        case ring = "円"
        case review = "ふりかえり"
        var id: String { rawValue }
    }

    @Environment(\.dismiss) private var dismiss
    @State private var mode: Mode = .timetable
    /// 選んでいる区間(予定か実測)
    @State private var selectedId: UUID?
    /// 画面を開いたときの「今」(0時からの分数。過ぎた日は 1440、これからの日は 0)
    @State private var nowMinute: Double = 1440
    @State private var isToday = false
    /// 時間割の拡大の倍率(見かたを切りかえても、この画面を閉じるまでは覚えておく)
    @State private var timetableScale: CGFloat = 1

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("見かた", selection: $mode) {
                    ForEach(Mode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.vertical, 8)

                switch mode {
                case .timetable:
                    DayTimetable(timeline: timeline, gaps: gaps, nowLine: isToday ? nowMinute : nil,
                                 scale: $timetableScale, selectedId: $selectedId)
                        .safeAreaInset(edge: .bottom) { selectedPanel }
                case .ring:
                    ringPage
                case .review:
                    reviewList
                }
            }
            .themedList()
            .navigationTitle(DayKey.displayText(dayKey))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("閉じる") { dismiss() }
                }
            }
        }
        .onAppear {
            let today = DayKey.today()
            isToday = dayKey == today
            nowMinute = DayReview.nowMinute(dayKey: dayKey, today: today,
                                            minutesOfDay: DayKey.minutesOfDay(Date()))
        }
    }

    // MARK: - 計算(毎回すぐ終わる大きさなので、その場で計算する)

    private var deviations: [DayReview.Deviation] {
        DayReview.deviations(timeline: timeline, nowMinute: nowMinute)
    }

    private var gaps: [DayReview.Gap] {
        DayReview.gaps(timeline: timeline, nowMinute: nowMinute)
    }

    /// 選んでいる区間(実測か予定か)
    private var selected: (segment: TimelineSegment, isPlan: Bool)? {
        guard let selectedId else { return nil }
        if let segment = timeline.segments.first(where: { $0.id == selectedId }) { return (segment, false) }
        if let segment = timeline.planSegments.first(where: { $0.id == selectedId }) { return (segment, true) }
        return nil
    }

    /// 選んだ区間の下に出す、予定とのずれのひとこと
    private func note(for segment: TimelineSegment, isPlan: Bool) -> String? {
        if isPlan {
            return deviations.first { $0.plan.id == segment.id }?.summary
        }
        guard let plan = DayReview.planFor(actualId: segment.id, timeline: timeline) else {
            return "予定になかった記録"
        }
        let summary = deviations.first { $0.plan.id == plan.id }?.summary ?? ""
        return "予定「\(plan.title)」\(DayTimeline.clock(plan.startMinute))〜\(DayTimeline.clock(plan.endMinute))"
            + (summary.isEmpty ? "" : "\n\(summary)")
    }

    // MARK: - 時間割の下の、選んだ区間

    @ViewBuilder
    private var selectedPanel: some View {
        if let selected {
            HStack(alignment: .top) {
                SelectedSegmentCard(segment: selected.segment, isPlan: selected.isPlan,
                                    note: note(for: selected.segment, isPlan: selected.isPlan))
                Button {
                    withAnimation(.easeOut(duration: 0.2)) { selectedId = nil }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
                .accessibilityLabel("閉じる")
            }
            .padding(12)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
            .padding(.horizontal)
            .padding(.bottom, 8)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    // MARK: - 円(指でなぞる)

    private var ringPage: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                // 円は横はばいっぱい。ただし、下の一覧が少しは見えるようにする(横向きや小さい画面のとき)
                ScrubbableRing(dayKey: dayKey, timeline: timeline, gaps: gaps,
                               side: max(200, min(geo.size.width - 8, geo.size.height - ScrubbableRing.readoutHeight - 130)),
                               selectedId: $selectedId)
                List {
                    if !timeline.subjectTotals.isEmpty {
                        subjectTotalsSection
                    }
                    if !timeline.segments.isEmpty {
                        Section("実際(内側の輪)") {
                            ForEach(timeline.segments) { segment in
                                segmentRow(segment) { toggle(segment) }
                            }
                        }
                    }
                    if !timeline.planSegments.isEmpty {
                        Section("予定(外側の輪)") {
                            ForEach(timeline.planSegments) { segment in
                                segmentRow(segment) { toggle(segment) }
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
            }
        }
    }

    private func toggle(_ segment: TimelineSegment) {
        withAnimation(.easeOut(duration: 0.2)) {
            selectedId = selectedId == segment.id ? nil : segment.id
        }
    }

    /// 時間割に切りかえて、その区間を選ぶ
    private func showInTimetable(_ id: UUID) {
        selectedId = id
        withAnimation(.easeInOut(duration: 0.2)) { mode = .timetable }
    }

    // MARK: - ふりかえり

    private var reviewList: some View {
        let deviations = self.deviations
        let unplanned = DayReview.unplanned(timeline: timeline)
        let gaps = self.gaps
        return List {
            Section {
                if deviations.isEmpty {
                    Text("この日は、時刻つきの予定がありません")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(deviations) { deviation in
                        Button { showInTimetable(deviation.plan.id) } label: {
                            DeviationRow(deviation: deviation)
                        }
                        .buttonStyle(.plain)
                    }
                }
            } header: {
                Text("予定とのずれ")
            } footer: {
                if !deviations.isEmpty {
                    let started = deviations.filter { !$0.actualIds.isEmpty }.count
                    Text("予定 \(deviations.count)件のうち、記録があるのは \(started)件です。前後\(DayReview.onTimeMargin)分までのずれは「時間どおり」にしています。行をタップすると時間割で見られます")
                }
            }

            if !unplanned.isEmpty {
                Section {
                    ForEach(unplanned) { segment in
                        segmentRow(segment) { showInTimetable(segment.id) }
                    }
                } header: {
                    Text("予定になかった記録")
                } footer: {
                    Text("合計 \(DayReview.span(Int(DayReview.unionMinutes(unplanned.map { ($0.startMinute, $0.endMinute) }).rounded())))")
                }
            }

            Section {
                if gaps.isEmpty {
                    Text(nowMinute <= 0 ? "まだこの日になっていません" : "空白の時間はありません")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(gaps) { gap in
                        HStack {
                            RoundedRectangle(cornerRadius: 2)
                                .strokeBorder(Color.secondary, style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                                .frame(width: 10, height: 10)
                            Text("\(DayTimeline.clock(gap.startMinute))〜\(DayTimeline.clock(gap.endMinute))")
                                .font(.subheadline.monospacedDigit())
                            Spacer()
                            Text(DayReview.span(gap.minutes))
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                HStack {
                    Text("空白の時間")
                    Spacer()
                    if !gaps.isEmpty {
                        Text("合計 \(DayReview.span(DayReview.totalMinutes(of: gaps)))")
                            .monospacedDigit()
                    }
                }
            } footer: {
                Text("予定も記録も無い時間です。その日の最初の予定・記録から最後まで(今日は今まで)のあいだで、\(Int(DayReview.minimumGap))分以上のものを出しています")
            }

            if !timeline.subjectTotals.isEmpty {
                subjectTotalsSection
            }
        }
        .listStyle(.insetGrouped)
    }

    private var subjectTotalsSection: some View {
        Section("科目ごとの合計") {
            ForEach(timeline.subjectTotals) { total in
                HStack {
                    SubjectTag(subject: total.subject)
                    if !total.isStudy {
                        Text("勉強時間に入れない")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(NowNext.durationText(total.minutes))
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(total.isStudy ? Color.primary : Color.secondary)
                }
            }
        }
    }

    /// 一覧の1行
    private func segmentRow(_ segment: TimelineSegment, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Circle()
                    .fill(SubjectStyle.color(for: segment.subject))
                    .frame(width: 8, height: 8)
                Text("\(DayTimeline.clock(segment.startMinute))〜\(DayTimeline.clock(segment.endMinute))")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                Text(segment.title)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(NowNext.durationText(segment.minutes))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(selectedId == segment.id ? Color.accentColor.opacity(0.15) : nil)
    }
}

// MARK: - 時間割(縦に 0時〜24時)

private struct DayTimetable: View {
    let timeline: DayTimeline
    let gaps: [DayReview.Gap]
    /// 今の時刻の赤い線(今日だけ)
    let nowLine: Double?
    /// 拡大の倍率(縦にだけ大きくする)
    @Binding var scale: CGFloat
    @Binding var selectedId: UUID?

    /// 見せたい時刻と、それを画面のどの高さに置くか(0 = 上、1 = 下)
    private struct Focus: Equatable {
        var minute: Double
        var fraction: CGFloat
        var scale: CGFloat
    }
    @State private var focus: Focus?
    /// 指で広げはじめたときのようす(指のまん中の時刻が、広げても動かないようにする)
    @State private var pinchStart: Focus?
    /// 2本の指で広げているあいだ true(途中でやめても、自動で false にもどる)
    @GestureState private var isPinching = false
    /// 今どこまでスクロールしているか。変わるたびに描き直さないように、箱(class)に入れておく
    @State private var scroll = ScrollBox()

    private final class ScrollBox {
        var scrolled: CGFloat = 0
        var viewportHeight: CGFloat = 1
    }

    /// 1分あたりの高さ
    private var pointsPerMinute: CGFloat { TimetableZoom.basePointsPerMinute * scale }
    private static let markerId = "timetable-focus"
    private static let space = "timetable-scroll"
    private static let labelWidth: CGFloat = 46
    private static let columnGap: CGFloat = 6
    private static let topPadding: CGFloat = 10
    private static let trailingPadding: CGFloat = 10

    var body: some View {
        GeometryReader { geo in
            let columns = Columns(width: geo.size.width)
            VStack(spacing: 0) {
                header(columns)
                Divider()
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        content(columns)
                            .background {
                                // スクロールした長さを覚えておく(拡大するとき、見ている時刻を動かさないため)
                                GeometryReader { inner in
                                    let top = inner.frame(in: .named(Self.space)).minY
                                    Color.clear.onChange(of: top, initial: true) { scroll.scrolled = -top }
                                }
                            }
                    }
                    .coordinateSpace(name: Self.space)
                    .background {
                        GeometryReader { outer in
                            Color.clear.onChange(of: outer.size.height, initial: true) {
                                scroll.viewportHeight = max(outer.size.height, 1)
                            }
                        }
                    }
                    .scrollDisabled(isPinching)
                    .simultaneousGesture(pinch)
                    .overlay(alignment: .bottomTrailing) { zoomButtons }
                    .onAppear {
                        proxy.scrollTo(Self.markerId, anchor: UnitPoint(x: 0, y: start.fraction))
                    }
                    .onChange(of: focus) {
                        guard let focus else { return }
                        proxy.scrollTo(Self.markerId, anchor: UnitPoint(x: 0, y: focus.fraction))
                    }
                    .onChange(of: isPinching) {
                        if !isPinching { pinchStart = nil }
                    }
                    .onChange(of: selectedId) {
                        // 選んだ区間が、まるごと画面の外にあるときだけ、見えるところまで動かす
                        // (長い区間は、始まりが画面の上に出ていても、押したところから動かさない)
                        guard let segment = selectedSegment else { return }
                        let top = y(segment.startMinute) - scroll.scrolled
                        let bottom = y(segment.endMinute) - scroll.scrolled
                        guard bottom < 0 || top > scroll.viewportHeight * 0.9 else { return }
                        focus = Focus(minute: segment.startMinute, fraction: 0.25, scale: scale)
                    }
                }
            }
        }
    }

    // MARK: 拡大・縮小

    /// 2本の指で広げる・せばめる
    private var pinch: some Gesture {
        MagnifyGesture()
            .updating($isPinching) { _, state, _ in state = true }
            .onChanged { value in
                let begin = pinchStart ?? Focus(minute: minute(atViewportY: value.startLocation.y),
                                                fraction: value.startLocation.y / scroll.viewportHeight,
                                                scale: scale)
                if pinchStart == nil { pinchStart = begin }
                zoom(to: begin.scale * value.magnification, minute: begin.minute, fraction: begin.fraction)
            }
    }

    private func minute(atViewportY y: CGFloat) -> Double {
        TimetableZoom.minute(viewportY: y, scrolled: scroll.scrolled, topPadding: Self.topPadding, scale: scale)
    }

    /// 倍率を変える。minute の時刻が、画面の同じ高さ(fraction)に残るようにスクロールも合わせる
    private func zoom(to newScale: CGFloat, minute: Double, fraction: CGFloat) {
        let newScale = TimetableZoom.clamped(newScale)
        guard newScale != scale else { return }
        scale = newScale
        focus = Focus(minute: minute, fraction: min(max(fraction, 0), 1), scale: newScale)
    }

    /// ボタンのときは、選んでいる区間が見えていればそこを、なければ画面のまん中の時刻を、動かさずに拡大する
    private func zoomByButton(to newScale: CGFloat) {
        var viewportY = scroll.viewportHeight / 2
        if let selectedStart, isVisible(selectedStart) {
            viewportY = y(selectedStart) - scroll.scrolled
        }
        zoom(to: newScale, minute: minute(atViewportY: viewportY), fraction: viewportY / scroll.viewportHeight)
    }

    /// その時刻が、今画面に見えているか
    private func isVisible(_ minute: Double) -> Bool {
        let position = y(minute) - scroll.scrolled
        return position >= 0 && position <= scroll.viewportHeight * 0.9
    }

    private var zoomButtons: some View {
        let smaller = TimetableZoom.previous(before: scale)
        let larger = TimetableZoom.next(after: scale)
        return HStack(spacing: 0) {
            Button { if let smaller { zoomByButton(to: smaller) } } label: {
                Image(systemName: "minus.magnifyingglass").frame(width: 44, height: 40)
            }
            .disabled(smaller == nil)
            .accessibilityLabel("時間割を小さくする")
            Text(TimetableZoom.label(scale))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(minWidth: 40)
            Button { if let larger { zoomByButton(to: larger) } } label: {
                Image(systemName: "plus.magnifyingglass").frame(width: 44, height: 40)
            }
            .disabled(larger == nil)
            .accessibilityLabel("時間割を大きくする")
        }
        .background(.regularMaterial, in: Capsule())
        .overlay { Capsule().strokeBorder(Color.secondary.opacity(0.25), lineWidth: 0.5) }
        .padding(10)
    }

    /// 列の位置
    private struct Columns {
        let width: CGFloat
        var planX: CGFloat { DayTimetable.labelWidth }
        var columnWidth: CGFloat {
            max(40, (width - DayTimetable.labelWidth - DayTimetable.trailingPadding - DayTimetable.columnGap) / 2)
        }
        var actualX: CGFloat { planX + columnWidth + DayTimetable.columnGap }
        var rightEdge: CGFloat { actualX + columnWidth }
    }

    private func header(_ columns: Columns) -> some View {
        ZStack(alignment: .topLeading) {
            Text("予定")
                .frame(width: columns.columnWidth)
                .offset(x: columns.planX)
            Text("実測")
                .frame(width: columns.columnWidth)
                .offset(x: columns.actualX)
        }
        .font(.caption.bold())
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 4)
    }

    private func y(_ minute: Double) -> CGFloat {
        Self.topPadding + CGFloat(minute) * pointsPerMinute
    }

    private func height(_ start: Double, _ end: Double) -> CGFloat {
        max(CGFloat(end - start) * pointsPerMinute, 6)
    }

    private func content(_ columns: Columns) -> some View {
        ZStack(alignment: .topLeading) {
            // 下の層: 1時間ごとの行
            VStack(spacing: 0) {
                Color.clear.frame(height: Self.topPadding)
                ForEach(0..<24, id: \.self) { hour in
                    HourRow(hour: hour, labelWidth: Self.labelWidth, pointsPerMinute: pointsPerMinute,
                            tickMinutes: TimetableZoom.tickMinutes(scale: scale))
                        .frame(height: 60 * pointsPerMinute)
                }
                HourRow(hour: 24, labelWidth: Self.labelWidth)
                    .frame(height: Self.topPadding * 2, alignment: .top)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                withAnimation(.easeOut(duration: 0.2)) { selectedId = nil }
            }

            // スクロールの目印(見せたい時刻の高さに置く、見えない1本の線)
            VStack(spacing: 0) {
                Color.clear.frame(width: 1, height: y(focus?.minute ?? start.minute))
                Color.clear.frame(width: 1, height: 1).id(Self.markerId)
            }
            .allowsHitTesting(false)

            // 空白の時間(予定も記録も無い時間)
            ForEach(gaps) { gap in
                GapBlock(minutes: gap.minutes, height: height(gap.startMinute, gap.endMinute))
                    .frame(width: columns.rightEdge - columns.planX, height: height(gap.startMinute, gap.endMinute))
                    .offset(x: columns.planX, y: y(gap.startMinute))
                    .allowsHitTesting(false)
            }

            // 予定(左)
            ForEach(timeline.planSegments) { segment in
                block(segment, isPlan: true, x: columns.planX, width: columns.columnWidth)
            }

            // 実測(右)。タイマーを同時に動かした区間は、横に並べる
            let laneCount = max(1, timeline.laneCount)
            let laneWidth = columns.columnWidth / CGFloat(laneCount)
            ForEach(timeline.segments) { segment in
                block(segment, isPlan: false,
                      x: columns.actualX + CGFloat(segment.lane) * laneWidth,
                      width: laneWidth - (laneCount > 1 ? 2 : 0))
            }

            // 今の時刻
            if let nowLine, nowLine > 0, nowLine < 1440 {
                HStack(spacing: 0) {
                    Circle().fill(Color.appRed).frame(width: 7, height: 7)
                    Rectangle().fill(Color.appRed).frame(height: 1.5)
                }
                .frame(width: columns.rightEdge - columns.planX + 4)
                .offset(x: columns.planX - 4, y: y(nowLine) - 3.5)
                .allowsHitTesting(false)
            }
        }
        .padding(.bottom, 64)   // いちばん下の区間が、拡大ボタンにかくれないように
    }

    private func block(_ segment: TimelineSegment, isPlan: Bool, x: CGFloat, width: CGFloat) -> some View {
        let h = height(segment.startMinute, segment.endMinute)
        return TimetableBlock(segment: segment, isPlan: isPlan, isSelected: selectedId == segment.id, height: h)
            .frame(width: width, height: h)
            // 短い区間もタップしやすいように、当たりを上下に少し広げる
            .contentShape(Rectangle().inset(by: h < 20 ? -6 : 0))
            .onTapGesture {
                withAnimation(.easeOut(duration: 0.2)) {
                    selectedId = selectedId == segment.id ? nil : segment.id
                }
            }
            .offset(x: x, y: y(segment.startMinute))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(isPlan ? "予定" : "実測") \(segment.title) \(DayTimeline.clock(segment.startMinute))から\(DayTimeline.clock(segment.endMinute))")
            .accessibilityAddTraits(.isButton)
    }

    private var selectedSegment: TimelineSegment? {
        guard let selectedId else { return nil }
        return (timeline.segments + timeline.planSegments).first { $0.id == selectedId }
    }

    private var selectedStart: Double? { selectedSegment?.startMinute }

    /// 開いたときに見せる時刻と高さ: 選んでいる区間 → 今(今日) → その日の最初の予定・記録 → 8時
    private var start: (minute: Double, fraction: CGFloat) {
        if let selectedStart { return (selectedStart, 0.25) }
        if let nowLine, nowLine > 0, nowLine < 1440 { return (nowLine, 0.4) }
        let first = (timeline.segments + timeline.planSegments).map(\.startMinute).min()
        return (first ?? 8 * 60, 0.1)
    }
}

/// 時間割の1時間の行(上に時刻と線。拡大したときは、あいだに細い線と「12:15」のような時刻も)
private struct HourRow: View {
    let hour: Int
    let labelWidth: CGFloat
    var pointsPerMinute: CGFloat = 0
    var tickMinutes: Int?

    var body: some View {
        ZStack(alignment: .topLeading) {
            line("\(hour):00", isHour: true)
            if let tickMinutes {
                ForEach(Array(stride(from: tickMinutes, to: 60, by: tickMinutes)), id: \.self) { minute in
                    line(DayTimeline.clock(Double(hour * 60 + minute)), isHour: false)
                        .offset(y: CGFloat(minute) * pointsPerMinute)
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func line(_ text: String, isHour: Bool) -> some View {
        HStack(alignment: .top, spacing: 0) {
            Text(text)
                .font(.caption2.monospacedDigit())
                .foregroundStyle(isHour ? .secondary : .tertiary)
                .frame(width: labelWidth - 6, alignment: .trailing)
                .padding(.trailing, 6)
                .offset(y: -7)
            Rectangle()
                .fill(Color.secondary.opacity(isHour ? 0.25 : 0.12))
                .frame(height: 0.5)
        }
    }
}

/// 時間割の1つの区間
private struct TimetableBlock: View {
    let segment: TimelineSegment
    let isPlan: Bool
    let isSelected: Bool
    let height: CGFloat

    var body: some View {
        let color = SubjectStyle.color(for: segment.subject)
        let shape = RoundedRectangle(cornerRadius: 5)
        shape
            .fill(color.opacity(isPlan ? 0.16 : 0.32))
            .overlay(alignment: .leading) {
                Rectangle().fill(color).frame(width: 3)
            }
            .overlay(alignment: .topLeading) {
                if height >= 15 {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(segment.title)
                            .font(.caption2.bold())
                            .lineLimit(height >= 40 ? 2 : 1)
                        if height >= 30 {
                            Text("\(DayTimeline.clock(segment.startMinute))〜\(DayTimeline.clock(segment.endMinute))")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                        }
                        if height >= 64 {
                            Text(NowNext.durationText(segment.minutes))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .padding(.leading, 6)
                    .padding(.trailing, 2)
                    .padding(.top, 1)
                }
            }
            .clipShape(shape)
            .overlay {
                if isSelected {
                    shape.stroke(Color.accentColor, lineWidth: 2)
                } else if isPlan {
                    // 予定は点線のふちにして、実測と見分けやすくする
                    shape.strokeBorder(color.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                }
            }
    }
}

/// 時間割の空白の時間
private struct GapBlock: View {
    let minutes: Int
    let height: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 5)
        shape
            .fill(Color.secondary.opacity(0.06))
            .overlay {
                shape.strokeBorder(Color.secondary.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
            .overlay {
                if height >= 16 {
                    Text("空白 \(DayReview.span(minutes))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
    }
}

// MARK: - 円(指でなぞる)

private struct ScrubbableRing: View {
    let dayKey: String
    let timeline: DayTimeline
    let gaps: [DayReview.Gap]
    /// 円の大きさ(縦・横)
    let side: CGFloat
    @Binding var selectedId: UUID?

    /// 円の上の、時刻と中身を出すところの高さ
    static let readoutHeight: CGFloat = 96

    /// 指のある時刻(0時からの分数)。指を離しても、最後の場所を出したままにする
    @State private var fingerMinute: Double?

    /// 指の下にあるもの
    private struct Hit: Equatable {
        var actuals: [TimelineSegment] = []
        var plan: TimelineSegment?
        var gap: DayReview.Gap?
        /// ブルッとさせるかどうかを決めるための目印(中身が変わったら変わる)
        var key: String {
            actuals.map(\.id.uuidString).joined() + (plan?.id.uuidString ?? "") + (gap.map { "\($0.startMinute)" } ?? "")
        }
    }

    var body: some View {
        let hit = fingerMinute.map(hit(at:))
        VStack(spacing: 6) {
            readout(hit)
                .frame(height: Self.readoutHeight, alignment: .top)
                .padding(.horizontal)
            GeometryReader { geo in
                let layout = DayRingLayout(size: geo.size, laneCount: timeline.laneCount)
                ZStack {
                    DayRingChart(dayKey: dayKey, timeline: timeline, selectedId: selectedId)
                        .allowsHitTesting(false)
                    if let fingerMinute {
                        // 指の時刻を指す針
                        Path { path in
                            path.move(to: layout.center)
                            path.addLine(to: layout.point(radius: layout.outer + 6, minute: fingerMinute))
                        }
                        .stroke(Color.primary.opacity(0.7), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                        Circle()
                            .fill(Color.primary)
                            .frame(width: 8, height: 8)
                            .position(layout.point(radius: layout.outer + 6, minute: fingerMinute))
                    }
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            scrub(to: value.location, layout: layout)
                        }
                )
            }
            .frame(width: side, height: side)
        }
        .padding(.top, 4)
        .sensoryFeedback(.selection, trigger: hit?.key ?? "")
    }

    private func scrub(to location: CGPoint, layout: DayRingLayout) {
        // まん中のすぐ近くは向きが定まらないので、何もしない
        let radius = hypot(location.x - layout.center.x, location.y - layout.center.y)
        guard radius > 12 else { return }
        let minute = layout.minute(at: location)
        fingerMinute = minute
        let found = hit(at: minute)
        // 指が予定の輪(外側)の上なら予定を、それ以外は実際を選ぶ
        let onPlanRing = radius > layout.actualOuter + 2
        let next = onPlanRing ? (found.plan?.id ?? found.actuals.first?.id) : (found.actuals.first?.id ?? found.plan?.id)
        if next != selectedId { selectedId = next }
    }

    private func hit(at minute: Double) -> Hit {
        var hit = Hit()
        hit.actuals = timeline.segments
            .filter { minute >= $0.startMinute && minute < $0.endMinute }
            .sorted { $0.lane < $1.lane }
        hit.plan = timeline.planSegments.first { minute >= $0.startMinute && minute < $0.endMinute }
        if hit.actuals.isEmpty && hit.plan == nil {
            hit.gap = gaps.first { minute >= $0.startMinute && minute < $0.endMinute }
        }
        return hit
    }

    @ViewBuilder
    private func readout(_ hit: Hit?) -> some View {
        if let fingerMinute, let hit {
            VStack(alignment: .leading, spacing: 4) {
                Text(DayTimeline.clock(fingerMinute))
                    .font(.system(size: 34, weight: .bold).monospacedDigit())
                    .contentTransition(.numericText())
                if hit.actuals.isEmpty && hit.plan == nil {
                    Text(hit.gap.map { "空白の時間(\(DayTimeline.clock($0.startMinute))〜\(DayTimeline.clock($0.endMinute))・\(DayReview.span($0.minutes)))" }
                         ?? "予定も記録もありません")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(hit.actuals) { segment in
                        readoutLine(label: "実測", segment: segment)
                    }
                    if let plan = hit.plan {
                        readoutLine(label: "予定", segment: plan)
                    } else {
                        Text("予定  なし")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(spacing: 6) {
                Image(systemName: "hand.point.up.left")
                    .font(.title2)
                    .foregroundStyle(.secondary)
                Text("円の上を指でなぞると、その時刻に何をしていたかがここに出ます")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 12)
        }
    }

    private func readoutLine(label: String, segment: TimelineSegment) -> some View {
        HStack(spacing: 6) {
            Text(label)
                .font(.caption.bold())
                .foregroundStyle(.secondary)
            Circle()
                .fill(SubjectStyle.color(for: segment.subject))
                .frame(width: 8, height: 8)
            Text(segment.title)
                .font(.subheadline.bold())
                .lineLimit(1)
            Text("\(DayTimeline.clock(segment.startMinute))〜\(DayTimeline.clock(segment.endMinute))・\(NowNext.durationText(segment.minutes))")
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .layoutPriority(1)
        }
    }
}

// MARK: - ふりかえりの1行

private struct DeviationRow: View {
    let deviation: DayReview.Deviation

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(iconColor)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Circle()
                        .fill(SubjectStyle.color(for: deviation.plan.subject))
                        .frame(width: 8, height: 8)
                    Text(deviation.plan.title)
                        .font(.subheadline.bold())
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text("\(DayTimeline.clock(deviation.plan.startMinute))〜\(DayTimeline.clock(deviation.plan.endMinute))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                if let statusText = deviation.statusText {
                    Text(statusText)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    if let startText = deviation.startText {
                        Text(startText).font(.footnote)
                    }
                    if let lengthText = deviation.lengthText {
                        Text(lengthText).font(.footnote)
                    }
                }
            }
        }
        .contentShape(Rectangle())
    }

    private var icon: String {
        switch deviation.status {
        case .upcoming: return "clock"
        case .notStarted, .missed: return "circle.dashed"
        case .inProgress: return "play.circle"
        case .done: return "checkmark.circle"
        }
    }

    private var iconColor: Color {
        switch deviation.status {
        case .done: return .appGreen
        case .inProgress: return .accentColor
        default: return .secondary
        }
    }
}

// MARK: - 選んだ区間のくわしい時刻

private struct SelectedSegmentCard: View {
    let segment: TimelineSegment
    let isPlan: Bool
    /// 予定とのずれのひとこと
    var note: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Circle()
                    .fill(SubjectStyle.color(for: segment.subject))
                    .frame(width: 12, height: 12)
                Text(segment.title)
                    .font(.headline)
                    .lineLimit(2)
                Spacer(minLength: 4)
                Text(isPlan ? "予定" : "実測")
                    .font(.caption.bold())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.secondary.opacity(0.15), in: Capsule())
            }
            HStack(alignment: .firstTextBaseline) {
                Text("\(DayTimeline.clock(segment.startMinute)) 〜 \(DayTimeline.clock(segment.endMinute))")
                    .font(.title3.bold().monospacedDigit())
                Spacer()
                Text(NowNext.durationText(segment.minutes))
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            if let note, !note.isEmpty {
                Text(note)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
