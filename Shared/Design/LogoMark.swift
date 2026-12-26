import SwiftUI

/// アプリのしるし。点線の輪 = 予定、青い線 = 実際、オレンジの点 = 「いま」。
/// それぞれの部品の出ぐあい(0〜1)を変えると、開いたときの動きになる
struct LogoMark: View {
    /// 青い線をどこまで描くか(1 で、輪の6分の5)
    var arc: Double = 1
    /// 点の大きさ(1 でふつう)
    var dot: Double = 1
    /// 小さく出すときは、点線をやめて細い線にする
    var isSmall = false

    var body: some View {
        GeometryReader { geometry in
            let unit = min(geometry.size.width, geometry.size.height) / 120
            let radius = 44 * unit
            ZStack {
                Circle()
                    .stroke(Color(light: 0xB4B4BC, dark: 0x48484A), style: isSmall
                            ? StrokeStyle(lineWidth: 4 * unit)
                            : StrokeStyle(lineWidth: 6 * unit, lineCap: .round, dash: [6 * unit, 8 * unit]))
                    .frame(width: radius * 2, height: radius * 2)
                Circle()
                    .trim(from: 0, to: max(0.0001, arc * 230.4 / 276.46))
                    .stroke(Color.appBlue, style: StrokeStyle(lineWidth: 12 * unit, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: radius * 2, height: radius * 2)
                    .opacity(arc > 0 ? 1 : 0)
                Circle()
                    .fill(Color.appNow)
                    .frame(width: 18 * unit, height: 18 * unit)
                    .scaleEffect(max(0.0001, dot))
                    .offset(x: (21.9 - 60) * unit, y: (38 - 60) * unit)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}
