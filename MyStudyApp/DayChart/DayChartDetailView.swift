import SwiftUI

// 「この日の勉強」の円グラフを大きく見る画面。
// ・2本の指で広げる(ピンチ)か、上の ＋ − で拡大する。拡大すると、15分・5分の目盛りと、区間の時刻が円の中に出る
// ・円の色のところ(または下の一覧の行)をタップすると、その区間の「何時何分〜何時何分・何分間」が出る
// 小さい円グラフ(DayChartSection)をタップすると開く。記録を書きかえることはしない(見るだけ)。
struct DayChartDetailView: View {
    let dayKey: String
    let timeline: DayTimeline

    @Environment(\.dismiss) private var dismiss
    /// 決まった拡大の倍率(ピンチを離したとき・＋ − を押したときに変わる)
    @State private var zoom: CGFloat = 1
    /// ピンチしているあいだの倍率
    @GestureState private var pinch: CGFloat = 1
    /// 選んでいる区間
    @State private var selectedId: UUID?

    private static let minZoom: CGFloat = 1
    private static let maxZoom: CGFloat = 5

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                // 円グラフを見せる四角の大きさ(縦長の画面では横はば、横長では高さの半分くらい)
                let side = max(200, min(geo.size.width - 16, geo.size.height * 0.55))
                VStack(spacing: 0) {
                    chartViewport(side: side)
                        .frame(width: side, height: side)
                        .frame(maxWidth: .infinity)
                    zoomBar
                    detailList
                }
            }
            .navigationTitle(DayKey.displayText(dayKey))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("閉じる") { dismiss() }
                }
            }
        }
    }

    /// 今の倍率(ピンチ中はその分もかける)
    private var shownZoom: CGFloat {
        Self.clamp(zoom * pinch)
    }

    private static func clamp(_ value: CGFloat) -> CGFloat {
        min(max(value, minZoom), maxZoom)
    }

    // MARK: - 円グラフ(拡大・スクロール)

    private func chartViewport(side: CGFloat) -> some View {
        let canvas = side * shownZoom
        return ScrollViewReader { proxy in
            ScrollView([.horizontal, .vertical], showsIndicators: shownZoom > 1.01) {
                DayRingChart(dayKey: dayKey, timeline: timeline, zoom: shownZoom, selectedId: selectedId) { segment in
                    withAnimation(.easeOut(duration: 0.2)) { selectedId = segment?.id }
                }
                .frame(width: canvas, height: canvas)
                .overlay(alignment: .topLeading) {
                    // 拡大したとき、ここが画面のまん中に来るようにする目印(選んだ区間、なければ円のまん中)
                    Color.clear
                        .frame(width: 1, height: 1)
                        .id(Self.focusId)
                        .position(focusPoint(canvas: canvas))
                }
            }
            .scrollDisabled(shownZoom <= 1.01)
            .simultaneousGesture(
                MagnifyGesture()
                    .updating($pinch) { value, state, _ in
                        state = value.magnification
                    }
                    .onEnded { value in
                        zoom = Self.clamp(zoom * value.magnification)
                    }
            )
            .onChange(of: shownZoom) {
                proxy.scrollTo(Self.focusId, anchor: .center)
            }
            .onChange(of: selectedId) {
                guard shownZoom > 1.01 else { return }
                withAnimation(.easeInOut(duration: 0.3)) {
                    proxy.scrollTo(Self.focusId, anchor: .center)
                }
            }
        }
        .background(Color(uiColor: .secondarySystemBackground).opacity(0.5),
                    in: RoundedRectangle(cornerRadius: 12))
    }

    private static let focusId = "dayChartFocus"

    /// 拡大したときに、画面のまん中に見せる点
    private func focusPoint(canvas: CGFloat) -> CGPoint {
        let layout = DayRingLayout(size: CGSize(width: canvas, height: canvas), laneCount: timeline.laneCount,
                                   textScale: DayRingLayout.textScale(zoom: shownZoom))
        if let selected = selected {
            return layout.midPoint(of: selected.segment, isPlan: selected.isPlan)
        }
        return layout.center
    }

    // MARK: - 拡大のボタン

    private var zoomBar: some View {
        VStack(spacing: 4) {
            HStack(spacing: 20) {
                Button {
                    withAnimation(.easeInOut(duration: 0.25)) { zoom = Self.clamp(zoom / 1.5) }
                } label: {
                    Image(systemName: "minus.magnifyingglass")
                        .font(.title3)
                }
                .disabled(zoom <= Self.minZoom + 0.01)
                .accessibilityLabel("縮小")

                Text(String(format: "%.1f倍", shownZoom))
                    .font(.subheadline.monospacedDigit())
                    .frame(minWidth: 50)

                Button {
                    withAnimation(.easeInOut(duration: 0.25)) { zoom = Self.clamp(zoom * 1.5) }
                } label: {
                    Image(systemName: "plus.magnifyingglass")
                        .font(.title3)
                }
                .disabled(zoom >= Self.maxZoom - 0.01)
                .accessibilityLabel("拡大")

                if zoom > Self.minZoom + 0.01 {
                    Button("元の大きさ") {
                        withAnimation(.easeInOut(duration: 0.25)) { zoom = Self.minZoom }
                    }
                    .font(.subheadline)
                }
            }
            Text("2本の指で広げても拡大できます。円の色のところをタップすると、時刻が出ます")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal)
        }
        .padding(.vertical, 8)
    }

    // MARK: - 下の一覧

    private var detailList: some View {
        List {
            // 選んだ区間のくわしい時刻
            Section {
                if let selected {
                    SelectedSegmentCard(segment: selected.segment, isPlan: selected.isPlan)
                } else {
                    Text("円の色のところか、下の一覧の行をタップすると、ここに何時何分から何時何分までかが出ます")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            if !timeline.subjectTotals.isEmpty {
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

            if !timeline.segments.isEmpty {
                Section("実測(外側の輪)") {
                    ForEach(timeline.segments) { segment in
                        segmentRow(segment)
                    }
                }
            }

            if !timeline.planSegments.isEmpty {
                Section("予定(内側の輪)") {
                    ForEach(timeline.planSegments) { segment in
                        segmentRow(segment)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    /// 一覧の1行。タップすると、円グラフでその区間を選ぶ(もう一度タップで選ぶのをやめる)
    private func segmentRow(_ segment: TimelineSegment) -> some View {
        Button {
            withAnimation(.easeOut(duration: 0.2)) {
                selectedId = selectedId == segment.id ? nil : segment.id
            }
        } label: {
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

    /// 選んでいる区間(実測か予定か)
    private var selected: (segment: TimelineSegment, isPlan: Bool)? {
        guard let selectedId else { return nil }
        if let segment = timeline.segments.first(where: { $0.id == selectedId }) { return (segment, false) }
        if let segment = timeline.planSegments.first(where: { $0.id == selectedId }) { return (segment, true) }
        return nil
    }
}

/// 選んだ区間のくわしい時刻
private struct SelectedSegmentCard: View {
    let segment: TimelineSegment
    let isPlan: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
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
                    .font(.title2.bold().monospacedDigit())
                Spacer()
                Text(NowNext.durationText(segment.minutes))
                    .font(.title3.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            SubjectTag(subject: segment.subject)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}
