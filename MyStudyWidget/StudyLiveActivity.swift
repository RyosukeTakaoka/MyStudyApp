import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

// ライブアクティビティ: タイマー中の予定を、ロック画面とダイナミックアイランドに表示します。
// 経過時間と進み具合のバーは、表示側が自動で進めるので、アプリが閉じていても動きます。
struct StudyLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: StudyActivityAttributes.self) { context in
            // ロック画面・通知センターに出る表示
            LiveActivityLockView(state: context.state)
                .padding(16)
                .activityBackgroundTint(Color(hex: 0x14151A).opacity(0.82))
                .activitySystemActionForegroundColor(Theme.text)
        } dynamicIsland: { context in
            DynamicIsland {
                // 長押しで広げたときの表示
                DynamicIslandExpandedRegion(.leading) {
                    Text(context.state.title)
                        .font(.system(size: 15, weight: .bold))
                        .lineLimit(1)
                        .padding(.leading, 6)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    DelayText(state: context.state)
                        .padding(.trailing, 6)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .lastTextBaseline) {
                            ElapsedText(state: context.state)
                                .font(.system(size: 38, weight: .heavy))
                                .monospacedDigit()
                                .lineLimit(1)
                            Spacer()
                            FinishText(state: context.state, prefix: "終わり")
                                .font(.system(size: 14, weight: .bold))
                        }
                        PlannedProgress(state: context.state)
                        if let id = UUID(uuidString: context.attributes.itemId) {
                            HStack(spacing: 8) {
                                Button(intent: ToggleTimerPauseIntent(itemId: id)) {
                                    IslandButton(text: context.state.pausedElapsed == nil ? "一時停止" : "再開")
                                }
                                Button(intent: StopTimerIntent(itemId: id, markDone: true)) {
                                    IslandButton(text: "終わった")
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 6)
                }
            } compactLeading: {
                Image(systemName: context.state.pausedElapsed == nil ? "timer" : "pause.fill")
                    .foregroundStyle(tint(context.state))
            } compactTrailing: {
                // このままなら終わる時刻(長さの決まっていない予定・一時停止中は、勉強した時間)
                if context.state.pausedElapsed == nil, let finish = context.state.finishAt {
                    Text(ClockText.text(DayKey.minutesOfDay(finish))).monospacedDigit().foregroundStyle(tint(context.state))
                } else {
                    ElapsedText(state: context.state).monospacedDigit().frame(maxWidth: 56)
                }
            } minimal: {
                Image(systemName: context.state.pausedElapsed == nil ? "timer" : "pause.fill")
                    .foregroundStyle(tint(context.state))
            }
        }
    }

    private func tint(_ state: StudyActivityAttributes.ContentState) -> Color {
        state.pausedElapsed == nil ? .appGreen : .appYellow
    }
}

private struct IslandButton: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 14, weight: .bold))
            .foregroundStyle(Theme.text)
            .frame(maxWidth: .infinity)
            .frame(height: 38)
            .background(Color(hex: 0x262626), in: RoundedRectangle(cornerRadius: 12))
    }
}

private struct LiveActivityLockView: View {
    let state: StudyActivityAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline) {
                Text(state.title)
                    .font(.system(size: 15, weight: .bold))
                    .lineLimit(1)
                Spacer()
                if state.pausedElapsed != nil {
                    Text("一時停止中").font(.system(size: 12, weight: .bold)).foregroundStyle(Color.appYellow)
                } else if StudyKind.isSleep(subject: state.subject, title: state.title) {
                    Text("睡眠中").font(.system(size: 12)).foregroundStyle(Theme.secondary)
                } else {
                    Text(state.subject).font(.system(size: 12)).foregroundStyle(Theme.secondary)
                }
            }
            ElapsedText(state: state)
                .font(.system(size: 38, weight: .heavy))
                .monospacedDigit()
                .lineLimit(1)
            PlannedProgress(state: state)
            HStack {
                FinishText(state: state, prefix: "このままなら")
                Spacer()
                if let end = state.dayEndAt {
                    Text("今日の終わり \(ClockText.text(DayKey.minutesOfDay(end)))")
                }
            }
            .font(.system(size: 12).monospacedDigit())
            .foregroundStyle(Theme.secondary)
            NextLine(state: state)
        }
        .foregroundStyle(Theme.text)
    }
}

/// 経過時間。動いているときは自動で数え、一時停止中は止まった時間を出す
private struct ElapsedText: View {
    let state: StudyActivityAttributes.ContentState

    var body: some View {
        if let paused = state.pausedElapsed {
            Text(NowNext.clockText(paused))
        } else {
            Text(state.startedAt, style: .timer)
        }
    }
}

/// 「このままなら 10:35」
private struct FinishText: View {
    let state: StudyActivityAttributes.ContentState
    let prefix: String

    var body: some View {
        if state.pausedElapsed == nil, let finish = state.finishAt ?? state.plannedEnd {
            Text("\(prefix) \(ClockText.text(DayKey.minutesOfDay(finish)))").monospacedDigit()
        }
    }
}

/// 「5分おくれ」
private struct DelayText: View {
    let state: StudyActivityAttributes.ContentState

    var body: some View {
        if let late = state.lateMinutes {
            Text(late > 0 ? "\(NowNext.durationText(late))おくれ" : "予定どおり")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Theme.lateColor(late))
        } else {
            Text(state.subject).font(.system(size: 13)).foregroundStyle(Theme.secondary).lineLimit(1)
        }
    }
}

/// 予定の長さまでの進み具合のバー
private struct PlannedProgress: View {
    let state: StudyActivityAttributes.ContentState

    var body: some View {
        if let paused = state.pausedElapsed {
            if let planned = state.plannedMinutes, planned > 0 {
                ThinBar(value: paused / Double(planned * 60), color: Theme.dim, track: Color(hex: 0x2C2D33))
            }
        } else if let end = state.finishAt ?? state.plannedEnd, end > state.startedAt {
            ProgressView(timerInterval: state.startedAt...end, countsDown: false) {
                EmptyView()
            } currentValueLabel: {
                EmptyView()
            }
            .tint(.appBlue)
        }
    }
}

/// 「次 17:30 経済 ミクロ 演習」
private struct NextLine: View {
    let state: StudyActivityAttributes.ContentState

    var body: some View {
        if let title = state.nextTitle, let start = state.nextStart {
            Text("次 \(ClockText.text(DayKey.minutesOfDay(start))) \(title)")
                .font(.system(size: 12))
                .foregroundStyle(Theme.secondary)
                .lineLimit(1)
        }
    }
}
