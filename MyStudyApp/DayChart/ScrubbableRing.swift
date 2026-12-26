import SwiftUI
import UIKit

/// 指でなぞれる円グラフ。なぞった時刻と、そのとき何をしていたか(実際・予定)を円の上に出す。
/// 今日は、はじめは「いま」を出していて、なぞったあとも「いまに戻す」で戻れる。
/// 見るだけで、記録や予定は変えない。円の見た目(DayRingChart)も変えない
struct ScrubbableRing: View {
    let dayKey: String
    let timeline: DayTimeline
    /// 円の下の「線 いま」を押した回数。増えたら「いま」に戻す
    var nowRequest = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// なぞっている時刻(0時からの分数)。指を離しても残す。nil = なぞっていない
    @State private var fingerMinute: Double?
    /// 指が内側(予定)の輪の上か
    @State private var isOnPlan = false

    private var isToday: Bool { dayKey == DayKey.today() }

    /// ある時刻にあるもの
    private struct Hit {
        var actuals: [TimelineSegment] = []
        var plan: TimelineSegment?
        var key: String { (actuals.map(\.id) + [plan?.id].compactMap { $0 }).map(\.uuidString).joined() }
    }

    var body: some View {
        let hit = fingerMinute.map(hit(at:))
        VStack(spacing: 8) {
            TimelineView(.everyMinute) { context in
                readout(minute: fingerMinute ?? (isToday ? Double(DayKey.minutesOfDay(context.date)) : nil))
            }
            ring(hit)
                .frame(maxWidth: 380)
                .frame(maxWidth: .infinity)
        }
        .padding(.vertical, 8)
        // 区間が変わったら、軽くブルッとする
        .sensoryFeedback(.selection, trigger: hit?.key) { _, new in new != nil }
        .onChange(of: dayKey) { fingerMinute = nil }
        .onChange(of: nowRequest) { withAnimation(.easeOut(duration: 0.2)) { fingerMinute = nil } }
        .sensoryFeedback(.impact, trigger: nowRequest)
    }

    // MARK: - 円

    private func ring(_ hit: Hit?) -> some View {
        DayRingChart(dayKey: dayKey, timeline: timeline,
                     selectedId: isOnPlan ? (hit?.plan?.id ?? hit?.actuals.first?.id) : (hit?.actuals.first?.id ?? hit?.plan?.id))
            .accessibilityValue(fingerMinute.map(spokenText(at:)) ?? "")
            // VoiceOver では、上下のスワイプで15分ずつ動かす
            .accessibilityAdjustableAction { direction in
                let now = fingerMinute ?? (isToday ? Double(DayKey.minutesOfDay(Date())) : 0)
                fingerMinute = min(max(now + (direction == .increment ? 15 : -15), 0), 1439)
            }
            .overlay {
                GeometryReader { geo in
                    let layout = DayRingLayout(size: geo.size, laneCount: timeline.laneCount)
                    let knob = fingerMinute.map { layout.point(radius: layout.outer + 6, minute: $0) }
                    ZStack {
                        if let fingerMinute, let knob {
                            // なぞっている時刻を指す針
                            Path { path in
                                path.move(to: layout.point(radius: layout.planInner * 0.8, minute: fingerMinute))
                                path.addLine(to: knob)
                            }
                            .stroke(Theme.text.opacity(0.8), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                            Circle().fill(Theme.text).frame(width: 14, height: 14).position(knob)
                        }
                        RingTouchView(knob: knob,
                                      accepts: { point in
                                          let radius = Self.radius(point, layout)
                                          return radius > layout.planInner * 0.6 && radius < layout.outer + 22
                                      },
                                      onMove: { scrub(to: $0, layout: layout) })
                    }
                }
                .accessibilityHidden(true)
            }
    }

    private static func radius(_ point: CGPoint, _ layout: DayRingLayout) -> CGFloat {
        hypot(point.x - layout.center.x, point.y - layout.center.y)
    }

    private func scrub(to point: CGPoint, layout: DayRingLayout) {
        // まん中のすぐ近くは向きが定まらないので、何もしない
        let radius = Self.radius(point, layout)
        guard radius > 12 else { return }
        isOnPlan = radius < layout.inner - 2
        fingerMinute = min(layout.minute(at: point), 1439)
    }

    private func hit(at minute: Double) -> Hit {
        Hit(actuals: timeline.segments
                .filter { minute >= $0.startMinute && minute < $0.endMinute }
                .sorted { $0.lane < $1.lane },
            plan: timeline.planSegments.first { minute >= $0.startMinute && minute < $0.endMinute })
    }

    private func spokenText(at minute: Double) -> String {
        let hit = hit(at: minute)
        return "\(DayTimeline.clock(minute))、実際 \(hit.actuals.first?.title ?? "なし")、予定 \(hit.plan?.title ?? "なし")"
    }

    // MARK: - 円の上の文字(いつも同じ行数にして、なぞっても円が上下に動かないようにする)

    private func readout(minute: Double?) -> some View {
        let hit = minute.map(hit(at:))
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text(minute.map(DayTimeline.clock) ?? "--:--")
                    .font(.system(size: 30, weight: .bold).monospacedDigit())
                    .foregroundStyle(minute == nil ? Theme.dim : Theme.text)
                if fingerMinute == nil, isToday {
                    Text("いま").font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.appNow)
                        // 「線 いま」を押したら、ここが少しはずむ(もう「いま」だったときも、押せたことがわかるように)
                        .phaseAnimator([1, 1.4], trigger: nowRequest) { text, scale in
                            text.scaleEffect(reduceMotion ? 1 : scale, anchor: .leading)
                        } animation: { _ in .easeOut(duration: 0.18) }
                }
                Spacer(minLength: 0)
                if fingerMinute != nil {
                    Button(isToday ? "いまに戻す" : "元に戻す", systemImage: "arrow.counterclockwise") {
                        withAnimation(.easeOut(duration: 0.2)) { fingerMinute = nil }
                    }
                    .labelStyle(TightLabelStyle())
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.appLink)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 34)
                    .background(Theme.raised, in: Capsule())
                    .padding(.vertical, 5)
                    .contentShape(Rectangle())
                    .buttonStyle(.plain)
                } else {
                    Text("円をなぞると時刻が動きます").font(.system(size: 12)).foregroundStyle(Theme.secondary)
                }
            }
            .frame(minHeight: 44)
            // 過ぎた日で、まだなぞっていないときは「—」(「なし」と書くと、記録が無い日に見えるため)
            line("実際", hit?.actuals.first, more: max(0, (hit?.actuals.count ?? 0) - 1), empty: minute == nil ? "—" : "なし")
            line("予定", hit?.plan, more: 0, empty: minute == nil ? "—" : "なし")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }

    private func line(_ label: String, _ segment: TimelineSegment?, more: Int, empty: String) -> some View {
        HStack(spacing: 6) {
            Text(label).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.secondary)
            if let segment {
                Circle().fill(SubjectStyle.color(for: segment.subject)).frame(width: 8, height: 8)
                Text(segment.title + (more > 0 ? " ほか\(more)件" : ""))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.text)
                Spacer(minLength: 4)
                Text("\(DayTimeline.clock(segment.startMinute))〜\(DayTimeline.clock(segment.endMinute))・\(NowNext.durationText(segment.minutes))")
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(Theme.secondary)
                    .layoutPriority(1)
            } else {
                Text(empty).font(.system(size: 14)).foregroundStyle(Theme.secondary)
            }
        }
        .lineLimit(1)
        .frame(minHeight: 20)
    }
}

