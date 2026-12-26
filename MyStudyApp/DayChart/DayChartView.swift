import SwiftUI

// 終わった日の「勉強した時間帯」の円グラフ。
// 上が 0時(24時)で、時計回りに1日をぐるっと1周します。
// 外側の太い輪 = 実際(タイマー・Anki タブの記録)を科目の色で、
// 内側の細い輪 = 予定 を同じ科目の色でうすく塗ります。まん中に日付と合計時間(実際)を出します。
// 今日は、いまの時刻にオレンジの線を引きます。合計の数字は、別のまとまり(DayStatsSection)に大きく出します。
/// 大きな円グラフの画面に渡すもの(タップしたときの形のまま見せる)
struct DayChartDetail: Identifiable {
    let id = UUID()
    let dayKey: String
    let timeline: DayTimeline
}

struct DayChartSection: View {
    let dayKey: String
    /// 読みこんだ記録(DayTimelineLoader が読む。「時間の使い方」と「この日の記録」でも使うので、画面が持つ)
    let timeline: DayTimeline
    let isLoading: Bool
    /// その日の予定(内側の輪に描く)
    var plans: [PlanItem] = []
    /// 円グラフをタップしたとき(大きな円グラフの画面は、呼んだ画面のほうで開く)。
    /// リストの中から画面を開くと、リストが描き直されたときに1回目で閉じてしまうことがあるため
    var onOpenDetail: (DayChartDetail) -> Void = { _ in }

