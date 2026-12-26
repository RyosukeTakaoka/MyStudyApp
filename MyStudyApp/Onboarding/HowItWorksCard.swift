import SwiftUI

/// 「しくみ」の図: AI が「予定を入れました」と言うと、このアプリに予定が3つ入り、終わる時刻が出る(1回だけ動く)
struct HowItWorksCard: View {
    private enum Phase: Int { case typing, said, plans, end }
    @State private var phase: Phase = .typing
    @State private var bobs = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let plans = [("企画書", "9:00〜10:00"), ("定例ミーティング", "11:00〜12:00"), ("資料づくり", "13:30〜14:30")]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("あなたのAI").font(.system(size: 12)).foregroundStyle(Theme.secondary)
                Text("今日の予定を3つ入れました")
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.text)
                    .opacity(has(.said) ? 1 : 0)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(Theme.raised, in: UnevenRoundedRectangle(topLeadingRadius: 16, bottomLeadingRadius: 4, bottomTrailingRadius: 16, topTrailingRadius: 16))
                    .overlay(alignment: .leading) {
                        HStack(spacing: 4) {
                            ForEach(0..<3, id: \.self) { index in
                                Circle().fill(Theme.soft).frame(width: 8, height: 8)
                                    .offset(y: bobs ? -4 : 0)
                                    .animation(.easeInOut(duration: 0.3).repeatForever().delay(Double(index) * 0.15), value: bobs)
                            }
                        }
                        .padding(.leading, 16)
                        .opacity(has(.said) ? 0 : 1)
                    }
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("このアプリ").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.secondary)
                ForEach(Array(Self.plans.enumerated()), id: \.offset) { index, plan in
                    HStack {
                        Text(plan.0).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                        Spacer()
                        Text(plan.1).font(.system(size: 13).monospacedDigit()).foregroundStyle(Theme.onBlue)
                    }
                    .padding(.horizontal, 16)
                    .frame(minHeight: 44)
                    .background(Color.appBlue, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    // AI のことばのほうから飛んでくる
                    .rotationEffect(.degrees(has(.plans) ? 0 : -6))
                    .scaleEffect(has(.plans) ? 1 : 0.6)
                    .offset(x: has(.plans) ? 0 : -30, y: has(.plans) ? 0 : -120)
                    .opacity(has(.plans) ? 1 : 0)
                    .animation(reduceMotion ? nil : .pop(0.6).delay(Double(index) * 0.12), value: has(.plans))
                }
                Pill(text: "22:05 に終わります")
                    .scaleEffect(has(.end) ? 1 : 0.6)
                    .opacity(has(.end) ? 1 : 0)
                    .animation(reduceMotion ? nil : .pop(), value: has(.end))
            }
            .padding(12)
            .background(Theme.bg, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .padding(16)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("AIが今日の予定を3つ入れると、このアプリに出て、終わる時刻がわかります")
        .task {
            guard !reduceMotion else {
                phase = .end
                return
            }
            bobs = true
            for (next, wait) in [(Phase.said, 1100), (.plans, 600), (.end, 1000)] {
                try? await Task.sleep(for: .milliseconds(wait))
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.3)) { phase = next }
            }
        }
    }

    private func has(_ other: Phase) -> Bool { phase.rawValue >= other.rawValue }
}
