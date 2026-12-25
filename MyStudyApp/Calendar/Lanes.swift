import Foundation

/// 時間が重なっている箱を、横に並べるための計算
enum Lanes {
    /// - Returns: id → (何列目か, その場所は何列に分かれているか)
    static func assign(_ blocks: [(UUID, Int, Int)]) -> [UUID: (lane: Int, count: Int)] {
        var result: [UUID: (lane: Int, count: Int)] = [:]
        var group: [(id: UUID, lane: Int)] = []
        var laneEnds: [Int] = []
        var groupEnd = Int.min

        func close() {
            for member in group { result[member.id] = (member.lane, max(1, laneEnds.count)) }
            group = []
            laneEnds = []
        }
        for (id, start, end) in blocks.sorted(by: { ($0.1, -$0.2) < ($1.1, -$1.2) }) {
            // 前の箱たちと重ならなくなったら、そこまでを1つのまとまりにする
            if start >= groupEnd { close() }
            if let free = laneEnds.firstIndex(where: { $0 <= start }) {
                laneEnds[free] = end
                group.append((id, free))
            } else {
                laneEnds.append(end)
                group.append((id, laneEnds.count - 1))
            }
            groupEnd = max(groupEnd, end)
        }
        close()
        return result
    }
}
