import Supabase
import SwiftUI
import UIKit

/// はじめての設定を出すかどうか
enum OnboardingGate {
    /// まだ終えていなくて、予定が1つも無い人にだけ出す(前から使っている人には出さない)
    @MainActor
    static func isNeeded(hasLocalData: Bool) async -> Bool {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: AppSettings.onboardedKey) else { return false }
        if hasLocalData {
            defaults.set(true, forKey: AppSettings.onboardedKey)
            return false
        }
        struct Row: Decodable { var id: UUID }
        // 確かめられないとき(電波がないなど)は出さない。次に開いたときに、また確かめる
        guard let rows: [Row] = try? await supabase.from("items").select("id").limit(1).execute().value else { return false }
        if !rows.isEmpty { defaults.set(true, forKey: AppSettings.onboardedKey) }
        return rows.isEmpty
    }
}

/// はじめての設定(7つの画面)
struct OnboardingView: View {
    enum Step: Int, CaseIterable { case intro, goal, ai, connect, ask, arrived, features }

    let store: DayStore
    let onFinish: () -> Void
    @State private var step: Step
    @AppStorage("connector.kind") private var kind: AIKind = .claude
    /// 「あとでつなぐ」を選んだか
    @State private var skipsAI = false
    @State private var copied = false
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    private var connector: ConnectorStore { .shared }

