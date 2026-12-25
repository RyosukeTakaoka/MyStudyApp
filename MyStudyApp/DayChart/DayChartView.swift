import SwiftUI

// 終わった日の「勉強した時間帯」の円グラフ。
// 上が 0時(24時)で、時計回りに1日をぐるっと1周します。
// 外側の細い輪 = 予定 を科目の色で、
// 内側の太い輪 = 実際(タイマー・Anki タブの記録)を科目の色でぬります。まん中に日付と合計時間(実際)を出します。
// 今日は、いまの時刻に赤い線を引きます。
/// 大きな円グラフの画面に渡すもの(タップしたときの形のまま見せる)
struct DayChartDetail: Identifiable {
    let id = UUID()
    let dayKey: String
    let timeline: DayTimeline
}

struct DayChartSection: View {
    let dayKey: String
    /// 読みこんだ記録。下の「この日の記録」の一覧(DayRecordSection)でも使うので、画面(DayScreen)が持つ
    @Binding var timeline: DayTimeline
    /// その日の予定(内側の輪に描く)
    var plans: [PlanItem] = []
    /// これが変わったら読み直す(今日の分を、タイマーを止めるたびに描き直すため)
    var refreshKey: Date? = nil
    /// 見本の画面のときの記録(本物のときは nil)
    var sampleSessions: [StudySession]? = nil
    /// 円グラフをタップしたとき(大きな円グラフの画面は、呼んだ画面のほうで開く)。
    /// リストの中から画面を開くと、リストが描き直されたときに1回目で閉じてしまうことがあるため
    var onOpenDetail: (DayChartDetail) -> Void = { _ in }

