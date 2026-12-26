import SwiftUI

// 科目ごとの色。知らない科目名が来たときはグレーで表示します
// (データベース側で科目を増やしても、アプリを直さずに済むようにするため)。
enum SubjectStyle {
    static func color(for subject: String) -> Color {
        switch subject {
        case "鑑定理論", "英語": return .appLink
        case "行政法規": return .appTeal
        case "民法": return .appOrange
        case "経済": return .appGreen
        case "会計": return .appPurple
        case "学校": return .appPink
        case "授業": return Color(light: 0x555A9C, dark: 0x8A8FD0)   // 学校の授業(勉強時間に入れない)。学校(宿題など)と見分けがつく色
        case "生活": return Color(light: 0x7A6552, dark: 0xA08C7A)   // 食事・お風呂・移動など(勉強ではない予定)
        case "睡眠": return Color(light: 0x35759B, dark: 0x6FA8C9)    // 夜の睡眠・仮眠(「生活」とは分ける)
        case "離脱": return Color(light: 0xE0A400, dark: 0xFFC94D)  // 予定のタイマーなしでアプリを閉じていた時間(円グラフの下に合計だけ出す)
        default: return .appGray
        }
    }

    /// 白い文字をのせる、こいぬりの色(カレンダーの「実際」のブロック)。ライト・ダークで同じ
    static func fill(for subject: String) -> Color {
        switch subject {
        case "鑑定理論", "英語": return .appBlue
        case "行政法規": return Color(hex: 0x0B7A8C)
        case "民法": return Color(hex: 0xB8532A)
        case "経済": return Color(hex: 0x157A4C)
        case "会計": return Color(hex: 0x6650D8)
        case "学校": return Color(hex: 0xC2356F)
        case "授業": return Color(hex: 0x555A9C)
        case "生活": return Color(hex: 0x7A6552)
        case "睡眠": return Color(hex: 0x35759B)
        default: return Color(hex: 0x6E6E73)
        }
    }
}

/// 科目名の小さなラベル
struct SubjectTag: View {
    let subject: String

    var body: some View {
        let color = SubjectStyle.color(for: subject)
        Text(subject)
            .font(.caption)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .foregroundStyle(color)
            .background(color.opacity(0.15), in: Capsule())
    }
}
