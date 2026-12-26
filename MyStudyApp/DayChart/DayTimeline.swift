import Foundation
import Observation

/// 円グラフの1区間(0時からの分数で表す)
struct TimelineSegment: Identifiable, Equatable {
    let id: UUID
    /// 0時からの分数(0〜1440)
    let startMinute: Double
    let endMinute: Double
    let title: String
    let subject: String
    /// 何本目の輪に描くか(0 = いちばん外側)。タイマーを同時に動かしたときだけ 1 以上になる
    let lane: Int
    /// 実測の区間のとき、タイマーを始めた予定の id(予定とのずれを調べるのに使う。予定の区間では nil)
    var itemId: UUID? = nil

    var minutes: Int { Int((endMinute - startMinute).rounded()) }
}

/// 科目ごとの合計
struct SubjectTotal: Equatable, Identifiable {
    let subject: String
    let minutes: Int
    /// 勉強時間の合計に入れるか(生活の時間は false)
    var isStudy: Bool = true
    var id: String { subject }
}

// 1日ぶんのタイマーの記録から、円グラフに描く形を作る計算。
// (画面の部品から分けて、テストできるようにしている)
struct DayTimeline: Equatable {
    /// 実測(タイマー・Anki タブの記録)。円グラフの外側に描く
    var segments: [TimelineSegment]
    /// 予定(時間つきの予定)。円グラフの内側に、うすい色で描く
    var planSegments: [TimelineSegment] = []
    /// 輪の数(同時に動いていたタイマーの数の最大)
    var laneCount: Int
    /// 勉強した合計(分)。同時に動かしていた時間は1回だけ数える。生活の時間(食事・移動など)は入れない
    var totalMinutes: Int
    var subjectTotals: [SubjectTotal]

    static let empty = DayTimeline(segments: [], laneCount: 1, totalMinutes: 0, subjectTotals: [])

    /// その日の予定(時間つき)を、内側の輪に描く形にする。時刻の無いやること・睡眠の行は入れない
    static func planSegments(items: [PlanItem], dayKey: String) -> [TimelineSegment] {
        items
            .filter { $0.date == dayKey && $0.isBlock && !$0.isSleep }
            .compactMap { item -> TimelineSegment? in
                guard let start = item.startMinutes, let end = item.endMinutes, end > start else { return nil }
                return TimelineSegment(id: item.id, startMinute: Double(start), endMinute: Double(end),
                                       title: item.title, subject: item.displaySubject, lane: 0)
            }
            .sorted { ($0.startMinute, $0.endMinute) < ($1.startMinute, $1.endMinute) }
    }

    static func build(sessions: [StudySession], plans: [PlanItem] = [], dayKey: String,
                      calendar: Calendar = DayKey.gregorian()) -> DayTimeline {
        guard let dayStart = DayKey.date(dayKey: dayKey, minutes: 0, calendar: calendar),
              let dayEnd = DayKey.date(dayKey: DayKey.adding(1, to: dayKey, calendar: calendar), minutes: 0, calendar: calendar)
        else { return .empty }

        // その日にかかっている区間だけを、0時〜24時の中に切りとる(日付をまたいだ区間も、その日の分だけ)
        var pieces: [(id: UUID, start: Double, end: Double, title: String, subject: String, itemId: UUID)] = []
        var seen = Set<UUID>()
        for session in sessions where !seen.contains(session.id) {
            seen.insert(session.id)
            let start = max(session.startedAt, dayStart)
            let end = min(session.endedAt, dayEnd)
            guard end > start else { continue }
            let startMinute = start.timeIntervalSince(dayStart) / 60
            let endMinute = end.timeIntervalSince(dayStart) / 60
            guard endMinute - startMinute >= 0.5 else { continue }   // 30秒未満は描かない
            pieces.append((session.id, startMinute, endMinute, session.title,
                           // 前の記録は睡眠も「生活」で入っているので、ここで「睡眠」に分ける
                           StudyKind.displaySubject(subject: session.subject, title: session.title), session.itemId))
        }
        pieces.sort { ($0.start, $0.end) < ($1.start, $1.end) }

        // 重なっている区間は、別の輪に置く(空いているいちばん外側の輪)
        var laneEnds: [Double] = []
        var segments: [TimelineSegment] = []
        for piece in pieces {
            let lane: Int
            if let free = laneEnds.firstIndex(where: { $0 <= piece.start }) {
                lane = free
                laneEnds[free] = piece.end
            } else {
                lane = laneEnds.count
                laneEnds.append(piece.end)
            }
            segments.append(TimelineSegment(id: piece.id, startMinute: piece.start, endMinute: piece.end,
                                            title: piece.title, subject: piece.subject, lane: lane,
                                            itemId: piece.itemId))
        }

        // 合計: 重なりは1回だけ数える。
        // 食事・移動などの生活の時間は、円グラフと一覧には描くが、勉強時間の合計には入れない
        var total = 0.0
        var currentStart: Double?
        var currentEnd = 0.0
        for piece in pieces where StudyKind.isStudy(subject: piece.subject, title: piece.title) {
            if let start = currentStart, piece.start <= currentEnd {
                currentEnd = max(currentEnd, piece.end)
                currentStart = start
            } else {
                if let start = currentStart { total += currentEnd - start }
                currentStart = piece.start
                currentEnd = piece.end
            }
        }
        if let start = currentStart { total += currentEnd - start }

        // 科目ごとの合計(多い順)
        // 勉強の科目は科目ごとに。生活の時間(「その他」の夕食などもふくむ)は、最後に「生活」1行にまとめる
        var bySubject: [String: Double] = [:]
        // 夜の睡眠・仮眠は「生活」に混ぜず、「睡眠」1行にする
        var lifeMinutes = 0.0
        var sleepMinutes = 0.0
        var classMinutes = 0.0
        for piece in pieces where piece.subject != DayTimeline.awaySubject {
            // 離脱は「生活」には入れない(円グラフの下に、別の行で合計を出す)
            if StudyKind.isStudy(subject: piece.subject, title: piece.title) {
                bySubject[piece.subject, default: 0] += piece.end - piece.start
            } else if StudyKind.isClass(subject: piece.subject, title: piece.title) {
                // 学校の授業は、生活とは別の 1 行にする
                classMinutes += piece.end - piece.start
            } else if StudyKind.isSleep(subject: piece.subject, title: piece.title) {
                sleepMinutes += piece.end - piece.start
            } else {
                lifeMinutes += piece.end - piece.start
            }
        }
        var subjectTotals = bySubject
            .map { SubjectTotal(subject: $0.key, minutes: Int($0.value.rounded())) }
            .filter { $0.minutes > 0 }
            .sorted { $0.minutes != $1.minutes ? $0.minutes > $1.minutes : $0.subject < $1.subject }
        if Int(classMinutes.rounded()) > 0 {
            subjectTotals.append(SubjectTotal(subject: "授業", minutes: Int(classMinutes.rounded()), isStudy: false))
        }
        if Int(lifeMinutes.rounded()) > 0 {
            subjectTotals.append(SubjectTotal(subject: "生活", minutes: Int(lifeMinutes.rounded()), isStudy: false))
        }
        if Int(sleepMinutes.rounded()) > 0 {
            subjectTotals.append(SubjectTotal(subject: StudyKind.sleepSubject, minutes: Int(sleepMinutes.rounded()), isStudy: false))
        }

        return DayTimeline(segments: segments, planSegments: planSegments(items: plans, dayKey: dayKey),
                           laneCount: max(1, laneEnds.count),
                           totalMinutes: Int(total.rounded()), subjectTotals: subjectTotals)
    }

