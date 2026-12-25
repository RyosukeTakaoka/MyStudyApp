import SwiftUI

// アプリとウィジェットで共通の「色」と「部品」。
// 画面の色を変えたいときは、まずここを直します(React でいう、テーマの変数と共通コンポーネントの置き場所)。

/// 色の一覧(16進数の色を、名前で使えるようにしたもの)
enum Theme {
    /// 画面の背景
    static let bg = Color(hex: 0x0F1012)
    /// もっと暗い背景(アラーム・集中モード中の画面)
    static let deepBG = Color(hex: 0x08090B)
    /// カード
    static let card = Color(hex: 0x18191C)
    /// カードの中の、少し明るい箱
    static let raised = Color(hex: 0x222327)
    /// 線・バーのみぞ
    static let line = Color(hex: 0x2E2F33)
    /// 予定の点線・目立たせない文字
    static let dim = Color(hex: 0x5E5F63)
    /// 説明の文字
    static let secondary = Color(hex: 0x8C8C8C)
    /// ふつうの文字
    static let text = Color(hex: 0xEDEDED)
    /// 黄色い枠の中のぬり
    static let yellowFill = Color(hex: 0x2A2414)
    /// 青い文字(背景が暗いところで読みやすい青)
    static let lightBlue = Color(hex: 0x9DB0FF)

    /// 予定どおり = 緑、少しおそい = 黄、かなりおそい(16分以上) = 赤
    static func lateColor(_ minutes: Int) -> Color {
        minutes <= 0 ? .appGreen : (minutes <= 15 ? .appYellow : .appRed)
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
    static var appYellow: Color { Color(hex: 0xFFC94D) }
    static var appBlue: Color { Color(hex: 0x5B7CFF) }
    static var appGreen: Color { Color(hex: 0x3DDC97) }
    static var appRed: Color { Color(hex: 0xFF5A4D) }
    static var appPurple: Color { Color(hex: 0x8E7CFF) }
    static var appTeal: Color { Color(hex: 0x3DC9DC) }
    static var appOrange: Color { Color(hex: 0xFF8A5B) }
    static var appPink: Color { Color(hex: 0xFF7EB0) }
    static var appGray: Color { Color(hex: 0x8C8C8C) }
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
    func headline(size: CGFloat = 26) -> some View {
        font(.system(size: size, weight: .black))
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
    /// 角の丸い、暗いカード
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

/// 黄色いしるし(「目標より5分おそい」)
struct Pill: View {
    let text: String
    var color: Color = .appYellow

    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .bold))
            .foregroundStyle(Theme.bg)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(color, in: Capsule())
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

/// 白くて大きい、いちばん大事なボタン
struct PrimaryButtonStyle: ButtonStyle {
    var height: CGFloat = 52
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .bold))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .foregroundStyle(Theme.bg)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background(Theme.text.opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.3),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(Rectangle())
    }
}

/// 線だけのボタン
struct OutlineButtonStyle: ButtonStyle {
    var height: CGFloat = 50
    var color: Color = Theme.text
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .bold))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .foregroundStyle(color.opacity(isEnabled ? 1 : 0.35))
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background(configuration.isPressed ? Theme.card : Color.clear,
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.line, lineWidth: 1)
            }
            .contentShape(Rectangle())
    }
}
