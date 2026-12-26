import SwiftUI

// アプリとウィジェットで共通の「色」と「部品」。
// 画面の色を変えたいときは、まずここを直します(React でいう、テーマの変数と共通コンポーネントの置き場所)。

/// 色の一覧(16進数の色を、名前で使えるようにしたもの)。
/// light = ライトモード、dark = ダークモードの色(どちらを使うかは Appearance.swift)。
/// 決まり: 予定 = うすい色、実際 = こい色、「いま」と「おわり・のびた分」= オレンジ
enum Theme {
    /// 画面の背景
    static let bg = Color(light: 0xF2F2F7, dark: 0x000000)
    /// アラーム・集中モード中・タイマーの画面の背景
    static let deepBG = Color(light: 0xF2F2F7, dark: 0x111114)
    /// カード
    static let card = Color(light: 0xFFFFFF, dark: 0x1C1C1E)
    /// カードの中の、少し明るい箱・灰色のボタン
    static let raised = Color(light: 0xE5E5EA, dark: 0x2C2C2E)
    /// 線・バーのみぞ
    static let line = Color(light: 0xD5D5DB, dark: 0x3A3A3C)
    /// 予定の点線
    static let dim = Color(light: 0xA1A1A8, dark: 0x636366)
    /// 説明の文字
    static let secondary = Color(light: 0x68686E, dark: 0x8E8E93)
    /// 説明の文字(少し明るい)
    static let soft = Color(light: 0x48484D, dark: 0xAEAEB2)
    /// ふつうの文字
    static let text = Color(light: 0x000000, dark: 0xFFFFFF)
    /// 青い箱の上の、説明の文字
    static let onBlue = Color(hex: 0xE8EEFC)
    /// うすい青のぬり(「今日」の予定の行では、タイマーが動いている行だけに使う)
    static let currentFill = Color(light: 0xDFE8FF, dark: 0x16213D)
    /// 青いバーのみぞ
    static let track = Color(light: 0xC3D2F7, dark: 0x2C3A60)
    /// 青い文字(背景が暗いところで読みやすい青)
    static let lightBlue = Color(light: 0x2450C8, dark: 0x8FB0FF)

    /// オレンジ・水色のしるしの上の文字
    static let onAccent = Color(light: 0xFFFFFF, dark: 0x000000)

    /// 間に合っている = 青、おそい = オレンジ
    static func lateColor(_ minutes: Int) -> Color {
        minutes <= 0 ? .appDone : .appNow
    }
}

extension Color {
    /// 0xFFC94D のような16進数から色を作る
    init(hex: UInt32) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: 1)
    }
}

// 「.foregroundStyle(.appGreen)」のように、点から始まる書き方でも使えるようにする
extension ShapeStyle where Self == Color {
    static var appYellow: Color { Color(light: 0x946200, dark: 0xFFC94D) }
    /// 実際・ボタンの青(ぬりに使う)
    static var appBlue: Color { Color(hex: 0x2F5FE0) }
    /// 青い線・えらんでいる枠
    static var appLink: Color { Color(light: 0x2F5FE0, dark: 0x5B8CFF) }
    /// 「いま」と「おわり・のびた分」のオレンジ
    static var appNow: Color { Color(light: 0xC24E08, dark: 0xFF8A3D) }
    /// 「できた」「間に合う」の青い文字
    static var appDone: Color { Color(light: 0x2450C8, dark: 0x8FB0FF) }
    static var appGreen: Color { Color(light: 0x157A4C, dark: 0x3DDC97) }
    static var appRed: Color { Color(light: 0xD12F23, dark: 0xFF5A4D) }
    static var appPurple: Color { Color(light: 0x6650D8, dark: 0x8E7CFF) }
    static var appTeal: Color { Color(light: 0x0B7A8C, dark: 0x3DC9DC) }
    static var appOrange: Color { Color(light: 0xB8532A, dark: 0xFF8A5B) }
    static var appPink: Color { Color(light: 0xC2356F, dark: 0xFF7EB0) }
    static var appGray: Color { Color(light: 0x6E6E73, dark: 0x8C8C8C) }
}

// MARK: - 文字

/// 画面のいちばん上の1行(左に日付など、右に短い情報)
struct ScreenTopLine: View {
    let left: String
    var right: String = ""

    var body: some View {
        HStack {
            Text(left)
            Spacer()
            Text(right).monospacedDigit()
        }
        .font(.system(size: 13))
        .foregroundStyle(Theme.secondary)
    }
}

extension Text {
    /// 画面の見出し(太くて大きい字)
    func headline(size: CGFloat = 22) -> some View {
        font(.system(size: size, weight: .bold))
            .lineSpacing(size * 0.16)
            .foregroundStyle(Theme.text)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    /// 見出しの下の説明
    func note() -> some View {
        font(.system(size: 13))
            .lineSpacing(5)
            .foregroundStyle(Theme.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - 形

extension View {
    /// 角の丸いカード
    func card(padding: EdgeInsets = EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16), radius: CGFloat = 16) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }

    /// 予定を表す点線の枠
    func dashedBorder(_ color: Color = Theme.dim, radius: CGFloat = 12, width: CGFloat = 2) -> some View {
        overlay {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(color, style: StrokeStyle(lineWidth: width, dash: [6, 4]))
        }
    }
}

/// しるし(「+15分」「目標より5分おそい」)
struct Pill: View {
    let text: String
    var color: Color = .appNow

    var body: some View {
        Text(text)
            .font(.system(size: 13, weight: .semibold).monospacedDigit())
            .foregroundStyle(Theme.onAccent)
            .padding(.horizontal, 10)
            .padding(.vertical, 2)
            .background(color, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// 左に名前、右に値の1行
struct ValueRow: View {
    let title: String
    let value: String
    var titleColor: Color = Theme.text
    var valueColor: Color = Theme.secondary

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(title)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(titleColor)
                .lineLimit(2)
            Spacer(minLength: 8)
            Text(value)
                .font(.system(size: 13).monospacedDigit())
                .foregroundStyle(valueColor)
                .multilineTextAlignment(.trailing)
        }
    }
}

/// 進み具合の細いバー
struct ThinBar: View {
    /// 0〜1
    let value: Double
    var color: Color = .appBlue
    var track: Color = Theme.line
    var height: CGFloat = 8

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(track)
                Capsule().fill(color)
                    .frame(width: geometry.size.width * min(1, max(0, value)))
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

// MARK: - ボタン

/// 青い丸形の、いちばん大事なボタン
struct PrimaryButtonStyle: ButtonStyle {
    var height: CGFloat = 50
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: height < 48 ? 15 : 17, weight: .semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .foregroundStyle(Color.white.opacity(isEnabled ? 1 : 0.4))
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background(Color.appBlue.opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.3), in: Capsule())
            .contentShape(Capsule())
    }
}

/// 灰色の丸形のボタン
struct OutlineButtonStyle: ButtonStyle {
    var height: CGFloat = 50
    var color: Color = Theme.text
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: height < 48 ? 15 : 17, weight: .semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .foregroundStyle(color.opacity(isEnabled ? 1 : 0.35))
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background(configuration.isPressed ? Theme.line : Theme.raised, in: Capsule())
            .contentShape(Capsule())
    }
}

/// アイコンと文字を近くにならべるラベル(リストの中の標準のラベルは、アイコンの右が広くあいてしまう)
struct TightLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon
            configuration.title
        }
    }
}
