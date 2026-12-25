import SwiftUI

// Anki の勉強画面で、1 枚ごとの 3 分タイマー(「0:14 / 3:00」)のすぐ上に出す 1 行。
// 同じ小さいグレーの文字で「連続で開いている時間」と「自己ベスト」だけを出す。
// 自己ベストを超えているあいだだけ、炎が王冠に変わって少し色がつく。
struct AnkiStreakBar: View {
    let streak: AnkiStreak
    let now: Date
    /// これが変わるたびに、アイコンを小さくはねさせる(節目・ベスト更新のとき)
    let bounce: Int

    var body: some View {
        let seconds = streak.seconds(at: now)
        let beating = streak.isBeatingBest(at: now)
        let best = beating ? streak.bestAtStart : streak.bestSeconds
        HStack(spacing: 6) {
            Image(systemName: beating ? "crown.fill" : "flame")
                .foregroundStyle(beating ? Color.appOrange : Color.secondary)
                .symbolEffect(.bounce, value: bounce)
            Text("連続 " + AnkiStreak.clock(seconds))
                .foregroundStyle(beating ? Color.appOrange : Color.secondary)
            Text("・ベスト " + (best > 0 ? AnkiStreak.clock(best) : "なし"))
                .foregroundStyle(.secondary)
        }
        .font(.subheadline.monospacedDigit())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("連続 \(Int(seconds) / 60)分\(Int(seconds) % 60)秒。"
                            + (beating ? "自己ベスト更新中" : "自己ベスト \(Int(best) / 60)分\(Int(best) % 60)秒"))
    }

    /// 知らせ(トースト)の色。長く続くほど暖かい色
    static func color(level: Int) -> Color {
        switch level {
        case 0: .appGray
        case 1: .appBlue
        case 2: .appGreen
        case 3: .appOrange
        default: .appRed
        }
    }
}

/// 節目・ベスト更新のときに、上からちょっとだけ出す知らせ
struct AnkiStreakToast: View {
    let text: String
    let systemImage: String
    let color: Color

    var body: some View {
        Label(text, systemImage: systemImage)
            .font(.headline.weight(.heavy))
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(color.gradient, in: Capsule())
            .shadow(color: color.opacity(0.4), radius: 8, y: 3)
            .transition(.move(edge: .top).combined(with: .scale(scale: 0.6)).combined(with: .opacity))
    }
}
