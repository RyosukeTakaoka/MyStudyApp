import SwiftUI
import UIKit

/// 画面の明るさ。「iPhoneに合わせる」なら、設定アプリのライト・ダークのとおりに変わる。
/// ウィジェットも同じ設定を見るので、アプリグループ(共有の置き場所)に保存する
enum AppAppearance: String, CaseIterable, Sendable {
    case system, light, dark

    static let key = "settings.appearance"
    /// 読み書きに使う置き場所。毎回新しく作ると、切りかえたことがほかの画面に伝わらない(開き直すまで色が変わらない)ので、1つを使い回す
    nonisolated(unsafe) static let store = AppGroup.defaults

    static var current: AppAppearance {
        store.string(forKey: key).flatMap(AppAppearance.init) ?? .system
    }

    @MainActor
    var title: String {
        switch self {
        case .system: "\(UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone")に合わせる"
        case .light: "ライト"
        case .dark: "ダーク"
        }
    }

    var icon: String {
        switch self {
        case .system: "circle.lefthalf.filled"
        case .light: "sun.max"
        case .dark: "moon"
        }
    }

    var style: UIUserInterfaceStyle {
        switch self {
        case .system: .unspecified
        case .light: .light
        case .dark: .dark
        }
    }

    /// ウィジェットで使う色の組。system のときは、端末の今の明るさ
    func scheme(device: ColorScheme) -> ColorScheme {
        switch self {
        case .system: device
        case .light: .light
        case .dark: .dark
        }
    }
}

extension Color {
    /// ライトとダークで、ちがう色になる色
    init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { $0.userInterfaceStyle == .light ? UIColor(hex: light) : UIColor(hex: dark) })
    }
}

private extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}
