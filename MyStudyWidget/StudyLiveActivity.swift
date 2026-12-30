import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

// ライブアクティビティ: タイマー中の予定を、ロック画面とダイナミックアイランドに表示します。
// 左に進み具合の輪、右に経過した時間(アプリの中のタイマーと同じ、数え上げ)。どちらも表示側が自動で進めるので、アプリが閉じていても動きます。
// 予定の長さをすぎると(isStale)、オレンジに変わります。
struct StudyLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: StudyActivityAttributes.self) { context in
            // ロック画面・通知センターに出る表示
            LiveActivityLockView(face: Face(context), itemId: context.attributes.itemId)
                .padding(16)
                .onIsland()
                .activityBackgroundTint(Color(hex: 0x1C1C1E).opacity(0.92))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let face = Face(context)
            return DynamicIsland {
                // 長押しで広げたときの表示
                DynamicIslandExpandedRegion(.leading) {
                    ProgressRing(face: face, size: 40, line: 5).padding(.leading, 6).padding(.top, 4).onIsland()
                }
                DynamicIslandExpandedRegion(.trailing) {
                    BigTime(face: face, isShort: false)
                        .font(.system(size: 28, weight: .bold).monospacedDigit())
                        .frame(width: 124, height: 44, alignment: .trailing)
                        .padding(.trailing, 6)
                        .onIsland()
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(face.state.title).font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                            Spacer(minLength: 8)
                            Text(face.detail).font(.system(size: 13).monospacedDigit())
                                .foregroundStyle(face.isOver ? Color.appNow : Theme.soft).lineLimit(1).fixedSize()
                        }
                        if let id = UUID(uuidString: context.attributes.itemId) {
                            TimerButtons(state: face.state, id: id)
                        }
                    }
                    .padding(.horizontal, 6)
                    .onIsland()
                }
            } compactLeading: {
                ProgressRing(face: face, size: 20, line: 3)
                    .padding(.leading, 2)
                    .onIsland()
            } compactTrailing: {
                BigTime(face: face, isShort: true)
                    .font(.system(size: 15, weight: .semibold).monospacedDigit())
                    .onIsland()
            } minimal: {
                // ほかのアプリが音楽・動画を流していると、こちらは小さい丸だけになる。
                // 輪だけだと、始めたばかりのときに何も出ていないように見えるので、時間の数字を出す
                MinimalTime(face: face).onIsland()
            }
            .keylineTint(Color(hex: face.isOver ? 0xFF8A3D : 0x5B8CFF))
        }
    }
}

/// 表示に使う値(どの部品も、これを見て色と文字を決める)
private struct Face {
    let state: StudyActivityAttributes.ContentState
    /// 予定の長さをすぎて、のびているか
    let isOver: Bool

    init(_ context: ActivityViewContext<StudyActivityAttributes>) {
        state = context.state
        let finish = context.state.finishAt
        isOver = context.state.pausedElapsed == nil && finish != nil && (context.isStale || finish! <= Date())
    }

    var isPaused: Bool { state.pausedElapsed != nil }
    /// 進み具合を出せる予定か(長さが決まっているか)
    var range: ClosedRange<Date>? {
        guard let end = state.finishAt, end > state.startedAt else { return nil }
        return state.startedAt...end
    }
    var color: Color { isPaused ? Theme.secondary : (isOver ? .appNow : .appDone) }

    /// 題名の下の1行
    var detail: String {
        if isPaused { return "一時停止中" }
        if isOver { return "予定の\(NowNext.durationText(state.plannedMinutes ?? 0))をこえました" }
        if let finish = state.finishAt { return "\(ClockText.text(DayKey.minutesOfDay(finish))) まで" }
        return StudyKind.isSleep(subject: state.subject, title: state.title) ? "睡眠中" : "勉強した時間"
    }
}

/// 進み具合の輪。長さの決まっていない予定は時計、一時停止中は「‖」
private struct ProgressRing: View {
    let face: Face
    let size: CGFloat
    let line: CGFloat

