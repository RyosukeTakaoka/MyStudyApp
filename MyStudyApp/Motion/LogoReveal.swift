import SwiftUI
import UIKit

/// アプリを新しく開いたときの、ロゴの動き(約2.3秒。画面を押すと、すぐ飛ばせる)。
/// 点線の輪がまわって入る → 青い線が伸びる → オレンジの点がはずむ → 名前が出る → 上へ小さくなって消える
///
/// 背景は、ライト・ダークのどちらでも黒。起動画面(iPhone が先に出す画面。Info.plist の UILaunchScreen)は
/// アプリの中の「画面の明るさ」を知らないので、アイコンと同じ黒にそろえて、途中で白く光らないようにしている
struct LogoReveal: View {
    let onFinish: () -> Void
    @State private var isFinished = false

    var body: some View {
        LogoRevealLayers(onFinish: finish)
            // 押したことは、上に重ねた透明な板で受けとる
            .overlay { Color.clear.contentShape(Rectangle()).onTapGesture(perform: finish) }
            .ignoresSafeArea()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("MyStudyApp")
            .task {
                // 念のため: 終わりの知らせが来なくても、ロゴを出したままにしない
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled else { return }
                finish()
            }
    }

    private func finish() {
        guard !isFinished else { return }
        isFinished = true
        onFinish()
    }
}

private struct LogoRevealLayers: UIViewRepresentable {
    let onFinish: () -> Void

    func makeUIView(context: Context) -> LogoRevealView { LogoRevealView(onFinish: onFinish) }
    func updateUIView(_ view: LogoRevealView, context: Context) {}
}

/// SwiftUI の動きは、予定や Anki の読みこみと同じ「メインスレッド」で1コマずつ計算されるので、開いた直後はカクつく。
/// ここでは Core Animation に動き全体を最初に1回で渡す。あとは iPhone の別の係が描くので、アプリがいそがしくても止まらない
private final class LogoRevealView: UIView {
    private static let total: CFTimeInterval = 2.3
    private static let leaveAt: CFTimeInterval = 1.85
    private static let size: CGFloat = 140

    private let onFinish: () -> Void
    private var isStarted = false

    private let back = CALayer()
    /// ロゴと名前(消えるときは、まとめて小さくなる)
    private let group = CALayer()
    private let mark = CALayer()
    private let ring = CAShapeLayer()
    private let arc = CAShapeLayer()
    private let dot = CAShapeLayer()
    private let ping = CAShapeLayer()
    private let word = UILabel()

