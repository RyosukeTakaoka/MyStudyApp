import SwiftUI

// 科目ごとの色。知らない科目名が来たときはグレーで表示します
// (データベース側で科目を増やしても、アプリを直さずに済むようにするため)。
enum SubjectStyle {
    static func color(for subject: String) -> Color {
        switch subject {
        case "鑑定理論": return .blue
        case "行政法規": return .teal
        case "民法": return .orange
        case "経済": return .green
        case "会計": return .purple
        case "学校": return .pink
        case "授業": return .indigo.opacity(0.7)   // 学校の授業(勉強時間に入れない)。学校(宿題など)と見分けがつく色
        case "生活": return .brown   // 食事・お風呂・移動など(勉強ではない予定)
        case "睡眠": return .cyan    // 夜の睡眠・仮眠(「生活」とは分ける)
        case "離脱": return .orange  // 予定のタイマーなしでアプリを閉じていた時間(円グラフの下に合計だけ出す)
        default: return .gray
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
