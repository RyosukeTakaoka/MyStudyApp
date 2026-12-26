import SwiftUI

/// アプリを新しく開いたときの、ロゴの動き(約2.3秒。画面を押すと、すぐ飛ばせる)。
/// 点線の輪がまわって入る → 青い線が伸びる → オレンジの点がはずむ → 名前が出る → 上へ小さくなって消える
struct LogoReveal: View {
    let onFinish: () -> Void
    @State private var ring = false
    @State private var arc = 0.0
    @State private var dot = 0.0
    @State private var ping = false
    @State private var word = false
    @State private var leaves = false

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 24) {
                LogoMark(arc: arc, dot: dot)
                    .frame(width: 140, height: 140)
                    .rotationEffect(.degrees(ring ? 0 : -120))
                    .background {
                        Circle().stroke(Color.appBlue, lineWidth: 3)
                            .padding(18)
                            .scaleEffect(ping ? 1.6 : 1)
                            .opacity(ping || dot == 0 ? 0 : 0.8)
                    }
                    .scaleEffect(ring ? 1 : 0.8)
                    .opacity(ring ? 1 : 0)
                Text("MyStudyApp")
                    .font(.system(size: 34, weight: .bold))
                    .tracking(-0.5)
                    .foregroundStyle(Theme.text)
                    .opacity(word ? 1 : 0)
                    .offset(y: word ? 0 : 14)
            }
            .position(x: geometry.size.width / 2, y: geometry.size.height * 0.42)
            .scaleEffect(leaves ? 0.3 : 1, anchor: UnitPoint(x: 0.5, y: 0.42))
            .offset(y: leaves ? -300 : 0)
            .opacity(leaves ? 0 : 1)
        }
        .background(Theme.bg.opacity(leaves ? 0 : 1).ignoresSafeArea())
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .onTapGesture(perform: onFinish)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("MyStudyApp")
        .task {
            withAnimation(.easeOut(duration: 0.45)) { ring = true }
            withAnimation(.easeInOut(duration: 0.6).delay(0.3)) { arc = 1 }
            withAnimation(.pop(0.4).delay(0.85)) { dot = 1 }
            withAnimation(.easeOut(duration: 0.6).delay(0.9)) { ping = true }
            withAnimation(.easeOut(duration: 0.4).delay(1.0)) { word = true }
            withAnimation(.timingCurve(0.6, 0, 0.4, 1, duration: 0.45).delay(1.85)) { leaves = true }
            try? await Task.sleep(for: .milliseconds(2200))
            guard !Task.isCancelled else { return }
            onFinish()
        }
    }
}