    init(onFinish: @escaping () -> Void) {
        self.onFinish = onFinish
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        build()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    // MARK: 形(LogoMark と同じ比率。色は、いつも暗い画面用)

    private func build() {
        let size = Self.size, unit = size / 120
        let center = CGPoint(x: size / 2, y: size / 2)
        let blue = UIColor(red: 0x2F / 255, green: 0x5F / 255, blue: 0xE0 / 255, alpha: 1).cgColor

        back.backgroundColor = UIColor.black.cgColor
        layer.addSublayer(back)
        layer.addSublayer(group)

        func circle(_ shape: CAShapeLayer, radius: CGFloat, width: CGFloat, color: CGColor) {
            shape.frame = CGRect(x: 0, y: 0, width: size, height: size)
            // 真上から時計まわり
            shape.path = UIBezierPath(arcCenter: center, radius: radius, startAngle: -.pi / 2, endAngle: .pi * 1.5, clockwise: true).cgPath
            shape.fillColor = nil
            shape.strokeColor = color
            shape.lineWidth = width
            shape.lineCap = .round
        }
        circle(ping, radius: size / 2 - 18, width: 3, color: blue)
        ping.opacity = 0
        group.addSublayer(ping)

        mark.frame = CGRect(x: 0, y: 0, width: size, height: size)
        group.addSublayer(mark)
        circle(ring, radius: 44 * unit, width: 6 * unit, color: UIColor(red: 0x48 / 255, green: 0x48 / 255, blue: 0x4A / 255, alpha: 1).cgColor)
        ring.lineDashPattern = [NSNumber(value: 6 * unit), NSNumber(value: 8 * unit)]
        circle(arc, radius: 44 * unit, width: 12 * unit, color: blue)
        arc.strokeEnd = 230.4 / 276.46
        let dotSize = 18 * unit
        dot.bounds = CGRect(x: 0, y: 0, width: dotSize, height: dotSize)
        dot.position = CGPoint(x: 21.9 * unit, y: 38 * unit)
        dot.path = UIBezierPath(ovalIn: dot.bounds).cgPath
        dot.fillColor = UIColor(red: 1, green: 0x8A / 255, blue: 0x3D / 255, alpha: 1).cgColor
        [ring, arc, dot].forEach(mark.addSublayer)

        word.attributedText = NSAttributedString(string: "MyStudyApp", attributes: [
            .font: UIFont.systemFont(ofSize: 34, weight: .bold), .foregroundColor: UIColor.white, .kern: -0.5,
        ])
        word.sizeToFit()
        group.addSublayer(word.layer)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        back.frame = bounds
        let height = Self.size + 24 + word.bounds.height
        group.bounds = CGRect(x: 0, y: 0, width: Self.size, height: height)
        group.position = CGPoint(x: bounds.midX, y: bounds.height * 0.42)
        word.layer.position = CGPoint(x: Self.size / 2, y: height - word.bounds.height / 2)
        CATransaction.commit()
        if !isStarted, window != nil, bounds.width > 0 {
            isStarted = true
            start()
        }
    }

    // MARK: 動き

    private func start() {
        let easeOut = CAMediaTimingFunction(name: .easeOut)
        let easeInOut = CAMediaTimingFunction(name: .easeInEaseOut)
        let pop = CAMediaTimingFunction(controlPoints: 0.34, 1.56, 0.64, 1)   // 少し行きすぎてから戻る
        let leave = CAMediaTimingFunction(controlPoints: 0.6, 0, 0.4, 1)

        CATransaction.begin()
        CATransaction.setCompletionBlock { [onFinish] in onFinish() }
        play(mark, [
            step("transform.rotation.z", from: -CGFloat.pi * 2 / 3, to: 0, at: 0, for: 0.45, easeOut),
            step("transform.scale", from: 0.8, to: 1, at: 0, for: 0.45, easeOut),
            step("opacity", from: 0, to: 1, at: 0, for: 0.45, easeOut),
        ])
        play(arc, [
            step("strokeEnd", from: 0, to: arc.strokeEnd, at: 0.3, for: 0.6, easeInOut),
            // 線の先は丸いので、伸びはじめるまでは点が見えないようにかくす
            step("opacity", from: 0, to: 1, at: 0.3, for: 0.05, easeOut),
        ])
        play(dot, [step("transform.scale", from: 0.0001, to: 1, at: 0.85, for: 0.4, pop)])
        play(ping, [
            step("transform.scale", from: 1, to: 1.6, at: 0.9, for: 0.6, easeOut),
            step("opacity", from: 0.8, to: 0, at: 0.9, for: 0.6, easeOut, showsBefore: false),
        ])
        play(word.layer, [
            step("opacity", from: 0, to: 1, at: 1.0, for: 0.4, easeOut),
            step("transform.translation.y", from: 14, to: 0, at: 1.0, for: 0.4, easeOut),
        ])
        let leaving = Self.total - Self.leaveAt
        play(group, [
            step("transform.scale", from: 1, to: 0.3, at: Self.leaveAt, for: leaving, leave),
            step("transform.translation.y", from: 0, to: -300, at: Self.leaveAt, for: leaving, leave),
            step("opacity", from: 1, to: 0, at: Self.leaveAt, for: leaving, leave),
        ])
        play(back, [step("opacity", from: 1, to: 0, at: Self.leaveAt, for: leaving, leave)])
        CATransaction.commit()
    }

    /// 1つの部品の動きを、全体の長さ(2.3秒)の中にまとめて渡す
    private func play(_ layer: CALayer, _ steps: [CAAnimation]) {
        let all = CAAnimationGroup()
        all.animations = steps
        all.duration = Self.total
        all.fillMode = .both
        all.isRemovedOnCompletion = false   // 画面から外れるまで、終わりの形のままにする
        layer.add(all, forKey: "reveal")
    }

    /// showsBefore: 始まる前から、はじめの形にしておくか
    private func step(_ key: String, from: CGFloat, to: CGFloat, at begin: CFTimeInterval, for duration: CFTimeInterval,
                      _ timing: CAMediaTimingFunction, showsBefore: Bool = true) -> CABasicAnimation {
        let animation = CABasicAnimation(keyPath: key)
        animation.fromValue = from
        animation.toValue = to
        animation.beginTime = begin
        animation.duration = duration
        animation.timingFunction = timing
        animation.fillMode = showsBefore ? .both : .forwards
        return animation
    }
}
