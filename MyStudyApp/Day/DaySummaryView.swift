import SwiftUI

/// 1日の終わりの画面: できた割合の輪、予定と実際の差、ひとことメモ、明日の終わる時刻。
/// 輪と紙ふぶきの動きは、その日のまとめをはじめて開いたときだけ
struct DaySummaryView: View {
    @Bindable var store: DayStore
    let timer: StudyTimer
    /// 朝、自動で出した前の日のまとめか(下のボタンが「今日をはじめる」になる)
    var isMorning = false
    /// 「今週のふりかえりを見る」
    let onOpenWeek: () -> Void
    @State private var play: WrapPhase = .waiting
    @AppStorage("summary.playedDay") private var playedDay = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) private var dismiss
    @State private var records: [StudySession] = []
    @State private var showsTomorrow = false
    @FocusState private var isMemoFocused: Bool

    var body: some View {
        let result = DayResult.compute(dayKey: store.selectedDate, items: store.items, sessions: records,
                                       target: DayGoalStore.shared.prefs.targetEnd(on: store.selectedDate))
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    Text([DayKey.displayText(store.selectedDate), result.actualEnd.map(ClockText.text)].compactMap { $0 }.joined(separator: " "))
                        .font(.system(size: 15).monospacedDigit()).foregroundStyle(Theme.secondary)
                    WrapRing(percent: result.percent, blue: dashes(result).blue, orange: dashes(result).orange, phase: play)
                        .frame(maxWidth: .infinity)
                    WaveTitle(text: store.isToday ? "おつかれさまでした" : (isMorning ? "きのうのまとめ" : "この日のまとめ"), phase: play)
                    HStack(alignment: .top, spacing: 12) {
                        factCard("実際", NowNext.durationText(result.workedMinutes), color: Theme.text)
                        factCard("ずれ", result.stoppedEarly ? "とちゅうまで" : (result.lateMinutes.map(ClockText.difference) ?? "—"),
                                 color: !result.stoppedEarly && (result.lateMinutes ?? 0) > 0 ? .appNow : .appDone)
                        factCard("いちばん", result.longest?.title ?? "—", color: Theme.text)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .riseIn(play == .done)
                    Button("今週のふりかえりを見る") {
                        dismiss()
                        onOpenWeek()
                    }
                    .buttonStyle(OutlineButtonStyle())
                    .riseIn(play == .done, delay: 0.12)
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
                .padding(16)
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
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(Theme.bg)
                } else if isMorning {
                    Button("今日をはじめる") { dismiss() }
                        .buttonStyle(PrimaryButtonStyle())
                        .padding(.horizontal, 16)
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
            await playOnce()
        }
        .onDisappear { store.saveReflectionIfNeeded() }
    }

    /// 動きは、今日のまとめ(と、朝に出す前の日のまとめ)をはじめて開いたときの1回だけ。2回目からは、はじめから完成した形
    private func playOnce() async {
        guard play == .waiting else { return }
        guard store.isToday || isMorning, playedDay != store.selectedDate, !reduceMotion else {
            play = .done
            return
        }
        playedDay = store.selectedDate
        for (next, wait) in [(WrapPhase.gather, 1.9), (.burst, 0.7), (.done, 0.0)] {
            play = next
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else {
                play = .done
                return
            }
        }
    }

    /// 30本の線のうち、青(できた分)とオレンジ(のびた分)の数
    private func dashes(_ result: DayResult) -> (blue: Int, orange: Int) {
        let planned = result.lines.reduce(0) { $0 + $1.plannedMinutes }
        guard let percent = result.percent, planned > 0 else { return (0, 0) }
        let orange = result.overMinutes > 0 ? min(6, max(1, result.overMinutes * WrapRing.count / planned)) : 0
        let blue = Int((Double(percent * WrapRing.count) / 100).rounded())
        return (min(blue, WrapRing.count - orange), orange)
    }

    private func factCard(_ title: String, _ value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 13)).foregroundStyle(Theme.secondary)
            Text(value).font(.system(size: 17, weight: .semibold).monospacedDigit()).foregroundStyle(color)
                .lineLimit(2).minimumScaleFactor(0.7)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func text(_ line: DayResult.Line) -> String {
        if let difference = line.difference { return ClockText.difference(difference) }
        return line.done ? "できた" : "記録なし"
    }

    private func color(_ line: DayResult.Line) -> Color {
        guard let difference = line.difference else { return line.done ? .appDone : Theme.secondary }
        return difference > 0 ? .appNow : .appDone
    }
}

