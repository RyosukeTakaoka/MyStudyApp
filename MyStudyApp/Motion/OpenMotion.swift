import Observation
import SwiftUI

/// 「アプリを開いたときの動き」の合図。
/// ・アプリを新しく開いたとき: ロゴ → 画面の動き
/// ・しばらく(10分以上)離れてから戻ったとき: 画面の動きだけ
/// ・タブを切りかえただけのときは動かさない
/// ・「視差効果を減らす」がオンなら、どれも動かさない(見る側で確かめる)
@MainActor
@Observable
final class OpenMotion {
    static let shared = OpenMotion()
    static let awayLimit: TimeInterval = 10 * 60

    /// 開くたびに1つふえる(画面は、これが変わったら動くか確かめる)
    private(set) var generation = 1
    /// ロゴの動きが終わったか(終わるまで、画面の動きは待つ)
    private(set) var logoDone: Bool
    /// いま出ているタブ
    @ObservationIgnored var currentTab: AppTab = .day
    /// 開いたときに出ていたタブ。このタブだけが、1回だけ動く
    @ObservationIgnored private var target: AppTab? = .day
    @ObservationIgnored private var leftAt: Date?

    private init() {
        logoDone = UIAccessibility.isReduceMotionEnabled
    }

    func finishLogo() { logoDone = true }

    func left(at now: Date = Date()) { leftAt = now }

    func returned(at now: Date = Date()) {
        defer { leftAt = nil }
        guard let leftAt, now.timeIntervalSince(leftAt) >= Self.awayLimit else { return }
        opened(on: currentTab)
    }

    /// 新しく開いたことにする
    func opened(on tab: AppTab) {
        currentTab = tab
        target = tab
        generation += 1
    }

    /// このあと、このタブを動かすか(はじめの形をかくしておくか決めるのに使う)
    func willPlay(_ tab: AppTab) -> Bool { target == tab && !UIAccessibility.isReduceMotionEnabled }

    /// このタブを、いま動かしてよいか。開いたあとの1回だけ true になる
    func take(_ tab: AppTab) -> Bool {
        guard willPlay(tab) else { return false }
        target = nil
        return true
    }
}

extension View {
    /// 開いたときの動きの合図を受けとって、shown を false → true にする
    func playsOpenMotion(_ tab: AppTab, shown: Binding<Bool>) -> some View {
        task(id: "\(OpenMotion.shared.generation)|\(OpenMotion.shared.logoDone)") {
            guard OpenMotion.shared.logoDone else { return }
            guard OpenMotion.shared.take(tab) else {
                shown.wrappedValue = true
                return
            }
            shown.wrappedValue = false
            try? await Task.sleep(for: .milliseconds(40))
            shown.wrappedValue = true
        }
    }
}

extension Animation {
    /// 少し行きすぎてから戻る、はずむ動き
    static func pop(_ duration: Double = 0.4) -> Animation { .timingCurve(0.34, 1.56, 0.64, 1, duration: duration) }
}

// MARK: - 数字がまわる文字

/// 「22:05」の数字が、メーターのように上下にまわって変わる文字
struct RollingText: View {
    let text: String
    let size: CGFloat
    var weight: Font.Weight = .bold
    /// 数字ではない文字(「:」「%」)の色
    var markColor: Color = .appDone
    /// false のあいだは 0 を出しておき、true になったら本当の数字までまわす
    var isShown = true
    var duration: Double = 1.4
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            // うしろの桁から数えて番号をつける(「9:55」→「10:05」のように桁がふえても、同じ桁が同じ場所でまわるように)
            let characters = Array(text)
            ForEach(Array(characters.enumerated().map { (id: characters.count - $0.offset, index: $0.offset, character: $0.element) }), id: \.id) { _, index, character in
                if let digit = character.wholeNumberValue {
                    RollingDigit(digit: isShown || reduceMotion ? digit : 0, size: size, weight: weight)
                        .animation(reduceMotion ? nil : .timingCurve(0.2, 0.9, 0.25, 1.06, duration: duration).delay(Double(index) * 0.08),
                                   value: isShown ? digit : 0)
                } else {
                    Text(String(character)).font(.system(size: size, weight: weight)).foregroundStyle(markColor)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
    }
}

/// 0〜9 をたてに並べた帯を、上下に動かして1つだけ見せる
private struct RollingDigit: View {
    let digit: Int
    let size: CGFloat
    let weight: Font.Weight

    var body: some View {
        let height = (size * 1.08).rounded()
        Text("0")
            .hidden()
            .frame(height: height)
            .overlay(alignment: .top) {
                VStack(spacing: 0) {
                    ForEach(0..<10, id: \.self) { Text("\($0)").frame(height: height) }
                }
                .fixedSize()
                .offset(y: -CGFloat(digit) * height)
            }
            .clipped()
            .font(.system(size: size, weight: weight).monospacedDigit())
    }
}

// MARK: - 開いたときの動きの部品

extension View {
    /// 上から順番に落ちてくる(開いたときの一覧)
    func dropIn(_ isShown: Bool, index: Int) -> some View {
        modifier(OpenOffset(isShown: isShown, distance: -16, delay: 1.0 + 0.06 * Double(min(index, 10))))
    }

    /// 下からすっと出る
    func riseIn(_ isShown: Bool, distance: CGFloat = 12, delay: Double = 0) -> some View {
        modifier(OpenOffset(isShown: isShown, distance: distance, delay: delay))
    }
}

private struct OpenOffset: ViewModifier {
    let isShown: Bool
    let distance: CGFloat
    let delay: Double

    func body(content: Content) -> some View {
        content
            .opacity(isShown ? 1 : 0)
            .offset(y: isShown ? 0 : distance)
            // 見せるときだけ動かす(かくすときは、一瞬で)
            .animation(isShown ? .timingCurve(0.2, 0.8, 0.3, 1, duration: 0.5).delay(delay) : nil, value: isShown)
    }
}
