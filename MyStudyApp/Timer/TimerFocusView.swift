import SwiftUI
import UIKit

/// 大きなタイマーの画面。「はじめる」を押すと、ボタンが青いしずくになって
/// ダイナミックアイランドへ飛び、経過した時間が広がる(約1秒)。
/// 始めたときに出したものは、少し見せたら自分で閉じる。そのあいだに画面をさわったら、開いたままにする
struct TimerFocusView: View {
    let hub: TimerHub
    let launch: TimerLaunch
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// しずくが飛びはじめた時刻(nil なら、しずくは出さない)
    @State private var dropStart: Date?
    /// 島(ダイナミックアイランド)が広がったか・中身を出すか・輪を伸ばすか
    @State private var islandOpen = false
    @State private var shown = false
    @State private var ringShown = false
    @State private var background = false
    /// 画面をさわったか(さわったら、自分では閉じない)
    @State private var isTouched = false

    private var running: RunningTimer? { hub.timer.timer(for: launch.itemId) }

    var body: some View {
        GeometryReader { geometry in
            let island = Island(safeTop: geometry.safeAreaInsets.top, width: geometry.size.width)
            ZStack(alignment: .top) {
                Theme.deepBG.opacity(background ? 1 : 0).ignoresSafeArea()
                if let running {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        content(running, now: context.date)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 16)
                    .frame(maxWidth: 520)
                    .frame(maxWidth: .infinity)
                }
                if let island {
                    islandView(island).environment(\.colorScheme, .dark).ignoresSafeArea()
                }
            }
        }
        .statusBarHidden(UIDevice.current.userInterfaceIdiom == .phone)
        .presentationBackground(.clear)
        .overlay(alignment: .bottom) { PauseReasonOverlay(hub: hub) }
        .simultaneousGesture(DragGesture(minimumDistance: 0).onChanged { _ in
            if !isTouched { isTouched = true }
        })
        .task {
            await play()
            await closeByItself()
        }
        // ほかの端末やウィジェットで終わったら、閉じる
        .onChange(of: running == nil) { _, ended in
            if ended { close() }
        }
        .onAppear { if running == nil { close() } }
    }

    // MARK: 中身

    private func content(_ running: RunningTimer, now: Date) -> some View {
        let item = hub.store.anyItem(id: running.itemId)
        let face = TimerFace(running: running, planned: item.map(PaceMath.planned) ?? 0, now: now)
        let dayEnd = hub.store.pace(timer: hub.timer, now: now, dayKey: hub.store.today).projectedEnd
        return ScrollView {
            VStack(spacing: 32) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(running.isPaused ? "一時停止中" : "いまの予定").font(.system(size: 15)).foregroundStyle(Theme.secondary)
                        Text(running.title).font(.system(size: 34, weight: .bold)).foregroundStyle(Theme.text)
                            .lineLimit(3).minimumScaleFactor(0.7)
                            .accessibilityAddTraits(.isHeader)
                    }
                    Spacer(minLength: 8)
                    Button(action: close) {
                        Image(systemName: "chevron.down").font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.soft)
                            .frame(width: 44, height: 44)
                            .background(Theme.raised, in: Circle())
                    }
                    .accessibilityLabel("閉じる(タイマーは動いたまま)")
                }
                .buttonStyle(.plain)
                .riseIn(shown, distance: 40)

                ring(face, isPaused: running.isPaused)
                    .riseIn(shown, distance: 40, delay: 0.08)

                Text(dayEnd.map { "このままなら、今日は \(ClockText.text($0)) に終わります" } ?? "時間は、止めるまで数えつづけます")
                    .font(.system(size: 15).monospacedDigit()).foregroundStyle(Theme.soft)
                    .riseIn(shown, distance: 40, delay: 0.16)

                TimerActionButtons(isPaused: running.isPaused, onTogglePause: { hub.togglePause(running.itemId) },
                                   onStop: { hub.stopTimer(running.itemId, markDone: $0) })
                .riseIn(shown, distance: 40, delay: 0.24)

                if hub.timer.timers.count > 1 {
                    Text("ほかに\(hub.timer.timers.count - 1)つ、タイマーがあります。").note().multilineTextAlignment(.center)
                }
            }
            .padding(.bottom, 32)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.hidden)
    }

    /// 大きな輪と、経過した時間
    private func ring(_ face: TimerFace, isPaused: Bool) -> some View {
        ZStack {
            Circle().stroke(Theme.raised, lineWidth: 12)
            Circle()
                .trim(from: 0, to: ringShown ? max(0.001, face.ringFraction) : 0)
                .stroke(face.isOver ? Color.appNow : (isPaused ? Theme.dim : Color.appBlue), style: StrokeStyle(lineWidth: 12, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(reduceMotion ? nil : .timingCurve(0.25, 0.8, 0.3, 1, duration: 1.2), value: ringShown)
            VStack(spacing: 4) {
                Text(face.big)
                    .font(.system(size: 56, weight: .bold).monospacedDigit())
                    .tracking(-1)
                    .foregroundStyle(face.isOver ? Color.appNow : (isPaused ? Theme.secondary : Theme.text))
                    .contentTransition(.numericText())
                    .animation(reduceMotion ? nil : .snappy(duration: 0.3), value: face.big)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .padding(.horizontal, 24)
                Text(face.small).font(.system(size: 15).monospacedDigit()).foregroundStyle(Theme.secondary)
            }
        }
        .frame(width: 240, height: 240)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(face.spoken)
    }

    // MARK: ダイナミックアイランドの動き

    /// ダイナミックアイランドの場所。無い機種(ホームボタンのある iPhone・iPad など)では nil
    private struct Island {
        let top: CGFloat
        let width: CGFloat

        init?(safeTop: CGFloat, width: CGFloat) {
            guard UIDevice.current.userInterfaceIdiom == .phone, safeTop >= 59, width >= 370 else { return nil }
            top = safeTop - 48
            self.width = width
        }
    }

    private static let flight = 0.55

    private func islandView(_ island: Island) -> some View {
        ZStack(alignment: .top) {
            if let dropStart, let from = launch.from {
                TimelineView(.animation) { context in
                    drop(from: from, island: island, time: context.date.timeIntervalSince(dropStart))
                }
            }
            HStack {
                if islandOpen, let running {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        let face = TimerFace(running: running, planned: hub.store.anyItem(id: running.itemId).map(PaceMath.planned) ?? 0, now: context.date)
                        HStack {
                            ZStack {
                                Circle().stroke(Theme.track, lineWidth: 3)
                                Circle().trim(from: 0, to: max(0.001, face.ringFraction))
                                    .stroke(face.isOver ? Color.appNow : .appLink, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                                    .rotationEffect(.degrees(-90))
                            }
                            .frame(width: 17, height: 17)
                            Spacer()
                            Text(face.big).font(.system(size: 15, weight: .semibold).monospacedDigit())
                                .foregroundStyle(face.isOver ? Color.appNow : .appDone)
                        }
                        .padding(.horizontal, 12)
                    }
                    .transition(.opacity)
                }
            }
            .frame(width: islandOpen ? 262 : 122, height: 37)
            .background(.black, in: Capsule())
            .opacity(background ? 1 : 0)
            .offset(y: island.top)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// 青いしずく。ぼかしてから、こい所だけ残すと、島とくっつくように見える
    private func drop(from: CGRect, island: Island, time: TimeInterval) -> some View {
        let progress = min(1, max(0, time / Self.flight))
        let eased = progress * progress * (3 - 2 * progress)
        let startY = from.midY, endY = island.top + 18
        let x = from.midX + (island.width / 2 - from.midX) * eased
        // はじめはボタンの形。すぐに丸くちぢむ
        let gather = min(1, progress / 0.3)
        let width = from.width + (50 - from.width) * gather
        let stretch = sin(progress * .pi)
        return Canvas { context, _ in
            context.addFilter(.alphaThreshold(min: 0.5, color: .appBlue))
            context.addFilter(.blur(radius: 7))
            context.drawLayer { layer in
                let size = 50 - 26 * eased
                for (lag, scale) in [(0.0, 1.0), (0.07, 0.68)] {
                    let late = max(0, eased - lag)
                    let y = startY + (endY - startY) * late
                    let w = (gather < 1 ? width : size * (1 - 0.22 * stretch)) * scale, h = (gather < 1 ? from.height : size * (1 + 0.45 * stretch)) * scale
                    layer.fill(Path(roundedRect: CGRect(x: x - w / 2, y: y - h / 2, width: w, height: h), cornerRadius: min(w, h) / 2), with: .color(.white))
                }
                // 近づいたら、島も青くにじませて、つながって見えるようにする
                if progress > 0.75 {
                    let grow = (progress - 0.75) / 0.25 * 5
                    layer.fill(Path(roundedRect: CGRect(x: island.width / 2 - 61 - grow, y: island.top - grow, width: 122 + grow * 2, height: 37 + grow * 2),
                                    cornerRadius: 19 + grow), with: .color(.white))
                }
            }
        }
        .opacity(time > Self.flight + 0.12 ? 0 : 1)
    }

    private func play() async {
        guard !reduceMotion else {
            background = true
            shown = true
            ringShown = true
            islandOpen = true
            return
        }
        withAnimation(.easeOut(duration: 0.25)) { background = true }
        if launch.from != nil {
            dropStart = Date()
            try? await Task.sleep(for: .seconds(Self.flight))
            UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        }
        withAnimation(.pop(0.45)) { islandOpen = true }
        shown = true
        try? await Task.sleep(for: .milliseconds(180))
        ringShown = true
        dropStart = nil
    }

    /// 始めたときに出した画面は、輪が伸びるのを見せてから閉じる
    private func closeByItself() async {
        // 読み上げ(VoiceOver)を使っているときは、読む前に消えないように、開いたままにする
        guard launch.closesItself, !UIAccessibility.isVoiceOverRunning else { return }
        try? await Task.sleep(for: .seconds(2))
        guard !Task.isCancelled, !isTouched, hub.openTimer == launch else { return }
        close()
    }

    private func close() {
        guard !reduceMotion else { return finish() }
        withAnimation(.easeIn(duration: 0.2)) {
            background = false
            islandOpen = false
        }
        shown = false
        Task {
            try? await Task.sleep(for: .milliseconds(200))
            finish()
        }
    }

    private func finish() {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { hub.openTimer = nil }
    }
}

/// タイマーの画面に出す数字。経過した時間(今日タブ・ダイナミックアイランドと同じ、数え上げ)
struct TimerFace {
    let big: String
    let small: String
    let spoken: String
    /// 輪をどこまで描くか(0〜1)
    let ringFraction: Double
    let isOver: Bool

    init(running: RunningTimer, planned: Int, now: Date) {
        let worked = running.displaySeconds(now: now)
        big = NowNext.clockText(worked)
        guard planned > 0 else {
            small = "勉強した時間"
            spoken = "勉強した時間 \(NowNext.durationText(Int(worked / 60)))"
            ringFraction = 1
            isOver = false
            return
        }
        let rest = Double(planned * 60) - worked
        isOver = rest <= -60
        ringFraction = min(1, worked / Double(planned * 60))
        if rest > 0 {
            small = running.isPaused ? "予定 \(NowNext.durationText(planned))" : "\(ClockText.text(DayKey.minutesOfDay(now.addingTimeInterval(rest)))) まで"
            spoken = "\(NowNext.durationText(Int(worked / 60)))たちました。予定は\(NowNext.durationText(planned))"
        } else {
            small = "予定の\(NowNext.durationText(planned))をこえました"
            spoken = "予定より\(NowNext.durationText(Int(-rest / 60)))のびています"
        }
    }
}