    var body: some View {
        Section("この日の勉強") {
            if isLoading && timeline.segments.isEmpty && planSegments.isEmpty {
                HStack {
                    Spacer()
                    ProgressView()
                    Spacer()
                }
            } else if timeline.segments.isEmpty && planSegments.isEmpty {
                Text("この日のタイマーの記録はありません")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                // タップすると、大きな円グラフ(拡大・区間の時刻つき)を開く
                Button {
                    onOpenDetail(DayChartDetail(dayKey: dayKey, timeline: shown))
                } label: {
                    DayRingChart(dayKey: dayKey, timeline: shown)
                        .frame(maxWidth: 380)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("タップすると、円グラフを大きくして、くわしい時刻を見られます")
                DayRingLegend()
                if timeline.segments.isEmpty {
                    Text("この日のタイマーの記録はありません")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    /// 予定の輪(予定を直したら、読み直さなくてもすぐ描き直す)
    private var planSegments: [TimelineSegment] { DayTimeline.planSegments(items: plans, dayKey: dayKey) }

    /// 描く形(実測は読みこんだもの、予定は今の予定)
    private var shown: DayTimeline {
        var t = timeline
        t.planSegments = planSegments
        return t
    }
}

/// 何時から何時まで何をしたかの一覧。行が多いので、画面のいちばん下(ふりかえりの下)に置き、折りたためるようにする
struct DayRecordSection: View {
    let timeline: DayTimeline
    /// 開いているか(はじめは閉じておく。端末が覚えているので、次に開いたときも同じ)
    @AppStorage("day.recordsExpanded") private var isExpanded = false

    var body: some View {
        if !timeline.segments.isEmpty {
            Section {
                // 見出しを押すと、開く・閉じる
                DisclosureGroup(isExpanded: $isExpanded) {
                    ForEach(timeline.segments) { segment in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Circle()
                                .fill(SubjectStyle.color(for: segment.subject))
                                .frame(width: 8, height: 8)
                            Text("\(DayTimeline.clock(segment.startMinute))〜\(DayTimeline.clock(segment.endMinute))")
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(.secondary)
                            Text(segment.title)
                                .font(.subheadline)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Text("\(segment.minutes)分")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                } label: {
                    Label("この日の記録(\(timeline.segments.count)件)", systemImage: "list.bullet")
                        .font(.subheadline)
                }
            }
        }
    }
}

/// 円グラフの輪の大きさ(どこに何を描くか)。描くときと、タップした場所を調べるときで同じ計算を使う
struct DayRingLayout {
    let center: CGPoint
    /// 実測の輪(外側・太い)
    let outer: CGFloat
    let inner: CGFloat
    /// 予定の輪(内側・細い)
    let planInner: CGFloat
    let planOuter: CGFloat
    /// 実測の輪の、1本ぶんの太さ(タイマーを同時に動かしたときは、輪が何本かに分かれる)
    let laneWidth: CGFloat
    let laneCount: Int
    /// 文字の大きさの倍率(拡大したとき、文字も少し大きくする)
    let textScale: CGFloat

    init(size: CGSize, laneCount: Int, textScale: CGFloat = 1) {
        let side = min(size.width, size.height)
        center = CGPoint(x: size.width / 2, y: size.height / 2)
        outer = side / 2 - 22 * textScale           // 外側に時刻の数字を書く分あける
        planInner = outer * 0.48
        planOuter = planInner + (outer - planInner) * 0.28
        inner = planOuter + 3                        // 予定とのあいだを少しあける
        self.laneCount = max(1, laneCount)
        laneWidth = (outer - inner) / CGFloat(self.laneCount)
        self.textScale = textScale
    }

    /// 拡大の倍率 → 文字の倍率(円ほどは大きくしない)
    static func textScale(zoom: CGFloat) -> CGFloat {
        1 + (max(zoom, 1) - 1) * 0.35
    }

    /// 0時からの分数 → 角度(上が 0時、時計回り)
    static func angle(minute: Double) -> Angle {
        .degrees(minute / 1440 * 360 - 90)
    }

    func point(radius: CGFloat, minute: Double) -> CGPoint {
        let angle = Self.angle(minute: minute)
        return CGPoint(x: center.x + radius * CGFloat(cos(angle.radians)),
                       y: center.y + radius * CGFloat(sin(angle.radians)))
    }

    /// 実測の区間の、輪の外側と内側
    func laneRadii(_ lane: Int) -> (inner: CGFloat, outer: CGFloat) {
        let laneOuter = outer - CGFloat(lane) * laneWidth
        return (laneOuter - laneWidth, laneOuter)
    }

    /// 区間のまん中の点(題名を書く場所・拡大したときに見せる場所)
    func midPoint(of segment: TimelineSegment, isPlan: Bool) -> CGPoint {
        let mid = (segment.startMinute + segment.endMinute) / 2
        if isPlan { return point(radius: (planInner + planOuter) / 2, minute: mid) }
        let radii = laneRadii(segment.lane)
        return point(radius: (radii.inner + radii.outer) / 2, minute: mid)
    }

    /// 画面の点 → 0時からの分数
    func minute(at point: CGPoint) -> Double {
        let degrees = atan2(Double(point.y - center.y), Double(point.x - center.x)) * 180 / .pi + 90
        let normalized = (degrees.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
        return normalized / 360 * 1440
    }

    /// タップした点にある区間(無ければ nil)。短い区間もタップしやすいように、少し広めに当たりをとる
    func hit(_ point: CGPoint, timeline: DayTimeline) -> TimelineSegment? {
        let radius = CGFloat(hypot(Double(point.x - center.x), Double(point.y - center.y)))
        let tapMinute = minute(at: point)

        let candidates: [TimelineSegment]
        let ringRadius: CGFloat
        if radius >= inner - 4 && radius <= outer + 6 {
            let lane = min(max(Int((outer - radius) / laneWidth), 0), laneCount - 1)
            candidates = timeline.segments.filter { $0.lane == lane }
            ringRadius = radius
        } else if radius >= planInner - 6 && radius < inner - 4 {
            candidates = timeline.planSegments
            ringRadius = (planInner + planOuter) / 2
        } else {
            return nil
        }

        // 指の大きさ(約 8pt)ぶんを、分数に直した当たりの広さ
        let tolerance = Double(8 / max(ringRadius, 1)) / (2 * .pi) * 1440
        return candidates
            .filter { tapMinute >= $0.startMinute - tolerance && tapMinute <= $0.endMinute + tolerance }
            .min { distance(tapMinute, to: $0) < distance(tapMinute, to: $1) }
    }

    private func distance(_ minute: Double, to segment: TimelineSegment) -> Double {
        if minute < segment.startMinute { return segment.startMinute - minute }
        if minute > segment.endMinute { return minute - segment.endMinute }
        return 0
    }
}

/// 24時間の円グラフ本体
struct DayRingChart: View {
    let dayKey: String
    let timeline: DayTimeline
    /// 拡大の倍率(1 = ふつう)。大きいほど、細かい目盛りと区間の時刻を出す
    var zoom: CGFloat = 1
    /// 選んでいる区間(太い線でかこみ、ほかの区間はうすくする)
    var selectedId: UUID? = nil
    /// 区間をタップしたとき(nil のときはタップを受けない。小さい円グラフはタップで拡大画面を開くため)
    var onTapSegment: ((TimelineSegment?) -> Void)? = nil

    var body: some View {
        GeometryReader { proxy in
            let layout = DayRingLayout(size: proxy.size, laneCount: timeline.laneCount,
                                       textScale: DayRingLayout.textScale(zoom: zoom))
            let center = layout.center
            let outer = layout.outer
            let inner = layout.inner
            let planInner = layout.planInner
            let planOuter = layout.planOuter
            let ts = layout.textScale

            ZStack {
                // 1日ぶんの、うすい灰色の輪(実測・予定)
                ringPath(center: center, inner: inner, outer: outer, from: 0, to: 1440)
                    .fill(Theme.line)
                ringPath(center: center, inner: planInner, outer: planOuter, from: 0, to: 1440)
                    .fill(Theme.line)

                // 予定(内側・うすい色)
                ForEach(timeline.planSegments) { segment in
                    let isSelected = segment.id == selectedId
                    ringPath(center: center, inner: planInner, outer: planOuter,
                             from: segment.startMinute, to: segment.endMinute)
                        .fill(SubjectStyle.color(for: segment.subject).opacity(isSelected ? 0.6 : (selectedId == nil ? 0.4 : 0.2)))
                        .overlay {
                            ringPath(center: center, inner: planInner, outer: planOuter,
                                     from: segment.startMinute, to: segment.endMinute)
                                .stroke(isSelected ? Color.primary : Theme.bg,
                                        lineWidth: isSelected ? 2.5 : 1)
                        }
                }

                // 1時間ごとの細い線
                ForEach(0..<24, id: \.self) { hour in
                    Path { path in
                        path.move(to: layout.point(radius: planInner, minute: Double(hour * 60)))
                        path.addLine(to: layout.point(radius: outer, minute: Double(hour * 60)))
                    }
                    .stroke(Color.secondary.opacity(hour % 6 == 0 ? 0.35 : 0.15), lineWidth: hour % 6 == 0 ? 1 : 0.5)
                }

                // 拡大したときだけ: 輪の外に、15分(もっと拡大すると5分)ごとの短い目盛り
                if let step = fineTickStep {
                    Path { path in
                        for minute in stride(from: step, to: 1440, by: step) where minute % 60 != 0 {
                            let length: CGFloat = (minute % 30 == 0 ? 6 : (minute % 15 == 0 ? 4 : 2.5)) * ts
                            path.move(to: layout.point(radius: outer, minute: Double(minute)))
                            path.addLine(to: layout.point(radius: outer + length, minute: Double(minute)))
                        }
                    }
                    .stroke(Color.secondary.opacity(0.5), lineWidth: 0.6)
                }

                // 勉強した時間帯(科目の色)
                ForEach(timeline.segments) { segment in
                    let radii = layout.laneRadii(segment.lane)
                    let isSelected = segment.id == selectedId
                    ringPath(center: center, inner: radii.inner, outer: radii.outer,
                             from: segment.startMinute, to: segment.endMinute)
                        .fill(SubjectStyle.color(for: segment.subject).opacity(selectedId == nil || isSelected ? 1 : 0.4))
                        .overlay {
                            ringPath(center: center, inner: radii.inner, outer: radii.outer,
                                     from: segment.startMinute, to: segment.endMinute)
                                .stroke(isSelected ? Color.primary : Theme.bg,
                                        lineWidth: isSelected ? 2.5 : 1.5)
                        }
                }

                // 長い区間には、題名を書く(拡大すると、短い区間にも書き、時刻も書く)
                ForEach(timeline.segments.filter { showsTitle($0) }) { segment in
                    VStack(spacing: 0) {
                        Text(String(segment.title.prefix(zoom > 1.01 ? 10 : 6)))
                            .font(.system(size: 9 * ts, weight: .semibold))
                        if showsTime(segment, laneWidth: layout.laneWidth) {
                            Text("\(DayTimeline.clock(segment.startMinute))〜\(DayTimeline.clock(segment.endMinute))")
                                .font(.system(size: 8 * ts).monospacedDigit())
                        }
                    }
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.35), radius: 1)
                    .position(layout.midPoint(of: segment, isPlan: false))
                }

                // いまの時刻(今日だけ)
                if dayKey == DayKey.today() {
                    TimelineView(.everyMinute) { context in
                        Path { path in
                            let minute = Double(DayKey.minutesOfDay(context.date))
                            path.move(to: layout.point(radius: planInner * 0.8, minute: minute))
                            path.addLine(to: layout.point(radius: outer + 5 * ts, minute: minute))
                        }
                        .stroke(Color.appNow, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    }
                }

                // 外側の時刻(1〜24)
                ForEach(1...24, id: \.self) { hour in
                    Text("\(hour)")
                        .font(.system(size: 10 * ts).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .position(layout.point(radius: outer + 12 * ts, minute: Double(hour * 60)))
                }

                // 2倍より大きくしたときだけ: 30分の位置に「30」
                if zoom >= 2 {
                    ForEach(0..<24, id: \.self) { hour in
                        Text("30")
                            .font(.system(size: 7 * ts).monospacedDigit())
                            .foregroundStyle(.tertiary)
                            .position(layout.point(radius: outer + 12 * ts, minute: Double(hour * 60 + 30)))
                    }
                }

                // まん中: 日付と合計
                VStack(spacing: 2) {
                    Text(DayKey.shortText(dayKey))
                        .font(zoom > 1.01 ? .system(size: 15 * ts, weight: .bold) : .subheadline.bold())
                    Text(NowNext.durationText(timeline.totalMinutes))
                        .font(zoom > 1.01 ? .system(size: 20 * ts, weight: .bold).monospacedDigit() : .title3.bold().monospacedDigit())
                    Text("勉強")
                        .font(zoom > 1.01 ? .system(size: 11 * ts) : .caption2)
                        .foregroundStyle(.secondary)
                }
                .position(center)
            }
            .contentShape(Rectangle())
            .gesture(
                SpatialTapGesture().onEnded { value in
                    onTapSegment?(layout.hit(value.location, timeline: timeline))
                },
                including: onTapSegment == nil ? .none : .all
            )
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(DayKey.displayText(dayKey))の勉強 合計\(NowNext.durationText(timeline.totalMinutes))。外側が実際、内側が予定")
    }

    /// 細かい目盛りの間隔(分)。拡大していなければ出さない
    private var fineTickStep: Int? {
        if zoom >= 3 { return 5 }
        if zoom >= 1.5 { return 15 }
        return nil
    }

    /// 題名を書くか(ふつうは 45分以上。拡大すると、そのぶん短い区間にも書く)
    private func showsTitle(_ segment: TimelineSegment) -> Bool {
        segment.endMinute - segment.startMinute >= 45 / Double(max(zoom, 1))
    }

    /// 題名の下に時刻も書くか(拡大して、区間が長く、輪が太いとき)
    private func showsTime(_ segment: TimelineSegment, laneWidth: CGFloat) -> Bool {
        zoom >= 1.5
            && segment.endMinute - segment.startMinute >= 100 / Double(zoom)
            && laneWidth >= 24 * DayRingLayout.textScale(zoom: zoom)
    }

    /// 0時からの分数 → 角度(上が 0時、時計回り)
    static func angle(minute: Double) -> Angle {
        DayRingLayout.angle(minute: minute)
    }

    /// 輪の一部(ドーナツのかけら)の形
    private func ringPath(center: CGPoint, inner: CGFloat, outer: CGFloat, from: Double, to: Double) -> Path {
        Path { path in
            let start = Self.angle(minute: from)
            let end = Self.angle(minute: to)
            // SwiftUI では、clockwise: false が画面の上で時計回りになる
            path.addArc(center: center, radius: outer, startAngle: start, endAngle: end, clockwise: false)
            path.addArc(center: center, radius: inner, startAngle: end, endAngle: start, clockwise: true)
            path.closeSubpath()
        }
    }
}

/// 円グラフの見かた
struct DayRingLegend: View {
    var body: some View {
        HStack(spacing: 18) {
            Text("外 実際").foregroundStyle(Theme.lightBlue)
            Text("内 予定").foregroundStyle(Theme.secondary)
            Text("線 いま").foregroundStyle(Color.appNow)
        }
        .font(.system(size: 12))
        .frame(maxWidth: .infinity)
    }
}
