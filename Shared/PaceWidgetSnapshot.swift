import Foundation
#if canImport(WidgetKit)
import WidgetKit
#endif

/// 「今日の終わり」「今週の予定と実際」のウィジェットに渡すデータ。
/// (今日の予定そのものは WidgetSnapshot、目標の時刻は DayGoalPrefs、タイマーは TimerWidgetKind から読む)
struct PaceWidgetSnapshot: Codable, Equatable {
    /// 実際に勉強した区間(帯に描く)
    struct Record: Codable, Equatable {
        var start: Int
        var end: Int
        var subject: String
    }

    var dayKey: String?
    var records: [Record] = []
    var week: WeekPace?
}

enum PaceWidgetStore {
    static let kinds = ["DayEndWidget", "NowWidget", "WeekPaceWidget"]
    private static let file = "pace-widget.json"

    static func read(in dir: URL? = AppGroup.containerURL) -> PaceWidgetSnapshot {
        guard let dir, let data = try? Data(contentsOf: dir.appendingPathComponent(file)),
              let snapshot = try? JSONDecoder().decode(PaceWidgetSnapshot.self, from: data) else { return PaceWidgetSnapshot() }
        return snapshot
    }

    /// 書きかえる(前と同じなら何もしない)
    static func update(in dir: URL? = AppGroup.containerURL, _ change: (inout PaceWidgetSnapshot) -> Void) {
        let old = read(in: dir)
        var new = old
        change(&new)
        guard new != old, let dir, let data = try? JSONEncoder().encode(new) else { return }
        try? data.write(to: dir.appendingPathComponent(file), options: .atomic)
        reload()
    }

    static func reload() {
        #if canImport(WidgetKit)
        for kind in kinds { WidgetCenter.shared.reloadTimelines(ofKind: kind) }
        #endif
    }
}
