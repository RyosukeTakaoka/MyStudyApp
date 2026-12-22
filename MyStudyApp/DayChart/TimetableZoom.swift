import Foundation

/// 時間割の拡大の計算(どのくらい大きくするか・目盛りの細かさ・見えている時刻)。
/// 倍率 1 = 1時間が 66pt。いちばん大きくすると 1分が約 15pt になり、1分の記録にも題名が出る
enum TimetableZoom {
    static let range: ClosedRange<CGFloat> = 1...14
    /// ＋・− ボタンで進む倍率
    static let steps: [CGFloat] = [1, 2, 4, 8, 14]
    /// 倍率 1 のときの、1分あたりの高さ
    static let basePointsPerMinute: CGFloat = 1.1

    static func clamped(_ scale: CGFloat) -> CGFloat {
        guard scale.isFinite else { return range.lowerBound }
        return min(max(scale, range.lowerBound), range.upperBound)
    }

    /// 1つ大きい倍率(もう無ければ nil)。指で広げた半端な倍率からでも、次の段に進む
    static func next(after scale: CGFloat) -> CGFloat? { steps.first { $0 > scale * 1.05 } }

    /// 1つ小さい倍率(もう無ければ nil)
    static func previous(before scale: CGFloat) -> CGFloat? {
        steps.last { $0 < scale * 0.95 } ?? (scale > range.lowerBound ? range.lowerBound : nil)
    }

    /// 1時間の中に引く、細い線の間隔(分)。文字が重ならない細かさにする。倍率 1 のときは引かない
    static func tickMinutes(scale: CGFloat) -> Int? {
        [5, 10, 15, 30].first { CGFloat($0) * basePointsPerMinute * scale >= 40 }
    }

    /// 倍率の表示(「2倍」「2.5倍」)
    static func label(_ scale: CGFloat) -> String {
        let rounded = (Double(scale) * 10).rounded() / 10
        return rounded == rounded.rounded() ? "\(Int(rounded))倍" : "\(rounded)倍"
    }

    /// 画面の上から viewportY のところにある時刻(0時からの分数)
    /// scrolled = 上にかくれている長さ、topPadding = 0時の線より上のすきま
    static func minute(viewportY: CGFloat, scrolled: CGFloat, topPadding: CGFloat, scale: CGFloat) -> Double {
        let minute = Double((viewportY + scrolled - topPadding) / (basePointsPerMinute * scale))
        return min(max(minute, 0), 1440)
    }
}
