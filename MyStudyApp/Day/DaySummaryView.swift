import SwiftUI

/// 1日の終わりの画面: 予定と実際の終わる時刻、予定ごとの差、ひとことメモ、明日の終わる時刻
struct DaySummaryView: View {
    @Bindable var store: DayStore
    let timer: StudyTimer
    @Environment(\.dismiss) private var dismiss
    @State private var records: [StudySession] = []
    @State private var showsTomorrow = false
    @FocusState private var isMemoFocused: Bool

    var body: some View {
        let result = DayResult.compute(dayKey: store.selectedDate, items: store.items, sessions: records,
                                       target: DayGoalStore.shared.prefs.targetEnd(on: store.selectedDate))
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ScreenTopLine(left: DayKey.displayText(store.selectedDate),
                                  right: store.isToday ? ClockText.text(DayKey.minutesOfDay(Date())) : "")
                    Text(store.isToday ? "今日はここまでです。\nおつかれさまでした。" : "この日のまとめ").headline()
                    HStack(spacing: 10) {
                        endCard("予定", result.targetEnd, color: Theme.text)
                        endCard("実際", result.actualEnd, color: Theme.lateColor(result.lateMinutes ?? 0))
                    }
                    if !result.lines.isEmpty {
                        VStack(spacing: 10) {
                            ForEach(result.lines) { line in
                                ValueRow(title: line.title, value: text(line), valueColor: color(line))
                            }
                        }
                        .card()
                    }
                    Text("ひとことメモ").font(.system(size: 13)).foregroundStyle(Theme.secondary)
                    TextField("朝の始まりが少しおそかった", text: $store.reflectionDraft, axis: .vertical)
                        .lineLimit(3...10)
                        .font(.system(size: 14))
                        .focused($isMemoFocused)
                        .padding(12)
                        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.line) }
                    if store.isReflectionDirty {
                        Button("メモを保存") {
                            isMemoFocused = false
                            store.saveReflection()
                        }
                        .buttonStyle(OutlineButtonStyle(height: 44))
                    }
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.bg)
            .safeAreaInset(edge: .bottom) {
                if store.isToday {
                    Button("明日の終わる時刻を決める") {
                        store.saveReflectionIfNeeded()
                        showsTomorrow = true
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .background(Theme.bg)
                }
            }
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("閉じる") { dismiss() } } }
            .toolbarBackground(Theme.bg, for: .navigationBar)
            .sheet(isPresented: $showsTomorrow) {
                DayEndEditor(dayKey: DayKey.adding(1, to: store.today))
            }
        }
        .presentationBackground(Theme.bg)
        .task(id: store.selectedDate) {
            records = await store.records(from: store.selectedDate, to: store.selectedDate)
        }
        .onDisappear { store.saveReflectionIfNeeded() }
    }

    private func endCard(_ title: String, _ minutes: Int?, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 12)).foregroundStyle(Theme.secondary)
            Text(minutes.map(ClockText.text) ?? "—").font(.system(size: 30, weight: .heavy)).monospacedDigit().foregroundStyle(color)
        }
        .card()
    }

    private func text(_ line: DayResult.Line) -> String {
        if let difference = line.difference { return ClockText.difference(difference) }
        return line.done ? "できた" : "記録なし"
    }

    private func color(_ line: DayResult.Line) -> Color {
        guard let difference = line.difference else { return line.done ? .appGreen : Theme.secondary }
        return difference > 0 ? .appYellow : .appGreen
    }
}

/// 終わる時刻を − / ＋ で決める部品
struct TimeStepper: View {
    let minutes: Int
    var step = 15
    let onChange: (Int) -> Void

    var body: some View {
        HStack {
            button("minus", "\(step)分早くする") { onChange(max(12 * 60, minutes - step)) }
            Spacer()
            Text(ClockText.text(minutes))
                .font(.system(size: 52, weight: .heavy))
                .monospacedDigit()
                .foregroundStyle(Color.appYellow)
                .contentTransition(.numericText())
            Spacer()
            button("plus", "\(step)分おそくする") { onChange(min(24 * 60, minutes + step)) }
        }
        .animation(.snappy, value: minutes)
    }

    private func button(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(Theme.text)
                .frame(width: 52, height: 52)
                .background(Theme.card, in: Circle())
                .overlay { Circle().strokeBorder(Theme.line) }
        }
        .buttonStyle(.plain)
        .buttonRepeatBehavior(.enabled)
        .accessibilityLabel(label)
    }
}

/// その日(または毎日)の終わる時刻を決める画面
struct DayEndEditor: View {
    /// nil なら「毎日」の設定
    let dayKey: String?
    @Environment(\.dismiss) private var dismiss
    @State private var minutes: Int

    init(dayKey: String?) {
        self.dayKey = dayKey
        let prefs = DayGoalStore.shared.prefs
        _minutes = State(initialValue: dayKey.flatMap { prefs.targetEnd(on: $0) } ?? prefs.dayEnd ?? 22 * 60)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ScreenTopLine(left: dayKey.map { DayKey.displayText($0) } ?? "毎日")
            Text("何時に1日を\n終えたいですか？").headline()
            TimeStepper(minutes: minutes) { minutes = $0 }.padding(.vertical, 6)
            Text(dayKey == nil
                 ? "アプリはいつも、この時刻に間に合うかをいちばん上に出します。"
                 : "この日だけの目標です。毎日の時刻は、「…」メニューの設定で決められます。").note()
            Spacer(minLength: 0)
            Button("決める") {
                DayGoalStore.shared.update { prefs in
                    if let dayKey { prefs.dayEnds[dayKey] = minutes } else { prefs.dayEnd = minutes }
                }
                dismiss()
            }
            .buttonStyle(PrimaryButtonStyle())
            Button("決めない(予定の終わりを目標にする)") {
                DayGoalStore.shared.update { prefs in
                    if let dayKey { prefs.dayEnds[dayKey] = nil } else { prefs.dayEnd = nil }
                }
                dismiss()
            }
            .font(.system(size: 13))
            .foregroundStyle(Theme.secondary)
            .frame(maxWidth: .infinity)
        }
        .padding(24)
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
        .presentationDetents([.height(440), .large])
        .presentationBackground(Theme.bg)
    }
}
