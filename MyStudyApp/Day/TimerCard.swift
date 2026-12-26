import SwiftUI

/// 動いているタイマー1つ分のカード: 題名・時間・進み具合・「このままなら 10:35」。押すと、大きなタイマーの画面を開く
struct TimerCard: View {
    let running: RunningTimer
    /// その予定(長さを知るため。見つからなければ nil)
    let item: PlanItem?
    let onTogglePause: () -> Void
    let onStop: (_ markDone: Bool) -> Void
    var onOpen: (() -> Void)? = nil
    @State private var asksStop = false

    var body: some View {
        let planned = item.map(PaceMath.planned) ?? 0
        TimelineView(.periodic(from: .now, by: 20)) { context in
            let worked = running.displaySeconds(now: context.date)
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text(running.title).font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(2)
                    Spacer(minLength: 8)
                    Text(status).font(.system(size: 13)).foregroundStyle(running.isPaused ? Theme.secondary : Color.appDone)
                }
                LiveTimeText(timer: running)
                    .font(.system(size: 44, weight: .bold))
                    .tracking(-1)
                    .foregroundStyle(running.isPaused ? Theme.secondary : Theme.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                if planned > 0 {
                    ThinBar(value: worked / Double(planned * 60), color: running.isPaused ? Theme.dim : .appBlue)
                    HStack {
                        Text("予定 \(planned)分").foregroundStyle(Theme.secondary)
                        Spacer()
                        Text(restText(planned: planned, worked: worked, now: context.date))
                            .foregroundStyle(running.isPaused ? Theme.secondary : Color.appNow)
                    }
                    .font(.system(size: 12).monospacedDigit())
                }
                if running.priorSeconds >= 60 {
                    Text("前回までの記録 \(NowNext.durationText(Int(running.priorSeconds / 60))) をふくむ")
                        .font(.system(size: 11)).foregroundStyle(Theme.dim)
                }
                HStack(spacing: 12) {
                    Button(running.isPaused ? "再開" : "一時停止", action: onTogglePause)
                        .buttonStyle(OutlineButtonStyle(height: 44))
                    Button("おわる") { asksStop = true }
                        .buttonStyle(PrimaryButtonStyle(height: 44))
                }
                .padding(.top, 2)
            }
            .contentShape(Rectangle())
            .onTapGesture { onOpen?() }
            .accessibilityAction(named: "大きなタイマーを開く") { onOpen?() }
        }
        .stopDialog(isPresented: $asksStop, title: running.title, onStop: onStop)
    }

    private var status: String {
        if running.isPaused { return "一時停止" }
        if StudyKind.isSleep(subject: running.subject, title: running.title) { return "睡眠中" }
        return running.isAuto ? "動いている(自動)" : "動いている"
    }

    private func restText(planned: Int, worked: TimeInterval, now: Date) -> String {
        let rest = planned * 60 - Int(worked)
        if rest <= 0 { return "予定の時間まで できました" }
        if running.isPaused { return "あと\(NowNext.durationText((rest + 59) / 60))" }
        return "このままなら \(ClockText.text(DayKey.minutesOfDay(running.finishDate(plannedMinutes: planned, now: now))))"
    }
}

/// 「動いているタイマー」の画面。いくつでも同時に動かせる
struct TimersScreen: View {
    let store: DayStore
    let timer: StudyTimer
    let onTogglePause: (UUID) -> Void
    let onStop: (UUID, Bool) -> Void
    let onStart: (PlanItem) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var picks = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ScreenTopLine(left: "動いているタイマー", right: "\(timer.timers.count)つ")
                    Text(title).headline()
                    ForEach(timer.timers, id: \.itemId) { running in
                        TimerCard(running: running, item: store.anyItem(id: running.itemId),
                                  onTogglePause: { onTogglePause(running.itemId) }, onStop: { onStop(running.itemId, $0) })
                            .card()
                    }
                    Text("ダイナミックアイランドには、動いているほうを出します。iPadで始めたタイマーもここに出ます。").note()
                }
                .padding(16)
            }
            .background(Theme.bg)
            .safeAreaInset(edge: .bottom) {
                Button("タイマーを足す") { picks = true }
                    .buttonStyle(OutlineButtonStyle(height: 52))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(Theme.bg)
            }
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("閉じる") { dismiss() } } }
            .toolbarBackground(Theme.bg, for: .navigationBar)
            .sheet(isPresented: $picks) {
                TimerPicker(items: store.upcomingItems(days: 0), runningIds: Set(timer.timers.map(\.itemId)), onStart: onStart)
            }
        }
        .presentationBackground(Theme.bg)
    }

    private var title: String {
        let active = timer.activeTimers.count
        if timer.timers.isEmpty { return "動いているタイマーは\nありません" }
        if active > 1 { return "\(active)つ同時に\n動いています" }
        return active == 1 ? "タイマーが\n動いています" : "タイマーは\n止まっています"
    }
}

/// どの予定のタイマーを始めるか選ぶ
struct TimerPicker: View {
    let items: [PlanItem]
    let runningIds: Set<UUID>
    let onStart: (PlanItem) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let choices = items.filter { !$0.done && !runningIds.contains($0.id) }
        NavigationStack {
            List {
                if choices.isEmpty { Text("今日の、まだ終わっていない予定はありません。").foregroundStyle(.secondary) }
                ForEach(choices) { item in
                    Button {
                        onStart(item)
                        dismiss()
                    } label: {
                        ValueRow(title: item.title, value: item.timeRangeText ?? "やること")
                    }
                }
                .listRowBackground(Theme.card)
            }
            .themedList()
            .navigationTitle("タイマーを足す")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

extension DayStore {
    /// 今日の予定(別の日を表示していても見つける)
    func anyItem(id: UUID) -> PlanItem? {
        items.first { $0.id == id } ?? upcomingItems(days: 0).first { $0.id == id }
    }
}
