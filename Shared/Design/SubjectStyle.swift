import SwiftUI

// 科目ごとの色。知らない科目名が来たときはグレーで表示します
// (データベース側で科目を増やしても、アプリを直さずに済むようにするため)。
enum SubjectStyle {
    static func color(for subject: String) -> Color {
        switch subject {
        case "鑑定理論", "英語": return .appBlue
        case "行政法規": return .appTeal
        case "民法": return .appOrange
        case "経済": return .appGreen
        case "会計": return .appPurple
        case "学校": return .appPink
        case "授業": return Color(hex: 0x6C70A8)   // 学校の授業(勉強時間に入れない)。学校(宿題など)と見分けがつく色
        case "生活": return Color(hex: 0xA08C7A)   // 食事・お風呂・移動など(勉強ではない予定)
        case "睡眠": return Color(hex: 0x6FA8C9)    // 夜の睡眠・仮眠(「生活」とは分ける)
        case "離脱": return .appYellow  // 予定のタイマーなしでアプリを閉じていた時間(円グラフの下に合計だけ出す)
        default: return .appGray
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
