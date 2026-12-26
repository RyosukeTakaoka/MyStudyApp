import SwiftUI

/// 「ふりかえり」タブの「日」: 1日の時間の使い方・円グラフ・目標・ひとこと・記録。
/// 見ている日は「今日」「カレンダー」と同じ(どこかで日付を変えると、ここも変わる)
struct DayReviewView: View {
    let store: DayStore
    @State private var timeline = DayTimeline.empty
    @State private var isLoading = true
    @State private var calendarEvents: [CalendarEventInfo] = []
    /// 大きな円グラフの画面(リストの外から開く。リストの中から開くと、1回目で閉じてしまうことがあるため)
    @State private var chartDetail: DayChartDetail?
    @FocusState private var isReflectionFocused: Bool
    @AppStorage(AppSettings.calendarSyncKey) private var calendarSyncEnabled = false
    @Environment(\.scenePhase) private var scenePhase

    /// 見本の画面か(iPhone のカレンダーは読まない)
    private var isGuest: Bool { store.sampleSessions != nil }

    var body: some View {
        VStack(spacing: 0) {
            header
            List {
                DayReviewSections(store: store, timeline: timeline, isLoading: isLoading, calendarEvents: calendarEvents,
                                  isReflectionFocused: $isReflectionFocused, onOpenDetail: { chartDetail = $0 })
                    .listRowBackground(Theme.card)
            }
            .listSectionSpacing(14)
            .contentMargins(.top, 4, for: .scrollContent)
            .themedList()
            .scrollDismissesKeyboard(.interactively)
            .refreshable { await store.sync() }
        }
        .frame(maxWidth: 720)
        .frame(maxWidth: .infinity)
        // その日の記録を読む。今日の分は、タイマーを止めて同期するたびに読み直す
        .modifier(DayTimelineLoader(dayKey: store.selectedDate, refreshKey: store.lastSyncSucceededAt, sampleSessions: store.sampleSessions,
                                    timeline: $timeline, isLoading: $isLoading))
        .task(id: "\(store.selectedDate)|\(calendarSyncEnabled)|\(scenePhase == .active)") {
            calendarEvents = calendarSyncEnabled && !isGuest ? CalendarSync.events(on: store.selectedDate) : []
        }
        // キーボードの上に「完了」ボタンを出す
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("完了") { isReflectionFocused = false }
            }
        }
        .sheet(item: $chartDetail) { detail in
            DayChartDetailView(dayKey: detail.dayKey, timeline: detail.timeline)
        }
    }

    /// 日付と、前の日・次の日の矢印(日付を押すと今日)
    private var header: some View {
        HStack {
            Button { store.goToToday() } label: {
                Text([DayKey.displayText(store.selectedDate), DayKey.relativeLabel(store.selectedDate, today: store.today)]
                    .compactMap { $0 }.joined(separator: "・"))
                    .font(.system(size: 17, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Theme.text)
                    .frame(minHeight: 44)
            }
            .buttonStyle(.plain)
            .accessibilityHint("タップすると今日に戻ります")
            Spacer()
            arrow("chevron.left", "前の日", store.goToPreviousDay)
            arrow("chevron.right", "次の日", store.goToNextDay)
        }
        .padding(.horizontal, 16)
    }

    private func arrow(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
                .frame(width: 44, height: 44)
                .background(Theme.card, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// 1日のふりかえりの中身(リストのまとまり)。「ふりかえり」タブの「日」と、iPad の「今日」の右の列で使う
struct DayReviewSections: View {
    @Bindable var store: DayStore
    let timeline: DayTimeline
    let isLoading: Bool
    let calendarEvents: [CalendarEventInfo]
    let isReflectionFocused: FocusState<Bool>.Binding
    let onOpenDetail: (DayChartDetail) -> Void

    var body: some View {
        // 先の日には、まだグラフも記録も無い
        if store.selectedDate <= store.today {
            DayStatsSection(dayKey: store.selectedDate, timeline: timeline, plans: store.blocks)
            DayChartSection(dayKey: store.selectedDate, timeline: timeline, isLoading: isLoading, plans: store.blocks, onOpenDetail: onOpenDetail)
        }
        progressSection
        goalSection
        calendarEventsSection
        reflectionSection
        if store.selectedDate <= store.today {
            DayRecordSection(timeline: timeline)   // 行が多いので、いちばん下
        }
    }

    // MARK: 1日の目標

    @ViewBuilder
    private var goalSection: some View {
        if let goal = store.day?.goal, !goal.isEmpty {
            Section("目標") {
                Text(goal)
                    .font(.headline)
            }
        }
        // Claude からのひとこと(前日の反省への返事・その日の注意点など)
        if let note = store.day?.coachNote, !note.isEmpty {
            Section {
                Text(note)
                    .font(.subheadline)
                    .textSelection(.enabled)
            } header: {
                Label("Claude より", systemImage: "bubble.left.and.text.bubble.right")
            }
            .listRowBackground(Theme.currentFill)
        }
    }

    // MARK: 進み具合(例: 4/9 完了)

    @ViewBuilder
    private var progressSection: some View {
        if store.totalCount > 0 {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("\(store.doneCount)/\(store.totalCount) 完了")
                            .font(.headline.monospacedDigit())
                        Spacer()
                        if store.doneCount == store.totalCount {
                            Label("全部おわり!", systemImage: "party.popper")
                                .font(.subheadline)
                                .foregroundStyle(.appDone)
                        }
                    }
                    ProgressView(value: Double(store.doneCount), total: Double(store.totalCount))
                }
                .padding(.vertical, 4)
            }
        }
    }

    // MARK: ほかのカレンダー

    /// ほかのカレンダー(学校・Google など)の予定
    @ViewBuilder
    private var calendarEventsSection: some View {
        if !calendarEvents.isEmpty {
            Section("カレンダーの予定") {
                ForEach(calendarEvents) { event in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(event.isAllDay
                             ? "終日"
                             : "\(TimeOfDay.text(DayKey.minutesOfDay(event.start)))〜\(TimeOfDay.text(DayKey.minutesOfDay(event.end)))")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(event.title)
                            Text(event.calendarTitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    // MARK: ひとこと

    @ViewBuilder
    private var reflectionSection: some View {
        Section("ふりかえり") {
            // axis: .vertical で、文字が増えると下に伸びる入力欄になる
            TextField("今日はどうだった?", text: $store.reflectionDraft, axis: .vertical)
                .lineLimit(3...12)
                .focused(isReflectionFocused)

            if store.isReflectionDirty {
                Button("保存") {
                    isReflectionFocused.wrappedValue = false
                    store.saveReflection()
                }
            } else if !store.savedReflection.isEmpty {
                Label("保存済み", systemImage: "checkmark")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