    /// 0時からの分数 → "16:30"
    /// 離脱(タイマーなしでアプリを閉じていた時間)の区間の科目・題名
    static let awaySubject = "離脱"

    static func clock(_ minute: Double) -> String {
        let m = Int(minute.rounded())
        return String(format: "%d:%02d", m / 60, m % 60)
    }
}

/// タイマーの記録を、iPhone の中にずっと残しておく場所(グラフ用。サーバーに送ったあとも消さない)
@MainActor
@Observable
final class SessionHistory {
    static let shared = SessionHistory()

    private(set) var sessions: [StudySession] = []
    private let fileURL: URL?
    /// これより古い記録は、ファイルが大きくなりすぎないように捨てる
    private let keepDays: Int

    init(fileURL: URL? = SessionHistory.defaultFileURL, keepDays: Int = 400) {
        self.fileURL = fileURL
        self.keepDays = keepDays
        if let fileURL, let data = try? Data(contentsOf: fileURL),
           let saved = try? JSONDecoder().decode([StudySession].self, from: data) {
            sessions = saved
        }
    }

    nonisolated static var defaultFileURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("session-history.json")
    }

    nonisolated static func clearSaved() {
        if let url = defaultFileURL { try? FileManager.default.removeItem(at: url) }
    }

    func append(_ session: StudySession, now: Date = Date()) {
        guard !sessions.contains(where: { $0.id == session.id }) else { return }
        sessions.append(session)
        let limit = now.addingTimeInterval(-Double(keepDays) * 24 * 3600)
        sessions.removeAll { $0.endedAt < limit }
        save()
    }

    /// 手で直した記録に入れかえる・消した記録を取りのぞく
    func apply(upserts: [StudySession], deletes: Set<UUID>) {
        sessions.removeAll { deletes.contains($0.id) }
        for session in upserts {
            if let index = sessions.firstIndex(where: { $0.id == session.id }) {
                sessions[index] = session
            } else {
                sessions.append(session)
            }
        }
        save()
    }

    /// その日にかかっている記録
    func sessions(on dayKey: String, calendar: Calendar = DayKey.gregorian()) -> [StudySession] {
        guard let start = DayKey.date(dayKey: dayKey, minutes: 0, calendar: calendar),
              let end = DayKey.date(dayKey: DayKey.adding(1, to: dayKey, calendar: calendar), minutes: 0, calendar: calendar)
        else { return [] }
        return sessions.filter { $0.endedAt > start && $0.startedAt < end }
    }

    private func save() {
        guard let fileURL, let data = try? JSONEncoder().encode(sessions) else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }
}