    var body: some View {
        Group {
            if face.isPaused {
                Image(systemName: "pause.fill").font(.system(size: size * 0.7)).foregroundStyle(Theme.secondary)
            } else if face.isOver {
                Circle().stroke(Color.appNow, lineWidth: line).padding(line / 2)
            } else if let range = face.range {
                ProgressView(timerInterval: range, countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
                    .progressViewStyle(.circular)
                    .tint(.appLink)
            } else {
                Image(systemName: "stopwatch.fill").font(.system(size: size * 0.75)).foregroundStyle(Color.appDone)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// 経過した時間(一時停止した分は入れない)。アプリの中のタイマーと同じ数え方
private struct BigTime: View {
    let face: Face
    /// ダイナミックアイランドの小さい表示か(幅をせまく決める)
    let isShort: Bool

    var body: some View {
        content
            .foregroundStyle(isShort || face.isOver || face.isPaused ? face.color : Theme.text)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .multilineTextAlignment(.trailing)
            .frame(width: isShort ? width : nil, alignment: .trailing)
    }

    @ViewBuilder
    private var content: some View {
        if let paused = face.state.pausedElapsed {
            Text(NowNext.clockText(paused))
        } else {
            // .timer は、その時刻からの経過時間を、表示側が1秒ごとに数えてくれる
            Text(face.state.startedAt, style: .timer)
        }
    }

    /// 自動で進む時間の文字は、幅を決めないと広がってしまう。
    /// 表示のとちゅうで1時間をこえても入るように、1時間をこえそうなら「1:00:00」の幅にしておく
    private var width: CGFloat {
        if let paused = face.state.pausedElapsed { return paused >= 3600 ? 60 : 44 }
        let elapsed = Date().timeIntervalSince(face.state.startedAt)
        return elapsed >= 45 * 60 || (face.state.plannedMinutes ?? 0) > 60 ? 60 : 44
    }
}

/// 小さい丸に出す、経過した時間(一時停止中は「‖」)
private struct MinimalTime: View {
    let face: Face

    var body: some View {
        if face.isPaused {
            ProgressRing(face: face, size: 20, line: 3)
        } else {
            // 自動で進む時間の文字は、幅を決めないと広がってしまう。「1:02:03」のときは、縮めて入れる
            Text(face.state.startedAt, style: .timer)
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .foregroundStyle(face.color)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .multilineTextAlignment(.center)
                .frame(width: 34)
        }
    }
}

/// 「一時停止・おわる」。おわるを押すと「完了・記録だけ・キャンセル」に変わる
private struct TimerButtons: View {
    let state: StudyActivityAttributes.ContentState
    let id: UUID

    var body: some View {
        HStack(spacing: 8) {
            if state.asksStop == true {
                Button(intent: StopTimerIntent(itemId: id, markDone: true)) { label("完了", isMain: true) }
                Button(intent: StopTimerIntent(itemId: id, markDone: false)) { label("記録だけ") }
                Button(intent: AskStopTimerIntent(itemId: id, asks: false)) { label("キャンセル") }
            } else {
                Button(intent: ToggleTimerPauseIntent(itemId: id)) { label(state.pausedElapsed == nil ? "一時停止" : "再開") }
                Button(intent: AskStopTimerIntent(itemId: id, asks: true)) { label("おわる", isMain: true) }
            }
        }
        .buttonStyle(.plain)
    }

    private func label(_ text: String, isMain: Bool = false) -> some View {
        Text(text)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(.white)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity)
            .frame(height: 40)
            .background(isMain ? Color.appBlue : Theme.raised, in: Capsule())
    }
}

private struct LiveActivityLockView: View {
    let face: Face
    let itemId: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                LogoMark(isSmall: true).frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(face.state.title).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                    Text(face.detail).font(.system(size: 13).monospacedDigit()).foregroundStyle(face.isOver ? Color.appNow : Theme.soft)
                }
                Spacer(minLength: 8)
                BigTime(face: face, isShort: false)
                    .font(.system(size: 22, weight: .bold).monospacedDigit())
                    .frame(width: 104, alignment: .trailing)
            }
            VStack(spacing: 6) {
                bar
                HStack {
                    Text(ClockText.text(DayKey.minutesOfDay(face.state.startedAt)))
                    Spacer()
                    if let finish = face.state.finishAt { Text(ClockText.text(DayKey.minutesOfDay(finish))) }
                }
                .font(.system(size: 12).monospacedDigit())
                .foregroundStyle(Theme.soft)
            }
            if let title = face.state.nextTitle, let start = face.state.nextStart {
                Text("つぎは \(ClockText.text(DayKey.minutesOfDay(start))) \(title)")
                    .font(.system(size: 13, weight: face.isOver ? .semibold : .regular))
                    .foregroundStyle(face.isOver ? Theme.text : Theme.secondary)
                    .lineLimit(1)
            }
        }
        .foregroundStyle(Theme.text)
    }

    @ViewBuilder
    private var bar: some View {
        if let paused = face.state.pausedElapsed {
            if let planned = face.state.plannedMinutes, planned > 0 {
                ThinBar(value: paused / Double(planned * 60), color: Theme.secondary)
            }
        } else if face.isOver {
            ThinBar(value: 1, color: .appNow)
        } else if let range = face.range {
            ProgressView(timerInterval: range, countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
                .tint(.appBlue)
        }
    }
}