/// 1日の終わりの動きの段階: 始まる前 → 線が集まる → 数字と紙ふぶき → 完成
enum WrapPhase: Int { case waiting, gather, burst, done }

/// 30本の短い線でできた輪。線は外から集まり、集まると数字と紙ふぶきが出る
private struct WrapRing: View {
    static let count = 30
    let percent: Int?
    let blue: Int
    let orange: Int
    let phase: WrapPhase

    var body: some View {
        let gathered = phase.rawValue >= WrapPhase.gather.rawValue
        let burst = phase.rawValue >= WrapPhase.burst.rawValue
        ZStack {
            ForEach(0..<Self.count, id: \.self) { index in
                Capsule().fill(index < blue ? Color.appBlue : (index < blue + orange ? .appNow : Theme.raised))
                    .frame(width: 10, height: 22)
                    .scaleEffect(gathered ? 1 : 1.6)
                    .offset(y: gathered ? -104 : -364)
                    .rotationEffect(.degrees(Double(index) * 12 - (gathered ? 0 : 540)))
                    .opacity(gathered ? 1 : 0)
                    .animation(phase == .gather ? .timingCurve(0.2, 0.8, 0.25, 1, duration: 1.2).delay(Double(index) * 0.025) : nil, value: gathered)
            }
            if phase == .burst || phase == .done { Confetti(phase: phase) }
            VStack(spacing: 4) {
                HStack(alignment: .lastTextBaseline, spacing: 0) {
                    Text(percent.map(String.init) ?? "—").font(.system(size: 56, weight: .bold).monospacedDigit()).tracking(-1)
                    if percent != nil { Text("%").font(.system(size: 22, weight: .bold)) }
                }
                .foregroundStyle(Theme.text)
                Text(percent == nil ? "勉強の予定はありません" : "予定のうちできた").font(.system(size: 15)).foregroundStyle(Theme.secondary)
            }
            .scaleEffect(burst ? 1 : 0.3)
            .blur(radius: burst ? 0 : 6)
            .opacity(burst ? 1 : 0)
            .animation(phase == .burst ? .pop(0.5) : nil, value: burst)
        }
        .frame(width: 260, height: 260)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(percent.map { "予定のうち\($0)%できた" } ?? "勉強の予定はありません")
    }
}

/// 紙ふぶき。輪のまん中から飛んで、消える(1回だけ)
private struct Confetti: View {
    let phase: WrapPhase
    @State private var flies = false
    @State private var fades = false
    private static let colors: [Color] = [.appBlue, .appDone, .appNow, Theme.text]

    var body: some View {
        ZStack {
            ForEach(0..<24, id: \.self) { index in
                RoundedRectangle(cornerRadius: 2).fill(Self.colors[index % 4])
                    .frame(width: 6, height: 10)
                    .rotationEffect(.degrees(flies ? Double(index * 47 % 360) : 0))
                    .offset(y: flies ? -CGFloat(150 + index * 37 % 45) : 0)
                    .rotationEffect(.degrees(Double(index) * 137.5))
                    .offset(y: fades ? 40 : 0)
                    .opacity(flies && !fades ? 1 : 0)
            }
        }
        .allowsHitTesting(false)
        .onAppear {
            guard phase == .burst else { return }
            withAnimation(.timingCurve(0.1, 0.7, 0.3, 1, duration: 1.1)) { flies = true }
            withAnimation(.easeIn(duration: 0.6).delay(1.0)) { fades = true }
        }
    }
}

/// 1文字ずつ、波のように出る見出し
private struct WaveTitle: View {
    let text: String
    let phase: WrapPhase

    var body: some View {
        let shown = phase.rawValue >= WrapPhase.burst.rawValue
        HStack(spacing: 0) {
            ForEach(Array(text.enumerated()), id: \.offset) { index, character in
                Text(String(character))
                    .offset(y: shown ? 0 : 24)
                    .opacity(shown ? 1 : 0)
                    .animation(phase == .burst ? .pop(0.5).delay(0.2 + Double(index) * 0.06) : nil, value: shown)
            }
        }
        .font(.system(size: 34, weight: .bold))
        .minimumScaleFactor(0.7)
        .lineLimit(1)
        .foregroundStyle(Theme.text)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
        .accessibilityAddTraits(.isHeader)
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
                .font(.system(size: 52, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(Color.appNow)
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
