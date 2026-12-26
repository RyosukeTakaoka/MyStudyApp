import SwiftUI
import UIKit
import WidgetKit

/// えらんだ明るさを、アプリの画面全体(あとから開くシートもふくむ)に当てる部品。いちばん外側の画面のうしろに置く
struct AppearanceApplier: UIViewRepresentable {
    @AppStorage(AppAppearance.key, store: AppAppearance.store) private var appearance: AppAppearance = .system

    func makeUIView(context: Context) -> StyleView { StyleView(style: appearance.style) }
    func updateUIView(_ view: StyleView, context: Context) {
        guard view.style != appearance.style else { return }
        view.style = appearance.style
        WidgetCenter.shared.reloadAllTimelines()   // ウィジェットの色もすぐ変える
    }

    final class StyleView: UIView {
        var style: UIUserInterfaceStyle { didSet { apply() } }

        init(style: UIUserInterfaceStyle) {
            self.style = style
            super.init(frame: .zero)
            isUserInteractionEnabled = false
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        // 画面に置かれたしゅんかん(はじめて描かれる前)にも当てる
        override func didMoveToWindow() {
            super.didMoveToWindow()
            apply()
        }

        private func apply() {
            guard let window, window.overrideUserInterfaceStyle != style else { return }
            window.overrideUserInterfaceStyle = style
        }
    }
}

/// 「iPhoneに合わせる・ライト・ダーク」の切りかえ
struct AppearancePicker: View {
    @AppStorage(AppAppearance.key, store: AppAppearance.store) private var appearance: AppAppearance = .system

    var body: some View {
        Picker("画面の明るさ", selection: $appearance) {
            ForEach(AppAppearance.allCases, id: \.self) { Label($0.title, systemImage: $0.icon).tag($0) }
        }
    }
}
