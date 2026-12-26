import SwiftUI

/// 「今日」のいちばん上: 今日が終わる時刻(数字がまわって決まる)と、1日の帯
struct DayHero: View {
    let store: DayStore
    let timer: StudyTimer
    /// false のあいだは、開いたときの動きが始まる前の形
    let shown: Bool
    /// 「今日のまとめ」を開く
    let onOpenSummary: () -> Void
    /// 終わる時刻の設定を開く
    let onOpenGoal: () -> Void

    var body: some View {
        TimelineView(.everyMinute) { context in
            let pace = store.pace(timer: timer, now: context.date)
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(pace.projectedEnd == nil ? "今日の予定" : "今日の終わり")
                        Spacer()
                        // 勉強した時間 / 目標
                        Text("\(ClockText.hours(store.studiedMinutes(timer: timer, now: context.date))) / \(ClockText.hours(store.targetMinutes))")
                            .monospacedDigit()
                            .accessibilityLabel("勉強した時間 \(NowNext.durationText(store.studiedMinutes(timer: timer, now: context.date)))、目標 \(NowNext.durationText(store.targetMinutes))")
                    }
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.secondary)
                    title(pace)
                }
                if let end = pace.projectedEnd {
                    DayBand(entries: pace.entries, end: end, now: DayKey.minutesOfDay(context.date), shown: shown)
                }
                if pace.projectedEnd != nil, pace.missedCount > 0 {
                    Text("時間がすぎた予定が\(pace.missedCount)つあります。この時刻には入れていません。").note()
                }
            }
        }
    }

    @ViewBuilder
    private func title(_ pace: DayPace) -> some View {
        if let end = pace.projectedEnd {
            Button(action: onOpenGoal) {
                VStack(alignment: .leading, spacing: 0) {
                    RollingText(text: ClockText.text(end), size: 56, isShown: shown).foregroundStyle(Theme.text)
                    HStack(spacing: 10) {
                        Text("に終わります").font(.system(size: 22, weight: .semibold)).foregroundStyle(Theme.text)
                        if let late = pace.lateMinutes {
                            Pill(text: ClockText.lateText(late), color: late <= 0 ? .appDone : .appNow)
                        }
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityHint("押すと、終わりの目標を変えられます")
        } else if pace.isFinished {
            Text("今日の予定は、\nここまでです。").headline(size: 34)
            Button("今日のまとめを見る", action: onOpenSummary)
                .buttonStyle(PrimaryButtonStyle())
                .padding(.top, 12)
        } else {
            Text("今日の予定は\nまだありません").headline(size: 34)
        }
    }
}

/// 1日の帯: 青 = できた分、オレンジ = のびた分、灰色 = のこりの予定
private struct DayBand: View {
    let entries: [DayPace.Entry]
    let end: Int
    let now: Int
    let shown: Bool

    private struct Piece: Identifiable {
        let id: Int
        let minutes: Int
        let color: Color
    }

    private var pieces: [Piece] {
        var result: [(Int, Color)] = []
        for entry in entries {
            let worked = entry.state == .done && entry.workedMinutes == 0 ? entry.plannedMinutes : entry.workedMinutes
            let over = max(0, worked - entry.plannedMinutes)
            if worked - over > 0 { result.append((worked - over, .appBlue)) }
            if over >= 2 { result.append((over, .appNow)) }
            if entry.state != .done, entry.state != .missed, entry.plannedMinutes > worked {
                result.append((entry.plannedMinutes - worked, Theme.line))
            }
        }
        return result.enumerated().map { Piece(id: $0.offset, minutes: $0.element.0, color: $0.element.1) }
    }

    var body: some View {
        let pieces = pieces
        let total = CGFloat(max(1, pieces.reduce(0) { $0 + $1.minutes }))
        VStack(spacing: 8) {
            GeometryReader { geometry in
                let gaps = CGFloat(max(0, pieces.count - 1)) * 2
                HStack(spacing: 2) {
                    ForEach(pieces) { piece in
                        piece.color
                            .frame(width: max(1, (geometry.size.width - gaps) * CGFloat(piece.minutes) / total))
                            .scaleEffect(x: shown ? 1 : 0, anchor: .leading)
                            .animation(shown ? .easeOut(duration: 0.35).delay(0.9 + 0.06 * Double(min(piece.id, 10))) : nil, value: shown)
                    }
                }
            }
            .frame(height: 12)
            .background(Theme.card)
            .clipShape(Capsule())
            HStack {
                Text(ClockText.text(entries.map(\.plannedStart).min() ?? now))
                Spacer()
                Text("あと \(NowNext.durationText(max(0, end - now)))")
                Spacer()
                Text(ClockText.text(end))
            }
            .font(.system(size: 13).monospacedDigit())
            .foregroundStyle(Theme.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("あと \(NowNext.durationText(max(0, end - now)))")
    }
}
