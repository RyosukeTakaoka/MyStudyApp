import SwiftUI

// 予定・タスクの1行。
//   ・タップ  → チェックが切りかわる(終わると、右のまるにチェックが入り、題名に線が引かれる)
//   ・長押し  → すぐにタイマーが始まる(メニューは出さない)
struct ItemRow: View {
    let item: PlanItem
    /// 題名の下に出す文字(「42分 / 90分」「11:05から 90分」)
    var side: String? = nil
    let onToggle: () -> Void
    /// 長押しされたとき(タイマー開始)。行の場所(画面の中の位置)を渡すので、そこから青いしずくを飛ばせる
    var onLongPress: ((CGRect?) -> Void)? = nil
    /// この行のようす。青いぬり・青い時刻は「タイマーが動いている」だけに使う(1つの色に2つの意味を持たせない)
    enum Status { case none, running, paused, now }
    var status = Status.none
    /// 進み具合(0〜1)。タイマーがある行だけ、線で出す
    var progress: Double? = nil
    /// 予定より何分のびているか
    var overMinutes = 0
    /// Anki の予定の枚数(「論点 12/30枚」)。終わると自動でチェックがつく
    var ankiText: String? = nil
    /// 終わった予定の一言(「15分おくれて開始・30分短かった」)。記録が無いときは nil
    var closingNote: String? = nil
    /// 「手順と注意」を開いているか
    @State private var showsGuide = false
    /// 行の場所。スクロールのたびに描き直さないように、箱(クラス)に入れておく
    @State private var place = Place()

    private final class Place { var frame: CGRect? }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            mainRow
            if item.hasGuide {
                guideToggle
                if showsGuide {
                    GuideBox(steps: item.steps, cautions: item.cautions)
                }
            }
        }
    }

    private var detail: String? {
        let end = item.endMinutes.map { "〜\(ClockText.text($0))" }
        let text = [end, side].compactMap { $0 }.joined(separator: "・")
        return text.isEmpty ? nil : text
    }

    /// 「今の予定」「一時停止中」の、色を使わないしるし
    private func statusTag(_ text: String) -> some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .overlay { Capsule().strokeBorder(Theme.dim) }
            .fixedSize()
    }

    private var statusText: String {
        switch status {
        case .running: return "タイマー中"
        case .paused: return "一時停止中"
        case .now: return "今の予定"
        case .none: return ""
        }
    }

    /// 「▶ 手順と注意」のボタン(押すと開く・閉じる。チェックは切りかわらない)
    private var guideToggle: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.2)) { showsGuide.toggle() }
        } label: {
            Label("手順と注意", systemImage: showsGuide ? "chevron.down" : "chevron.right")
                .font(.subheadline.bold())
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Theme.raised, in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.accentColor)
        .padding(.leading, 56)   // 時刻の分だけ右にずらして、題名とそろえる
        .accessibilityLabel(showsGuide ? "手順と注意を閉じる" : "手順と注意を開く")
    }

    /// 1行目: 時刻・題名・右のしるし(+10分 / まるいチェック)
    private var mainRow: some View {
        HStack(alignment: .center, spacing: 12) {
            if let start = item.startMinutes {
                Text(ClockText.text(start))
                    .font(.system(size: 15).monospacedDigit())
                    .foregroundStyle(status == .running ? Color.appDone : (status == .now ? Theme.text : Theme.secondary))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(width: 44, alignment: .leading)
            }

            VStack(alignment: .leading, spacing: 4) {
                if status == .paused || status == .now { statusTag(statusText) }
                StrikeTitle(text: item.title, done: item.done)
                    .font(.system(size: 17, weight: status == .none ? .regular : .semibold))
                    .foregroundStyle(Theme.text)
                if status == .running || status == .paused, let progress {
                    ThinBar(value: progress, color: status == .paused ? Theme.dim : (overMinutes > 0 ? .appNow : .appLink),
                            track: status == .paused ? Theme.line : Theme.track, height: 4)
                        .animation(.easeOut(duration: 0.9), value: progress)
                }
                if let detail {
                    HStack(spacing: 6) {
                        if status == .running { Image(systemName: "timer").foregroundStyle(Color.appDone) }
                        Text(detail).monospacedDigit()
                        SubjectTag(subject: item.displaySubject)
                    }
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.secondary)
                } else {
                    SubjectTag(subject: item.displaySubject)
                }
                if let note = item.note, !note.isEmpty {
                    Text(note)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                // つながっている週のやること(チェックすると、この箱が埋まる)
                if let goal = item.weekGoalText {
                    Label(goal, systemImage: "square.grid.3x3.square").labelStyle(TightLabelStyle())
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let ankiText {
                    Label(ankiText, systemImage: "rectangle.on.rectangle.angled").labelStyle(TightLabelStyle())
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                // 実績は「42分 / 90分」に出す。長さの無い予定・手で直したときは、ここにも書く
                if let minutes = item.actualMinutes, minutes > 0, side == nil || item.actualOverride != nil {
                    Label("実績 \(NowNext.durationText(minutes))" + (item.actualOverride != nil ? "(手直し)" : ""),
                          systemImage: item.actualOverride != nil ? "pencil" : "timer")
                        .labelStyle(TightLabelStyle())
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let closingNote {
                    Label(closingNote, systemImage: "clock").labelStyle(TightLabelStyle())
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if !item.done, overMinutes > 0 { Pill(text: "+\(overMinutes)分").fixedSize() }
            if !item.isSleep { DoneCircle(done: item.done) }
        }
        .frame(minHeight: 40)
        // 文字のない余白の部分も押せるようにする
        .contentShape(Rectangle())
        // 短く押したらチェック、0.4秒以上押したらタイマー開始
        .onTapGesture(perform: onToggle)
        .onLongPressGesture(minimumDuration: 0.4) {
            // しずくは、ボタンくらいの高さから飛ばす
            onLongPress?(place.frame.map { CGRect(x: $0.minX, y: $0.midY - 25, width: $0.width, height: 50) })
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { place.frame = $0 }
        // VoiceOver(読み上げ)用の説明と操作
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(statusText) \(item.timeRangeText ?? "") \(item.title) \(side ?? "") \(item.displaySubject) \(ankiText.map { "Anki \($0)" } ?? "") \(closingNote ?? "")")
        .accessibilityValue(item.done ? "完了" : "未完了")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onToggle() }
        .accessibilityAction(named: "タイマーを開始") { onLongPress?(nil) }
    }
}

/// 手順(番号つき)と注意(箇条書き)を表示する箱
struct GuideBox: View {
    let steps: [String]
    let cautions: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !steps.isEmpty {
                Text("手順")
                    .font(.subheadline.bold())
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text("\(index + 1).")
                                .monospacedDigit()
                            Text(step)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            if !cautions.isEmpty {
                Text("注意")
                    .font(.subheadline.bold())
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(cautions.enumerated()), id: \.offset) { _, caution in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text("・")
                            Text(caution)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
        .font(.subheadline)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.raised, in: RoundedRectangle(cornerRadius: 10))
        .padding(.leading, 56)
    }
}
