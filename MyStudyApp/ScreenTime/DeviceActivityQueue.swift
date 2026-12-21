import DeviceActivity
import Foundation

// DeviceActivityCenter(iPhone のスクリーンタイムの係)に頼む仕事を、画面とは別の「裏の1本の列」で順番に行う道具。
//
// なぜ: 監視の登録・止める・今の登録を聞く(startMonitoring / stopMonitoring / activities / schedule(for:))は、
// どれも係から返事が来るまで待つ作り。係が混んでいる(iPhone の容量が少ないときなど)と 10 秒以上かかることがあり、
// 画面の係(メインのスレッド)で待つと、iOS に「固まっている」と見なされてアプリを終わらされる(0x8BADF00D)。
// 2026-12-21 に、予定の同期(rescheduleBlocks)の中で待っていて 3 回終わらされた。
//
// 1本の列なので、頼んだ順に1つずつ行う(「止める」と「登録する」の順番が入れかわらない)。
enum DeviceActivityQueue {
    private static let queue = DispatchQueue(label: "com.ryosuketakaoka.MyStudyApp.deviceActivity", qos: .utility)

    /// work を裏の列で行う(画面は待たない)
    static func async(_ work: @escaping @Sendable (DeviceActivityCenter) -> Void) {
        queue.async { work(DeviceActivityCenter()) }
    }
}
