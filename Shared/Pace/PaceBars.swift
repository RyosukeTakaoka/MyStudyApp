import SwiftUI

/// 日ごとの棒グラフ: 左に予定(点線)、右に実際(青。のびた分は上にオレンジ)。アプリとウィジェットで同じ見た目
struct PaceBars: View {
    let pace: WeekPace
    let today: String
    /// 棒の太さと、間
    var barWidth: CGFloat = 14
    /// false のあいだは、実際の棒を縮めておく(true にすると、下から順番にはずんで伸びる)
    var isShown = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let weekdays = ["月", "火", "水", "木", "金", "土", "日"]

    var body: some View {
        let top = Double(max(60, pace.days.map { max($0.planned, $0.actual) }.max() ?? 60))
        GeometryReader { geometry in
            let area = max(10, geometry.size.height - 24)
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(Array(pace.days.enumerated()), id: \.offset) { index, day in
                    let actual = day.actual > 0 ? max(4, area * Double(day.actual) / top) : 0
                    let over = min(actual, area * Double(day.over ?? 0) / top)
                    VStack(spacing: 8) {
                        HStack(alignment: .bottom, spacing: 4) {
                            RoundedRectangle(cornerRadius: 4)
                                .strokeBorder(Theme.dim, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                                .frame(width: barWidth, height: day.planned > 0 ? max(6, area * Double(day.planned) / top) : 0)
                            VStack(spacing: 0) {
                                Color.appNow.frame(height: over)
                                Color.appBlue
                            }
                            .frame(width: barWidth, height: actual)
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                            .scaleEffect(y: isShown ? 1 : 0.001, anchor: .bottom)
                            .animation(isShown && !reduceMotion
                                       ? .spring(response: 0.42, dampingFraction: 0.58).delay(Double(index) * 0.06) : nil, value: isShown)
                        }
                        .frame(height: area, alignment: .bottom)
                        Text(Self.weekdays[index % 7])
                            .font(.system(size: 12, weight: day.dayKey == today ? .bold : .regular))
                            .foregroundStyle(day.dayKey == today ? Color.appNow : Theme.secondary)
                            .frame(height: 16)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(Self.weekdays[index % 7])曜日 予定\(NowNext.durationText(day.planned)) 実際\(NowNext.durationText(day.actual))\((day.over ?? 0) > 0 ? " のびた分\(NowNext.durationText(day.over ?? 0))" : "")")
                }
            }
        }
    }
}
