import SwiftUI

/// 右のまる。終わると、青いまるにチェックが入ってはずむ(まわりに輪が広がる)
struct DoneCircle: View {
    let done: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 広がる輪(0 = 出ていない、1 = 広がりきった)
    @State private var ripple = 1.0
    @State private var scale = 1.0

    var body: some View {
        ZStack {
            Circle().strokeBorder(Theme.dim, lineWidth: 1.5)
            Circle().fill(Color.appBlue).scaleEffect(done ? 1 : 0.001)
            CheckShape()
                .trim(from: 0, to: done ? 1 : 0)
                .stroke(.white, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                .padding(7)
        }
        .frame(width: 26, height: 26)
        .scaleEffect(scale)
        .background {
            Circle().stroke(Color.appLink, lineWidth: 2)
                .scaleEffect(1 + 0.9 * ripple)
                .opacity(1 - ripple)
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.3), value: done)
        .onChange(of: done) { _, isDone in
            guard isDone, !reduceMotion else { return }
            ripple = 0
            scale = 0.8
            withAnimation(.easeOut(duration: 0.5)) { ripple = 1 }
            withAnimation(.spring(response: 0.35, dampingFraction: 0.45)) { scale = 1 }
        }
        .accessibilityHidden(true)
    }
}

private struct CheckShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.midY + rect.height * 0.05))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.36, y: rect.maxY - rect.height * 0.12))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.12))
        return path
    }
}

/// 題名。終わると、左から右へ線が引かれる(文字はうすくしない)
struct StrikeTitle: View {
    let text: String
    let done: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Text(text)
            .overlay {
                // 同じ文字に線を引いたものを重ねて、左から少しずつ見せる
                Text(text)
                    .strikethrough(true, color: .appLink)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .mask(alignment: .leading) {
                        Rectangle().scaleEffect(x: done ? 1 : 0, anchor: .leading)
                    }
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.45), value: done)
                    .accessibilityHidden(true)
            }
    }
}
