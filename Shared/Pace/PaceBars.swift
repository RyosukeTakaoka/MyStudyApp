import SwiftUI

/// 日ごとの棒グラフ: 左に予定(点線)、右に実際(青。今日は黄色)。アプリとウィジェットで同じ見た目
struct PaceBars: View {
    let pace: WeekPace
    let today: String
    private static let weekdays = ["月", "火", "水", "木", "金", "土", "日"]

    var body: some View {
        let top = Double(max(60, pace.days.map { max($0.planned, $0.actual) }.max() ?? 60))
        GeometryReader { geometry in
            let area = max(10, geometry.size.height - 22)
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(Array(pace.days.enumerated()), id: \.element.id) { index, day in
                    VStack(spacing: 6) {
                        HStack(alignment: .bottom, spacing: 4) {
                            RoundedRectangle(cornerRadius: 5)
                                .strokeBorder(Theme.dim, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                                .frame(width: 14, height: day.planned > 0 ? max(6, area * Double(day.planned) / top) : 0)
                            RoundedRectangle(cornerRadius: 5)
                                .fill(day.dayKey == today ? Color.appYellow : Color.appBlue)
                                .frame(width: 14, height: day.actual > 0 ? max(4, area * Double(day.actual) / top) : 0)
                        }
                        .frame(height: area, alignment: .bottom)
                        Text(Self.weekdays[index])
                            .font(.system(size: 11, weight: day.dayKey == today ? .bold : .regular))
                            .foregroundStyle(day.dayKey == today ? Color.appYellow : Theme.secondary)
                            .frame(height: 16)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(Self.weekdays[index])曜日 予定\(NowNext.durationText(day.planned)) 実際\(NowNext.durationText(day.actual))")
                }
            }
        }
    }
}