    init(store: DayStore, step: Step = .intro, onFinish: @escaping () -> Void) {
        self.store = store
        self.onFinish = onFinish
        _step = State(initialValue: step)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                ForEach(Step.allCases, id: \.self) { item in
                    Capsule().fill(item.rawValue <= step.rawValue ? Color.appYellow : Theme.line).frame(height: 4)
                }
            }
            .padding(.top, 14)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(step.rawValue + 1)つ目の画面、全部で\(Step.allCases.count)つ")
            HStack {
                if step != .intro {
                    Button("もどる", action: back).font(.system(size: 13)).foregroundStyle(Theme.secondary)
                }
                Spacer()
            }
            .frame(height: 44)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) { content }
                    .padding(.bottom, 20)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            VStack(spacing: 6) { buttons }.padding(.bottom, 12)
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.bg.ignoresSafeArea())
        // AI のアプリから戻ってきたら、つながったか・予定が届いたかを見る(待っているあいだも、少しずつ見る)
        .task(id: "\(step.rawValue)|\(scenePhase == .active)") {
            guard step == .connect || step == .ask, scenePhase == .active else { return }
            while !Task.isCancelled {
                await connector.refresh()
                if step == .connect, connector.isConnected { step = .ask }
                if step == .ask, connector.isConnected {
                    await store.sync()
                    if !todayPlan.isEmpty { step = .arrived }
                }
                try? await Task.sleep(for: .seconds(6))
            }
        }
    }

    // MARK: 中身

    private var aiName: String { kind == .other ? "AI" : kind.rawValue }
    private var todayPlan: [DayPace.Entry] {
        DayPace.compute(items: store.savedItems(on: store.today), dayKey: store.today, now: Date(),
                        target: DayGoalStore.shared.prefs.targetEnd(on: store.today)).entries
    }

    @ViewBuilder
    private var content: some View {
        switch step {
        case .intro:
            Text("予定はAIが立てて、\nこのアプリで動かします。").headline(size: 28)
            intro("ふだん使っているAI", "予定を立てる", "Claude や ChatGPT に「今日の予定を立てて」と頼むと、このアプリに届きます。", .appBlue)
            intro("MyStudy", "実際を記録する", "タイマーで実際の時間を残し、ずれたら指でなぞって立て直します。", .appYellow)
            intro("ふだん使っているAI", "記録を読んで次を考える", "予定と実際のずれを読んで、明日の計画を直してくれます。", .appBlue)
            Text("アプリの中にAIは入っていません。あなたのAIをそのまま使います。").note()

        case .goal:
            Text("毎日、何時に\n1日を終えたいですか？").headline(size: 28)
            GoalTimeRows()
            Text("AIはこの時刻に間に合うように予定を立てます。アプリはいつも、この時刻に間に合うかをいちばん上に出します。あとから変えられます。").note()

        case .ai:
            Text("ふだん使っている\nAIはどれですか？").headline(size: 28)
            VStack(spacing: 10) {
                ForEach(AIKind.allCases) { item in
                    choice(item.rawValue, item.note, isOn: !skipsAI && kind == item) {
                        kind = item
                        skipsAI = false
                    }
                }
                choice("あとでつなぐ", "先に自分で予定を入れて使う", isOn: skipsAI) { skipsAI = true }
            }

        case .connect:
            Text("\(aiName) に\nこのアプリをつなぎます").headline(size: 28)
            ConnectorSteps(kind: kind)

        case .ask:
            if connector.isConnected {
                Text("\(aiName) とつながりました").font(.system(size: 13, weight: .bold)).foregroundStyle(Color.appGreen)
            }
            Text("\(aiName) に、\n最初の予定を頼みましょう").headline(size: 28)
            VStack(alignment: .leading, spacing: 12) {
                Text("このまま貼って送ってください").font(.system(size: 12)).foregroundStyle(Theme.secondary)
                Text(prompt)
                    .font(.system(size: 16, weight: .bold))
                    .lineSpacing(6)
                    .foregroundStyle(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                Button(copied ? "コピーしました" : "この文をコピー") {
                    UIPasteboard.general.string = prompt
                    copied = true
                }
                .buttonStyle(OutlineButtonStyle(height: 44, color: .appYellow))
            }
            .card()
            Text("やることは自分の言葉に変えて大丈夫です。予定が届くと、つぎの画面に進みます。").note()

        case .arrived:
            Text("\(aiName) から予定が届きました").font(.system(size: 13, weight: .bold)).foregroundStyle(Color.appGreen)
            if let end = todayPlan.map(\.plannedEnd).max() {
                (Text("今日は ") + Text(ClockText.text(end)).foregroundStyle(Color.appYellow) + Text(" に\n終わる予定です")).headline(size: 28)
            }
            VStack(spacing: 8) {
                ForEach(todayPlan) { entry in
                    HStack(spacing: 12) {
                        Text(ClockText.text(entry.plannedStart)).font(.system(size: 12).monospacedDigit())
                            .foregroundStyle(Theme.dim).frame(width: 40, alignment: .leading)
                        ValueRow(title: entry.item.title, value: "\(entry.plannedMinutes)分")
                            .padding(.horizontal, 12).padding(.vertical, 11)
                            .dashedBorder()
                    }
                }
            }
            Text("この画面の予定は、点線で出ます。始めると、となりに実際の時間が描かれます。ずれたら、指でなぞって直せます。").note()

        case .features:
            Text("最後に、使いたいものだけ\nオンにしてください").headline(size: 28)
            FeatureToggles()
            Text("どれもあとから設定で変えられます。").note()
        }
    }

    private var prompt: String {
        let end = ClockText.text(DayGoalStore.shared.prefs.dayEnd ?? 22 * 60)
        return "「MyStudy に、今日の残りの予定を立てて入れて。\(end)に終えたい。やることは、英語の長文・ゼミの資料・ジム・アプリ開発。」"
    }

    private func intro(_ who: String, _ title: String, _ note: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(who).font(.system(size: 12, weight: .bold)).foregroundStyle(color == .appBlue ? Theme.lightBlue : color)
            Text(title).font(.system(size: 17, weight: .heavy)).foregroundStyle(Theme.text)
            Text(note).note()
        }
        .card()
    }

    private func choice(_ title: String, _ note: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.system(size: 16, weight: .heavy)).foregroundStyle(Theme.text)
                Text(note).font(.system(size: 13)).foregroundStyle(Theme.secondary)
            }
            .card()
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(isOn ? Color.appYellow : Color.clear, lineWidth: 2)
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    // MARK: ボタン

    @ViewBuilder
    private var buttons: some View {
        switch step {
        case .intro:
            Button("つぎへ") { step = .goal }.buttonStyle(PrimaryButtonStyle(height: 54))
        case .goal:
            Button("つぎへ") {
                // さわらなかった項目も、画面に出ている値で決める
                DayGoalStore.shared.update {
                    $0.dayEnd = $0.dayEnd ?? 22 * 60
                    $0.wake = $0.wake ?? 7 * 60
                    $0.dailyMinutes = $0.dailyMinutes ?? 6 * 60
                }
                step = .ai
            }
            .buttonStyle(PrimaryButtonStyle(height: 54))
        case .ai:
            Button(skipsAI ? "あとでつなぐ" : "\(aiName) でつなぐ") { step = skipsAI ? .features : .connect }
                .buttonStyle(PrimaryButtonStyle(height: 54))
        case .connect:
            Button(kind.openTitle) {
                if let url = kind.settingsURL { openURL(url) } else { step = .ask }
            }
            .buttonStyle(PrimaryButtonStyle(height: 54))
            .disabled(connector.url == nil)
            Text("つないだら、ここに戻ってきてください").font(.system(size: 12)).foregroundStyle(Theme.secondary)
            quiet(connector.url == nil ? "あとでつなぐ" : "つなぎ終わった") { step = connector.url == nil ? .features : .ask }
        case .ask:
            Button(kind == .other ? "この文をコピー" : "\(aiName) を開いて頼む") {
                UIPasteboard.general.string = prompt
                copied = true
                if let url = kind.chatURL { openURL(url) }
            }
            .buttonStyle(PrimaryButtonStyle(height: 54))
            quiet("あとで頼む") { step = .features }
        case .arrived:
            Button("これで始める") { step = .features }.buttonStyle(PrimaryButtonStyle(height: 54))
            if let url = kind.chatURL {
                Button("\(aiName) で直す") { openURL(url) }.buttonStyle(OutlineButtonStyle(height: 50))
            }
        case .features:
            Button("はじめる") {
                UserDefaults.standard.set(true, forKey: AppSettings.onboardedKey)
                onFinish()
            }
            .buttonStyle(PrimaryButtonStyle(height: 54))
        }
    }

    private func quiet(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action).font(.system(size: 13)).foregroundStyle(Theme.secondary).frame(minHeight: 36)
    }

    private func back() {
        if step == .features, skipsAI || todayPlan.isEmpty { step = .ai; return }
        step = Step(rawValue: step.rawValue - 1) ?? .intro
    }
}
