import SwiftUI
import UIKit

// 「ふりかえり」タブ。上の切りかえで、4つの画面を出します。
//   日: 1日の時間の使い方・円グラフ・ひとこと・記録
//   週: 今週の予定と実際のグラフ / 箱: 今週のやること(押せる箱) / 月: このペースならいつ終わるか・期間の計画
struct PlanBoardScreen: View {
    /// 週・月の計画(タブの外の MainTabView で作って渡す)
    let store: PlanBoardStore
    /// 予定(グラフと、「今日の分」の箱の青い枠に使う)
    let dayStore: DayStore
    enum Mode: String, CaseIterable { case day = "日", week = "週", boxes = "箱", month = "月" }
    static let modeKey = "plans.mode"
    @AppStorage(modeKey) private var mode: Mode = .day
    /// 画面の横幅の種類(iPad の広い画面だと .regular)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    /// 箱に曜日(名前)を出すか(上のバーで切りかえる。端末に保存される)
    @AppStorage(AppSettings.boxWeekdaysKey) private var showsWeekdays = true

    private var isWide: Bool { horizontalSizeClass == .regular }

    /// 週のカードの列。広い画面では、1枚 380pt 以上の幅で入るだけならべる
    private var weekColumns: [GridItem] {
        if isWide {
            return [GridItem(.adaptive(minimum: 380), spacing: 16, alignment: .top)]
        } else {
            return [GridItem(.flexible(), alignment: .top)]
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Text("ふりかえり").headline(size: 34)
                .padding(.horizontal, 16)
                .padding(.top, 8)
            Picker("出すもの", selection: $mode) {
                ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 420)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            switch mode {
            case .day: DayReviewView(store: dayStore)
            case .week: WeekPaceView(dayStore: dayStore)
            case .boxes: boxes
            case .month: MonthPaceView(dayStore: dayStore, planStore: store)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.bg)
        // タブを切りかえて戻ってきたときも読み直す(「今日」でチェックして埋まった箱を出すため)
        .onAppear { Task { await store.sync() } }
    }

    // MARK: 箱(今週のやること)

    private var boxes: some View {
        ScrollViewReader { proxy in
            ScrollView {
                // 週は多くても10枚ほどなので、ふつうの VStack で十分(「今週」へのスクロールも確実になる)
                VStack(alignment: .leading, spacing: 14) {
                    if let problem = store.problem {
                        Label(problem, systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(Theme.secondary)
                    }
                    if !store.hasLoadedOnce {
                        ProgressView("読み込み中…")
                            .frame(maxWidth: .infinity)
                            .padding(.top, 40)
                    } else if store.sections.isEmpty {
                        ContentUnavailableView(
                            "今週の計画がありません",
                            systemImage: "calendar.badge.plus",
                            description: Text("Claude に週の計画を作ってもらうと、ここに箱が出ます。")
                        )
                    } else {
                        let today = todayBoxes
                        if let current = store.sections.first(where: { $0.week.weekStart == store.currentWeekStart }) {
                            WeekCard(section: current, isCurrent: true, todayBoxes: today, onTapBox: tapBox, onLabelBox: label, onSetStart: setStart)
                                .id(current.id)
                            Text("今日の予定にチェックを付けると、つながっている箱が自動でうまります。青い枠は今日の分です。").note()
                        }
                        Picker("箱の文字", selection: $showsWeekdays) {
                            Text("曜日").tag(true)
                            Text("番号").tag(false)
                        }
                        .pickerStyle(.segmented)
                        .frame(maxWidth: 220)

                        let others = store.sections.filter { $0.week.weekStart != store.currentWeekStart }
                        if !others.isEmpty {
                            Text("ほかの週").font(.system(size: 13)).foregroundStyle(Theme.secondary).padding(.top, 10)
                            // 週のカード。iPhone は1列、iPad は横に2つ(画面が広ければ3つ)ならべる
                            LazyVGrid(columns: weekColumns, alignment: .leading, spacing: 28) {
                                ForEach(others) { section in
                                    WeekCard(section: section, isCurrent: false, onTapBox: tapBox, onLabelBox: label, onSetStart: setStart)
                                        .id(section.id)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                // 読みやすい幅にする(iPad は横にならべるぶん広め)
                .frame(maxWidth: isWide ? 1400 : 820)
                .frame(maxWidth: .infinity)
            }
            .refreshable { await store.sync() }
            .task {
                await store.sync()
                proxy.scrollTo(store.currentWeekStart, anchor: .top)
            }
        }
    }

    private func tapBox(_ box: Int, _ goal: WeekGoal) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        store.tapBox(box, of: goal)
    }
    private func label(_ box: Int, _ goal: WeekGoal, _ label: String?) { store.setBoxLabel(box, of: goal, to: label) }
    private func setStart(_ goal: WeekGoal, _ start: Int?) { store.setBoxStart(of: goal, to: start) }

    /// 今日の予定とつながっている箱(やることの題名 → 箱の番号)
    private var todayBoxes: [String: Set<Int>] {
        dayStore.savedItems(on: dayStore.today).reduce(into: [:]) { result, item in
            guard let title = item.weekGoalTitle else { return }
            result[title, default: []].formUnion(item.weekGoalBoxes)
        }
    }
}

// MARK: - 期間の計画

struct TermPlanView: View {
    let term: TermPlan

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(term.title)
                    .font(.title2.bold())
                Text("\(DayKey.shortText(term.startDate))〜\(DayKey.shortText(term.endDate))")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            // そもそも終わる?
            if !term.stats.isEmpty || term.overviewTitle != nil || term.overviewNote != nil {
                Card {
                    VStack(alignment: .leading, spacing: 12) {
                        if let title = term.overviewTitle {
                            Text(title)
                                .font(.headline)
                        }
                        // 幅に合わせて、横に並べる数が自動で変わる
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
                            ForEach(Array(term.stats.enumerated()), id: \.offset) { _, stat in
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(stat.label)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Text(stat.value)
                                        .font(.title2.bold())
                                    if let detail = stat.detail {
                                        Text(detail)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .frame(maxWidth: .infinity, minHeight: 80, alignment: .topLeading)
                                .padding(12)
                                .overlay {
                                    RoundedRectangle(cornerRadius: 10)
                                        .stroke(Color.secondary.opacity(0.25))
                                }
                            }
                        }
                        if let note = term.overviewNote {
                            Text(note)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            // 月の流れ
            if !term.phases.isEmpty {
                Card {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("月の流れ")
                            .font(.headline)
                        ForEach(Array(term.phases.enumerated()), id: \.offset) { _, phase in
                            HStack(alignment: .firstTextBaseline, spacing: 12) {
                                Text(phase.range)
                                    .font(.caption.bold())
                                    .foregroundStyle(PlanColor.color(phase.color))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .frame(minWidth: 96)
                                    .overlay {
                                        Capsule().stroke(PlanColor.color(phase.color), lineWidth: 1.5)
                                    }
                                Text(phase.text)
                                    .font(.subheadline)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - 週のカード

private struct WeekCard: View {
    let section: WeekSection
    let isCurrent: Bool
    /// 今日の予定とつながっている箱(青い枠を付ける)
    var todayBoxes: [String: Set<Int>] = [:]
    let onTapBox: (Int, WeekGoal) -> Void
    /// 箱を長押しして名前(曜日)を選んだとき(nil = 名前を消す)
    let onLabelBox: (Int, WeekGoal, String?) -> Void
    /// 問題番号の始まりを決めたとき(nil = 1 から)
    let onSetStart: (WeekGoal, Int?) -> Void
    /// 「予定と実績」の画面を出しているか
    @State private var showsPlanActual = false

    var body: some View {
        let color = PlanColor.color(section.week.color)
        VStack(alignment: .leading, spacing: 14) {
            // 見出し: 期間・できた数
            ScreenTopLine(left: isCurrent ? "今週のやること" : section.title, right: "できた \(section.doneCount)/\(section.totalCount)")
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if isCurrent {
                    Text("今週の箱").headline()
                } else {
                    Text(section.week.subtitle ?? section.week.label ?? "").font(.system(size: 15, weight: .bold))
                    Spacer(minLength: 0)
                }
                // 日ごと・科目ごとの「予定○分 / 実績○分」
                Button("予定と実績") { showsPlanActual = true }
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Theme.lightBlue)
                    .fixedSize()
            }
            if isCurrent {
                HStack(spacing: 8) {
                    if let label = section.week.label { Pill(text: label, color: color) }
                    Text([section.title, section.week.subtitle].compactMap { $0 }.joined(separator: "  "))
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.secondary)
                }
            }

            // その週の行事
            if !section.week.events.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(section.week.events.enumerated()), id: \.offset) { _, event in
                        Text("・\(event)")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            // やること(グループごと)
            ForEach(section.groups) { group in
                VStack(alignment: .leading, spacing: 10) {
                    Text(group.name)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Theme.secondary)
                    ForEach(group.goals) { goal in
                        GoalRow(goal: goal, todayBoxes: todayBoxes[goal.title] ?? [], onTap: { box in onTapBox(box, goal) },
                                onLabel: { box, label in onLabelBox(box, goal, label) },
                                onSetStart: { start in onSetStart(goal, start) })
                            .card()
                    }
                }
            }

            // バッファのメモ
            if let buffer = section.week.buffer, !buffer.isEmpty {
                Text(buffer).note().padding(12).dashedBorder()
            }
        }
        .sheet(isPresented: $showsPlanActual) {
            PlanActualView(weekStart: section.week.weekStart)
        }
    }
}

/// やること1つ: 題名・説明と、押せる箱
private struct GoalRow: View {
    let goal: WeekGoal
    /// 今日の予定とつながっている箱
    let todayBoxes: Set<Int>
    let onTap: (Int) -> Void
    /// 長押しで名前を選んだとき(nil = 名前を消す)
    let onLabel: (Int, String?) -> Void
    /// 問題番号の始まりを決めたとき(nil = 1 から)
    let onSetStart: (Int?) -> Void
    @State private var asksStart = false
    @State private var startText = ""
    /// 箱に曜日(名前)を出すか。オフなら番号
    @AppStorage(AppSettings.boxWeekdaysKey) private var showsWeekdays = true

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(goal.title)
                    .font(.subheadline.bold())
                if let detail = goal.detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                // 箱が2つ以上あるときは、進み具合を数字でも出す
                if goal.targetCount > 1 {
                    Text("\(goal.doneCount)/\(goal.targetCount)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(goal.doneCount == goal.targetCount ? Color.appDone : Color.secondary)
                }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 36, maximum: 40), spacing: 8)], alignment: .leading, spacing: 8) {
                ForEach(1...goal.targetCount, id: \.self) { box in
                    let done = goal.doneBoxes.contains(box)
                    let isToday = todayBoxes.contains(box)
                    Button {
                        onTap(box)
                    } label: {
                        Text(goal.boxLabel(box, weekdays: showsWeekdays))
                            .font(.system(size: 13, weight: .bold).monospacedDigit())
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .frame(width: 36, height: 36)
                            .foregroundStyle(done ? .white : (isToday ? Color.appDone : Theme.secondary))
                            .background(done ? Color.appBlue : (isToday ? Theme.currentFill : Color.clear), in: RoundedRectangle(cornerRadius: 8))
                            .overlay {
                                RoundedRectangle(cornerRadius: 8)
                                    .strokeBorder(isToday ? Color.appLink : (done ? Color.appBlue : Theme.line), lineWidth: isToday ? 2 : 1.5)
                            }
                    }
                    .buttonStyle(.plain)
                    // 長押しで、この箱の曜日を1つずつ選ぶ(例 月 月 月 火 水 水 … のようにできる)
                    .contextMenu {
                        if goal.targetCount > 1 {
                            ForEach(WeekGoal.weekdayNames, id: \.self) { day in
                                Button(day) { onLabel(box, day) }
                            }
                            Divider()
                            Button("番号(\(goal.boxNumber(box)))", systemImage: "number") { onLabel(box, "\(goal.boxNumber(box))") }
                            Button("名前を消す", systemImage: "xmark", role: .destructive) { onLabel(box, nil) }
                            Divider()
                            Button("問題番号の始まり…", systemImage: "list.number") {
                                startText = goal.boxStart.map(String.init) ?? ""
                                asksStart = true
                            }
                        }
                    }
                    .accessibilityLabel("\(goal.title) \(goal.boxLabel(box, weekdays: showsWeekdays))")
                    .accessibilityValue(done ? "できた" : "まだ")
                }
            }
        }
        // 問題番号の始まり(例 数学 176〜181 → 176)を入れる
        .alert("問題番号の始まり", isPresented: $asksStart) {
            TextField("例: 176", text: $startText)
                .keyboardType(.numberPad)
            Button("決める") {
                let value = Int(startText.trimmingCharacters(in: .whitespaces))
                onSetStart(value.flatMap { $0 > 0 ? $0 : nil })
            }
            Button("1 からに戻す", role: .destructive) { onSetStart(nil) }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text("「\(goal.title)」の1つ目の箱の番号です。番号で表示するとき、ここから数えます。")
        }
    }
}

// MARK: - 共通の部品

/// 白い角丸のカード(上に色の線を付けられる)
private struct Card<Content: View>: View {
    var topColor: Color? = nil
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card)
            .overlay(alignment: .top) {
                if let topColor {
                    Rectangle()
                        .fill(topColor)
                        .frame(height: 4)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay {
                RoundedRectangle(cornerRadius: 14)
                    .stroke(Color.clear)
            }
    }
}

/// 色の名前("blue" など)→ 色
enum PlanColor {
    static func color(_ name: String?) -> Color {
        switch name?.lowercased() {
        case "blue": return .appLink
        case "yellow", "orange": return .appYellow
        case "red": return .appRed
        case "purple": return .appPurple
        case "green": return .appGreen
        case "teal": return .appTeal
        case "pink": return .appPink
        default: return .appGray
        }
    }
}
