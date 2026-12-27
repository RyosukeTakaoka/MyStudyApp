import SwiftUI
import UIKit

// 予定が始まる・完了した知らせを、アプリの画面のいちばん上に出す係。
//
// iPhone のふつうの通知は、おやすみモード・集中モードのあいだは気づけないので、アプリを開いているときはこちらで知らせる。
// アプリの中にもう1枚、透明な窓(UIWindow)を重ねて、そこに出す。
// こうすると、Anki・大きなタイマー・シートなど、どの画面を開いていても、その上に見える。
// 窓は知らせを出しているあいだだけ作り、指でさわったことは全部下の画面に通す(勉強のじゃまをしない)。
@MainActor
final class PlanBannerPresenter {
    static let shared = PlanBannerPresenter()
    /// 出しておく秒数
    static let seconds = 6.0

    private var waiting: [PlanNotice] = []
    private var isRunning = false

    /// 知らせを出す(出している最中なら、終わってから順番に出す)
    func show(_ notice: PlanNotice?) {
        guard let notice else { return }
        waiting.append(notice)
        guard !isRunning else { return }
        isRunning = true
        Task {
            while !waiting.isEmpty {
                // ロゴの動きの最中や、アプリが前に出ていないあいだは待つ
                guard OpenMotion.shared.logoDone, let scene = Self.activeScene else {
                    try? await Task.sleep(for: .seconds(0.5))
                    continue
                }
                await present(waiting.removeFirst(), in: scene)
            }
            isRunning = false
        }
    }

    private static var activeScene: UIWindowScene? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
    }

    private func present(_ notice: PlanNotice, in scene: UIWindowScene) async {
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert
        window.backgroundColor = .clear
        window.isUserInteractionEnabled = false
        window.overrideUserInterfaceStyle = AppAppearance.current.style
        window.rootViewController = PlanBannerController(notice: notice, statusBar: scene.statusBarManager)
        // makeKeyAndVisible は使わない(打っている最中のキーボードが閉じないように)
        window.isHidden = false

        UINotificationFeedbackGenerator().notificationOccurred(notice.kind == .completed ? .success : .warning)
        UIAccessibility.post(notification: .announcement,
                             argument: [notice.heading, notice.title, notice.detail].compactMap { $0 }.joined(separator: "。"))

        // 消える動き(0.3秒)が終わってから、窓を片づける
        try? await Task.sleep(for: .seconds(Self.seconds + 0.5))
        window.isHidden = true
    }
}

/// 知らせの窓の中身。時計や電池の行(ステータスバー)は、下の画面のときのまま変えない
private final class PlanBannerController: UIViewController {
    private let notice: PlanNotice
    private let hidesStatusBar: Bool
    private let statusBarStyle: UIStatusBarStyle

    init(notice: PlanNotice, statusBar: UIStatusBarManager?) {
        self.notice = notice
        hidesStatusBar = statusBar?.isStatusBarHidden ?? false
        statusBarStyle = statusBar?.statusBarStyle ?? .default
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var prefersStatusBarHidden: Bool { hidesStatusBar }
    override var preferredStatusBarStyle: UIStatusBarStyle { statusBarStyle }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        let host = UIHostingController(rootView: PlanBannerHost(notice: notice))
        host.view.backgroundColor = .clear
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addChild(host)
        view.addSubview(host.view)
        host.didMove(toParent: self)
    }
}

/// 知らせを、画面の題名のすぐ下に出して、数秒で引っこめる
private struct PlanBannerHost: View {
    let notice: PlanNotice
    @State private var isShown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var motion: AnyTransition {
        if reduceMotion { return .opacity }
        return .move(edge: .top).combined(with: .scale(scale: 0.6)).combined(with: .opacity)
    }

    var body: some View {
        VStack(spacing: 0) {
            if isShown {
                PlanBannerView(notice: notice)
                    .transition(motion)
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 52)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            withAnimation(.spring(duration: 0.4, bounce: 0.5)) { isShown = true }
            try? await Task.sleep(for: .seconds(PlanBannerPresenter.seconds))
            withAnimation(.easeOut(duration: 0.3)) { isShown = false }
        }
    }
}

/// 知らせの見た目(「円グラフ入り!」と同じ仲間)。始まり = 青、休み時間の始まり = オレンジ、完了 = 緑
struct PlanBannerView: View {
    let notice: PlanNotice

    private var color: Color {
        switch notice.kind {
        case .start: .appBlue
        case .restStart: .orange
        case .completed: .appGreen
        }
    }

    private var icon: String {
        switch notice.kind {
        case .start: "clock.fill"
        case .restStart: "cup.and.saucer.fill"
        case .completed: "checkmark.circle.fill"
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.title2.weight(.heavy))
            VStack(alignment: .leading, spacing: 2) {
                Text(notice.heading).font(.headline.weight(.heavy))
                Text(notice.title).font(.subheadline.weight(.semibold))
                if let detail = notice.detail {
                    Text(detail).font(.footnote.weight(.semibold)).opacity(0.9)
                }
            }
            .lineLimit(1)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(color.gradient, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .shadow(color: color.opacity(0.4), radius: 8, y: 3)
        .frame(maxWidth: 420)
    }
}

/// 予定が始まる時刻になったかを見張る。タブ全体の見張り(DayWatch)に付けるので、どの画面を見ていても動く
struct PlanStartWatch: ViewModifier {
    let store: DayStore
    @Environment(\.scenePhase) private var scenePhase
    /// 最後に確かめた時刻(アプリを閉じて開き直しても、同じ予定を2回知らせないように端末に残す)
    private static let checkedKey = "planStart.checkedAt"

    func body(content: Content) -> some View {
        content
            // アプリが前に出ているあいだ、毎分 0 秒に確かめる(予定の始まりは分ちょうどなので)。
            // 開き直したときは、閉じているあいだに始まった予定をまず知らせる
            .task(id: scenePhase) {
                guard scenePhase == .active else { return }
                // ウィジェットで付けたチェックを取りこむのを待つ
                try? await Task.sleep(for: .seconds(1))
                while !Task.isCancelled {
                    check()
                    let second = Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 60)
                    try? await Task.sleep(for: .seconds(60 - second + 0.1))
                }
            }
    }

    private func check(now: Date = Date()) {
        let defaults = UserDefaults.standard
        let from = defaults.object(forKey: Self.checkedKey) as? Date ?? now
        defaults.set(now, forKey: Self.checkedKey)
        let items = store.savedItems(on: DayKey.today(now: now))
        PlanBannerPresenter.shared.show(PlanNotice.started(PlanNotice.due(items: items, from: from, now: now), now: now))
    }
}
