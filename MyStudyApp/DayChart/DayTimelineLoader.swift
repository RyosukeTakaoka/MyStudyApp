import SwiftUI

/// その日の記録を読んで、timeline に入れる。
/// リストの中の部品に付けると、画面の外にあるあいだ読まれないので、画面全体に付ける
struct DayTimelineLoader: ViewModifier {
    let dayKey: String
    /// これが変わったら読み直す(今日の分を、タイマーを止めるたびに描き直すため)
    var refreshKey: Date? = nil
    /// 見本の画面のときの記録(本物のときは nil)
    var sampleSessions: [StudySession]? = nil
    @Binding var timeline: DayTimeline
    @Binding var isLoading: Bool
    /// 今 timeline に出している日(同じ日の読み直しか、日を変えたのかを見分ける)
    @State private var shownDay: String?
    /// いちばん新しい読みこみの番号(前の読みこみが後から終わっても、古い記録で上書きしないため)
    @State private var latestLoad = 0

    func body(content: Content) -> some View {
        content.task(id: "\(dayKey)|\(refreshKey?.timeIntervalSince1970 ?? 0)|\(sampleSessions?.count ?? 0)") {
            // 別の Task にする: 画面が切りかわっても、読みこみを最後まで続けるため
            await Task { await load() }.value
        }
    }

    /// iPhone に残っている記録を先に出し、サーバーの記録(この機能を入れる前の分など)を足す
    private func load() async {
        guard dayKey <= DayKey.today() else {   // 先の日の記録は無い
            latestLoad += 1
            shownDay = dayKey
            timeline = .empty
            isLoading = false
            return
        }
        isLoading = true
        latestLoad += 1
        let number = latestLoad
        // 離脱(タイマーなしでアプリを閉じていた時間)も、外側の輪に黄色で描く(この端末で数えた分)
        if let sampleSessions {
            timeline = DayTimeline.build(sessions: sampleSessions, dayKey: dayKey)
            isLoading = false
            return
        }
        let local = SessionHistory.shared.sessions(on: dayKey) + AnkiAwayLog().sessions(on: dayKey)
        // 同じ日の読み直しでは、今出ているものを残しておく(サーバーの分が一瞬消えて、一覧が縮まないように)
        if shownDay != dayKey {
            shownDay = dayKey
            timeline = DayTimeline.build(sessions: local, dayKey: dayKey)
        }
        var sessions = local
        if let start = DayKey.date(dayKey: dayKey, minutes: 0),
           let end = DayKey.date(dayKey: DayKey.adding(1, to: dayKey), minutes: 0),
           let remote = try? await RemoteAPI().fetchSessions(from: start, to: end) {
            // 同じ記録は id で1つにまとめられる(先に来たほうを使う)。
            // サーバーの記録を先にする: 別の端末で時刻を手で直したときも、新しい時刻で描くため
            // (この端末で直した分は、同期が終わってからサーバーに入り、そのあと描き直される)
            sessions = remote + local
        }
        // 読んでいるあいだに別の日へ移ったり、次の読みこみが始まったりしていたら、古い記録は出さない
        guard number == latestLoad else { return }
        timeline = DayTimeline.build(sessions: sessions, dayKey: dayKey)
        isLoading = false
    }
}