/// 円の上の指の動きを受けとる、透明な部品。
/// 円はスクロールする画面の中にあるので、上下にはらったときは画面のスクロールにゆずる。時刻が動くのは、
/// ・輪を軽くタップしたとき ・少し(0.15秒)止めてから動かしたとき ・横に動かしたとき ・針の先のまるをつかんだとき
private struct RingTouchView: UIViewRepresentable {
    /// 針の先のまるの場所
    let knob: CGPoint?
    /// 指を受けとる場所か(輪の上だけ。まん中と四すみは、いつもスクロール)
    let accepts: (CGPoint) -> Bool
    let onMove: (CGPoint) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        let coordinator = context.coordinator
        let press = UILongPressGestureRecognizer(target: coordinator, action: #selector(Coordinator.handle(_:)))
        press.minimumPressDuration = 0.15
        let pan = UIPanGestureRecognizer(target: coordinator, action: #selector(Coordinator.handle(_:)))
        pan.maximumNumberOfTouches = 1
        let tap = UITapGestureRecognizer(target: coordinator, action: #selector(Coordinator.handle(_:)))
        for gesture in [press, pan, tap] {
            gesture.delegate = coordinator
            view.addGestureRecognizer(gesture)
        }
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { context.coordinator.parent = self }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: RingTouchView

        init(_ parent: RingTouchView) { self.parent = parent }

        @objc func handle(_ gesture: UIGestureRecognizer) {
            switch gesture.state {
            // タップは .ended だけが来る
            case .began, .changed, .ended: parent.onMove(gesture.location(in: gesture.view))
            default: break
            }
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            parent.accepts(touch.location(in: gesture.view))
        }

        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard let pan = gesture as? UIPanGestureRecognizer else { return true }
            let moved = pan.translation(in: pan.view)
            if abs(moved.x) > abs(moved.y) { return true }
            guard let knob = parent.knob else { return false }
            let now = pan.location(in: pan.view)
            return hypot(now.x - moved.x - knob.x, now.y - moved.y - knob.y) < 30
        }

        /// 画面のスクロールは、上の pan が「自分ではない」と決めるまで待つ
        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            gesture is UIPanGestureRecognizer && other is UIPanGestureRecognizer && other.view is UIScrollView
        }
    }
}
