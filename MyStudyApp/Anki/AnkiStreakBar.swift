import SwiftUI

// Anki の勉強画面のいちばん上に出す「連続記録」の帯。
// 続けた時間を大きく出し、自己ベストまでの残り・円グラフに入るまでの残りを棒で見せる。
// 自己ベストを超えたら金色になって、王冠がはねる。
struct AnkiStreakBar: View {
    let streak: AnkiStreak
    let now: Date
    /// これが変わるたびに、炎(または王冠)をはねさせる
    let bounce: Int

    var body: some View {
        let seconds = streak.seconds(at: now)
        let beating = streak.isBeatingBest(at: now)
        let tint = beating ? Color.yellow : Self.color(level: AnkiStreak.level(seconds))

        VStack(spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: beating ? "crown.fill" : "flame.fill")
                    .font(.system(size: 18 + CGFloat(AnkiStreak.level(seconds)) * 3, weight: .bold))
                    .foregroundStyle(beating
                                     ? AnyShapeStyle(LinearGradient(colors: [.yellow, .orange], startPoint: .top, endPoint: .bottom))
                                     : AnyShapeStyle(tint))
                    .symbolEffect(.bounce, value: bounce)
                    .frame(width: 32)
                VStack(alignment: .leading, spacing: 0) {
                    // タイマーの上に、今までの自己ベストを小さくずっと出す(更新中は「抜く前の記録」)
                    HStack(spacing: 3) {
                        Text("連続")
                        Text("・")
                        Image(systemName: "trophy.fill").foregroundStyle(.yellow)
                        Text("自己ベスト " + bestText(beating: beating))
                            .monospacedDigit()
                    }
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    Text(AnkiStreak.clock(seconds))
                        .font(.system(.title2, design: .rounded).weight(.heavy).monospacedDigit())
                        .foregroundStyle(seconds < AnkiStreak.graphSeconds ? Color.secondary : tint)
                        .contentTransition(.numericText())
                }
                Spacer(minLength: 4)
                bestColumn(seconds: seconds, beating: beating)
            }
            progressLine(seconds: seconds, beating: beating, tint: tint)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background {
            RoundedRectangle(cornerRadius: 14)
                .fill(tint.opacity(beating ? 0.18 : 0.08))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .stroke(beating ? Color.yellow : Color.clear, lineWidth: 2)
        }
        .animation(.spring(duration: 0.35), value: beating)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText(seconds: seconds, beating: beating))
    }

    private func bestColumn(seconds: TimeInterval, beating: Bool) -> some View {
        VStack(alignment: .trailing, spacing: 1) {
            if beating {
                Text("自己ベスト更新中")
                    .font(.caption.weight(.heavy))
                    .foregroundStyle(.orange)
                Text("+" + AnkiStreak.clock(seconds - streak.bestAtStart))
                    .font(.caption.monospacedDigit().weight(.bold))
                    .foregroundStyle(.orange)
            } else {
                Text("今日のベスト")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(AnkiStreak.clock(max(streak.todayBestSeconds, seconds)))
                    .font(.caption.monospacedDigit().weight(.semibold))
            }
        }
    }

    /// 自己ベストの表示。更新中は「抜こうとしている前の記録」を出す(右に +何分 が出る)
    private func bestText(beating: Bool) -> String {
        let best = beating ? streak.bestAtStart : streak.bestSeconds
        return best > 0 ? AnkiStreak.clock(best) : "まだなし"
    }

    /// 2 行目: 何に向かっているか(円グラフに入るまで → 自己ベストまで → 次の節目まで)
    @ViewBuilder
    private func progressLine(seconds: TimeInterval, beating: Bool, tint: Color) -> some View {
        let target = goal(seconds: seconds, beating: beating)
        VStack(alignment: .leading, spacing: 3) {
            ProgressView(value: min(max(seconds - target.from, 0), target.to - target.from),
                         total: max(target.to - target.from, 1))
                .tint(tint)
            HStack {
                Text(target.text)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(seconds < AnkiStreak.graphSeconds ? Color.secondary : Color.primary)
                Spacer(minLength: 4)
                if let left = streak.secondsUntilIdleReset(at: now), left <= 60 {
                    // 3 分さわらないとゼロに戻るので、最後の 1 分は知らせる
                    Label("あと\(Int(left))秒さわらないとゼロ", systemImage: "hand.tap")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.orange)
                }
            }
        }
    }

    private func goal(seconds: TimeInterval, beating: Bool) -> (from: TimeInterval, to: TimeInterval, text: String) {
        if !streak.isRunning {
            return (0, AnkiStreak.graphSeconds, "画面をさわると、また数え始めます")
        }
        if seconds < AnkiStreak.graphSeconds {
            let left = Int(ceil(streak.secondsUntilGraph(at: now)))
            return (0, AnkiStreak.graphSeconds, "あと\(left)秒で円グラフに入る")
        }
        if !beating, streak.bestAtStart > seconds {
            return (0, streak.bestAtStart,
                    "円グラフに記録中・自己ベストまであと \(AnkiStreak.clock(streak.bestAtStart - seconds))")
        }
        let previous = AnkiStreak.milestones.last { $0 <= seconds } ?? 0
        if let next = streak.nextMilestone(at: now) {
            return (previous, next, "円グラフに記録中・次は \(AnkiStreak.milestoneText(next))")
        }
        return (0, 1, "円グラフに記録中")
    }

    private func accessibilityText(seconds: TimeInterval, beating: Bool) -> String {
        var text = "連続 \(Int(seconds) / 60)分\(Int(seconds) % 60)秒。"
        text += beating ? "自己ベスト更新中。" : "自己ベスト \(Int(streak.bestSeconds) / 60)分。"
        text += seconds < AnkiStreak.graphSeconds ? "30秒で円グラフに入ります" : "円グラフに記録中"
        return text
    }

    static func color(level: Int) -> Color {
        switch level {
        case 0: .gray
        case 1: .blue
        case 2: .green
        case 3: .orange
        default: .red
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