    @State private var isLoading = true
    /// 今 timeline に出している日(同じ日の読み直しか、日を変えたのかを見分ける)
    @State private var shownDay: String?
    /// いちばん新しい読みこみの番号(前の読みこみが後から終わっても、古い記録で上書きしないため)
    @State private var latestLoad = 0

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
                Label("円グラフをタップすると、拡大してくわしい時刻を見られます", systemImage: "plus.magnifyingglass")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                if timeline.segments.isEmpty {
                    Text("この日のタイマーの記録はありません")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                // 勉強の予定の中で、タイマーが動いていた分・離れていた分
                idleSummary

                // 科目ごとの合計
                ForEach(timeline.subjectTotals) { total in
                    HStack {
                        SubjectTag(subject: total.subject)
                        if !total.isStudy {
                            // 生活の時間は、グラフには描くが、まん中の勉強時間には入れない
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
                // 離脱(タイマーなしでアプリを閉じていた時間)の合計
                ankiAwayRow
            }
        }
        .task(id: "\(dayKey)|\(refreshKey?.timeIntervalSince1970 ?? 0)") {
            // 別の Task にする: 下の一覧を見るためにスクロールして円グラフが画面から消えても、読みこみを最後まで続けるため
            await Task { await load() }.value
        }
    }

    // MARK: 離脱(予定のタイマーなしでアプリを閉じていた時間)

    /// 科目の合計と同じ形で「離脱 12分」を出す(円グラフに描いた離脱の区間から数える。ほかの端末の分もふくむ)
    @ViewBuilder
    private var ankiAwayRow: some View {
        let away = timeline.segments.filter { $0.subject == DayTimeline.awaySubject }
        let seconds = DayReview.unionMinutes(away.map { ($0.startMinute, $0.endMinute) }) * 60
        let count = away.count
        if seconds > 0 {
            HStack {
                SubjectTag(subject: "離脱")
                Text("タイマーなしでアプリを閉じていた時間(\(count)回)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(seconds < 60 ? "1分未満" : NowNext.durationText(Int(seconds / 60)))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(Color.appYellow)
            }
        }
    }

    // MARK: 離れていた時間

    /// 「勉強の予定の中でタイマーが動いていた分 / 予定の分」と「離れていた分(3分以上の空白の合計)」
    /// 責めるためではなく、次にどう戻るかを考える材料として出す
    @ViewBuilder
    private var idleSummary: some View {
        let stats = idleStats
        if stats.plannedMinutes > 0 {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Label("勉強の予定の中で動いていた分", systemImage: "timer")
                        .font(.subheadline)
                    Spacer()
                    Text("\(NowNext.durationText(stats.activeMinutes)) / \(NowNext.durationText(stats.plannedMinutes))")
                        .font(.subheadline.monospacedDigit())
                }
                ProgressView(value: Double(stats.activeMinutes), total: Double(max(stats.plannedMinutes, 1)))
                    .tint(.appGreen)
                HStack {
                    Label("離れていた分(3分以上の空白)", systemImage: "figure.walk")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(stats.idleCount > 0
                         ? "\(NowNext.durationText(stats.idleMinutes))(\(stats.idleCount)回)"
                         : "なし")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                if dayKey == DayKey.today() {
                    Text("今の時刻までの分です")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 2)
        }
    }

    /// 勉強の予定(ごはん・休憩・生活を除く)と、勉強の記録(Anki タブの記録・動いているタイマーもふくむ)から計算する
    private var idleStats: IdleStats {
        let now = Date()
        let today = DayKey.today(now: now)
        guard dayKey <= today else { return .empty }   // 先の日は、まだ数えない
        var intervals = timeline.segments
            .filter { StudyKind.isStudy(subject: $0.subject, title: $0.title) }
            .map { (start: $0.startMinute, end: $0.endMinute) }
        if dayKey == today {
            // まだ記録になっていない、いま動いているタイマーの分も入れる
            let nowMinute = Double(DayKey.minutesOfDay(now))
            for running in TimerWidgetKind.savedTimers() where !running.isPaused
                && StudyKind.isStudy(subject: running.subject, title: running.title) {
                let start = DayKey.string(from: running.startedAt) == today
                    ? Double(DayKey.minutesOfDay(running.startedAt)) : 0
                intervals.append((start: start, end: nowMinute))
            }
            return IdleStats.compute(plans: plans, studyIntervals: intervals, upTo: nowMinute)
        }
        return IdleStats.compute(plans: plans, studyIntervals: intervals)
    }

    /// 予定の輪(予定を直したら、読み直さなくてもすぐ描き直す)
    private var planSegments: [TimelineSegment] { DayTimeline.planSegments(items: plans, dayKey: dayKey) }

    /// 描く形(実測は読みこんだもの、予定は今の予定)
    private var shown: DayTimeline {
        var t = timeline
        t.planSegments = planSegments
        return t
    }

    /// iPhone に残っている記録を先に出し、サーバーの記録(この機能を入れる前の分など)を足す
    private func load() async {
        isLoading = true
        latestLoad += 1
        let number = latestLoad
        // 離脱(タイマーなしでアプリを閉じていた時間)も、内側の輪に黄色で描く(この端末で数えた分)
        if let sampleSessions {
            timeline = DayTimeline.build(sessions: sampleSessions, dayKey: dayKey)
            isLoading = false
            return
        }
        let local = SessionHistory.shared.sessions(on: dayKey) + AnkiAwayLog().sessions(on: dayKey)
        // 同じ日の読み直しでは、今出ているものを残しておく(サーバーの分が一瞬消えて、一覧が縮まないように)
        if shownDay != dayKey {
            shownDay = dayKey
            timeline = DayTimeline.build(sessions: local, dayKey: dayKey)
        }
        var sessions = local
        if let start = DayKey.date(dayKey: dayKey, minutes: 0),
           let end = DayKey.date(dayKey: DayKey.adding(1, to: dayKey), minutes: 0),
           let remote = try? await RemoteAPI().fetchSessions(from: start, to: end) {
            // 同じ記録は id で1つにまとめられる(先に来たほうを使う)。
            // サーバーの記録を先にする: 別の端末で時刻を手で直したときも、新しい時刻で描くため
            // (この端末で直した分は、同期が終わってからサーバーに入り、そのあと描き直される)
            sessions = remote + local
        }
        // 読んでいるあいだに別の日へ移ったり、次の読みこみが始まったりしていたら、古い記録は出さない
        guard number == latestLoad else { return }
        timeline = DayTimeline.build(sessions: sessions, dayKey: dayKey)
        isLoading = false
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
    /// いちばん外の半径(= 予定の輪の外側)
    let outer: CGFloat
    /// 実際の輪(内側・太い)
    let actualOuter: CGFloat
    let inner: CGFloat
    /// 予定の輪(外側・細い)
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
        planOuter = outer
        planInner = outer * 0.87
        actualOuter = planInner - outer * 0.035      // 予定とのあいだを少しあける
        inner = outer * 0.5
        self.laneCount = max(1, laneCount)
        laneWidth = (actualOuter - inner) / CGFloat(self.laneCount)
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
        let laneOuter = actualOuter - CGFloat(lane) * laneWidth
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
        if radius >= inner - 6 && radius <= actualOuter + 2 {
            let lane = min(max(Int((actualOuter - radius) / laneWidth), 0), laneCount - 1)
            candidates = timeline.segments.filter { $0.lane == lane }
            ringRadius = radius
        } else if radius > actualOuter + 2 && radius <= outer + 8 {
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
                ringPath(center: center, inner: inner, outer: layout.actualOuter, from: 0, to: 1440)
                    .fill(Theme.line)
                ringPath(center: center, inner: planInner, outer: planOuter, from: 0, to: 1440)
                    .fill(Theme.line)

                // 予定(外側・細い)
                ForEach(timeline.planSegments) { segment in
                    let isSelected = segment.id == selectedId
                    ringPath(center: center, inner: planInner, outer: planOuter,
                             from: segment.startMinute, to: segment.endMinute)
                        .fill(SubjectStyle.color(for: segment.subject).opacity(isSelected || selectedId == nil ? 0.95 : 0.4))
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
                        path.move(to: layout.point(radius: inner, minute: Double(hour * 60)))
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
                            path.move(to: layout.point(radius: inner * 0.72, minute: minute))
                            path.addLine(to: layout.point(radius: outer + 5 * ts, minute: minute))
                        }
                        .stroke(Color.appRed, style: StrokeStyle(lineWidth: 2, lineCap: .round))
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
        .accessibilityLabel("\(DayKey.displayText(dayKey))の勉強 合計\(NowNext.durationText(timeline.totalMinutes))。外側が予定、内側が実際")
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
            Text("外 予定").foregroundStyle(Theme.secondary)
            Text("内 実際").foregroundStyle(Theme.lightBlue)
            Text("線 いま").foregroundStyle(Color.appRed)
        }
        .font(.system(size: 12))
        .frame(maxWidth: .infinity)
    }
}
