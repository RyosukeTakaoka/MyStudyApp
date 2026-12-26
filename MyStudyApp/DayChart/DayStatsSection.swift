import SwiftUI

/// 「時間の使い方」。円グラフとは別のまとまりで、数字を大きく出す。
///   上: 勉強した時間・予定の中で動いていた分・離れていた分・離脱
///   下: 科目ごとの時間(1本の帯と一覧)
/// 責めるためではなく、次にどう戻るかを考える材料として出す
struct DayStatsSection: View {
    let dayKey: String
    let timeline: DayTimeline
    var plans: [PlanItem] = []

    var body: some View {
        let stats = idleStats
        let away = awayTotal
        if stats.plannedMinutes > 0 || !timeline.segments.isEmpty {
            Section {
                VStack(spacing: 10) {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        StatTile(title: "勉強した", icon: "book.fill", value: NowNext.durationText(timeline.totalMinutes),
                                 note: "記録になった分の合計", color: .appLink)
                        StatTile(title: "予定の中で動いた", icon: "timer", value: NowNext.durationText(stats.activeMinutes),
                                 note: stats.plannedMinutes > 0 ? "予定 \(NowNext.durationText(stats.plannedMinutes))のうち" : "勉強の予定はまだです",
                                 color: .appGreen,
                                 progress: stats.plannedMinutes > 0 ? Double(stats.activeMinutes) / Double(stats.plannedMinutes) : nil)
                        StatTile(title: "離れていた", icon: "figure.walk", value: NowNext.durationText(stats.idleMinutes),
                                 note: stats.idleCount > 0 ? "3分以上の空白 \(stats.idleCount)回" : "3分以上の空白なし", color: .appNow)
                        StatTile(title: "離脱", icon: "iphone.slash", value: NowNext.durationText(away.minutes),
                                 note: away.count > 0 ? "タイマーなしで閉じた \(away.count)回" : "タイマーなしで閉じた時間なし", color: .appYellow)
                    }
                    if !timeline.subjectTotals.isEmpty { subjects }
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
            } header: {
                Text(dayKey == DayKey.today() ? "時間の使い方(今の時刻まで)" : "時間の使い方")
            }
        }
    }

    // MARK: 科目ごと

    private var subjects: some View {
        VStack(alignment: .leading, spacing: 12) {
            GeometryReader { geometry in
                let sum = max(1, timeline.subjectTotals.reduce(0) { $0 + $1.minutes })
                let gaps = CGFloat(timeline.subjectTotals.count - 1) * 2
                HStack(spacing: 2) {
                    ForEach(timeline.subjectTotals) { total in
                        SubjectStyle.color(for: total.subject)
                            .frame(width: max(2, (geometry.size.width - gaps) * CGFloat(total.minutes) / CGFloat(sum)))
                    }
                }
            }
            .frame(height: 12)
            .clipShape(Capsule())
            .accessibilityHidden(true)
            ForEach(timeline.subjectTotals) { total in
                HStack(spacing: 8) {
                    Circle().fill(SubjectStyle.color(for: total.subject)).frame(width: 10, height: 10)
                    Text(total.subject).font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.text)
                    if !total.isStudy {
                        // 生活の時間は、グラフには描くが、勉強時間には入れない
                        Text("勉強時間に入れない").font(.system(size: 12)).foregroundStyle(Theme.secondary)
                    }
                    Spacer(minLength: 8)
                    Text(NowNext.durationText(total.minutes))
                        .font(.system(size: 17, weight: .bold).monospacedDigit()).foregroundStyle(Theme.text)
                }
            }
        }
        .card()
    }

    // MARK: 計算

    /// 離脱(タイマーなしでアプリを閉じていた時間)。円グラフに描いた区間から数える(ほかの端末の分もふくむ)
    private var awayTotal: (minutes: Int, count: Int) {
        let away = timeline.segments.filter { $0.subject == DayTimeline.awaySubject }
        return (Int(DayReview.unionMinutes(away.map { ($0.startMinute, $0.endMinute) })), away.count)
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
}

/// 大きな数字のカード1枚
private struct StatTile: View {
    let title: String
    let icon: String
    let value: String
    let note: String
    let color: Color
    /// 進み具合の線(0〜1。無ければ出さない)
    var progress: Double? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: icon).labelStyle(TightLabelStyle())
                .font(.system(size: 13, weight: .semibold)).foregroundStyle(color)
                .lineLimit(1).minimumScaleFactor(0.8)
            Text(value)
                .font(.system(size: 26, weight: .bold).monospacedDigit()).foregroundStyle(Theme.text)
                .lineLimit(1).minimumScaleFactor(0.6)
                .contentTransition(.numericText())
            if let progress { ThinBar(value: progress, color: color, height: 6) }
            Text(note)
                .font(.system(size: 12).monospacedDigit()).foregroundStyle(Theme.secondary)
                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 118, maxHeight: .infinity, alignment: .topLeading)
        .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}
