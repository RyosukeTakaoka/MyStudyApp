import SwiftUI
import UIKit

/// 長押ししてから上下に動かすための、透明な部品。
/// SwiftUI の長押し+ドラッグだと、その上から始めた指の動きで画面をスクロールできなくなるので、UIKit の長押しを使う
struct HoldDragView: UIViewRepresentable {
    let isEnabled: Bool
    /// 短く押したとき
    var onTap: () -> Void = {}
    let onBegin: () -> Void
    /// 長押しした場所から、縦に動いた長さ
    let onMove: (CGFloat) -> Void
    /// true = 指を離した、false = 途中でやめになった(電話がかかってきたなど)
    let onEnd: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        let press = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handle(_:)))
        press.minimumPressDuration = 0.25
        view.addGestureRecognizer(press)
        view.addGestureRecognizer(UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tap)))
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.parent = self
        view.gestureRecognizers?.first?.isEnabled = isEnabled
    }

    @MainActor
    final class Coordinator: NSObject {
        var parent: HoldDragView
        private var startY: CGFloat = 0

        init(_ parent: HoldDragView) { self.parent = parent }

        @objc func tap() { parent.onTap() }

        @objc func handle(_ press: UILongPressGestureRecognizer) {
            // 予定の箱そのものが動くので、画面(ウィンドウ)の中の位置ではかる
            let y = press.location(in: nil).y
            switch press.state {
            case .began:
                startY = y
                parent.onBegin()
            case .changed: parent.onMove(y - startY)
            case .ended: parent.onEnd(true)
            case .cancelled, .failed: parent.onEnd(false)
            default: break
            }
        }
    }
}
