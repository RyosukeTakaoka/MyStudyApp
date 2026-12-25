import SwiftUI

/// どの機械で動いているか
enum DeviceKind {
    /// Mac で動いているか(iPad 用のアプリを、そのまま Mac で開いているとき)
    static let isMac = ProcessInfo.processInfo.isiOSAppOnMac || ProcessInfo.processInfo.isMacCatalystApp
}

/// Mac で「集中モード(スクリーンタイム)…」を押したときの画面。
/// ほかのアプリからスクリーンタイムを動かす Apple の仕組みは iPhone・iPad だけのものなので、
/// Mac ではアプリを選ぶ部品を出さず、代わりのやり方を書いておく
struct FocusMacView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Label("集中モードは iPhone・iPad 専用です", systemImage: "iphone")
                        .font(.headline)
                    Text("Apple の決まりで、MyStudy から Mac のアプリを止めることはできません。iPhone の集中モードの設定も、Mac からは変えられません(設定は端末ごとです)。")
                        .font(.subheadline)
                }
                Section("iPhone の設定を変えるとき") {
                    Text("iPhone の MyStudy で、右上の … →「集中モード(スクリーンタイム)…」を開いてください。")
                }
                Section {
                    Text("1. 画面左上の Apple マーク →「システム設定」")
                    Text("2. 左の一覧の「スクリーンタイム」")
                    Text("3.「休止時間」で、止めたい時間を決める")
                    Text("4.「常に許可」に MyStudy を入れる(入れないと MyStudy も止まります)")
                } header: {
                    Text("Mac のアプリを止めたいとき")
                } footer: {
                    Text("これは Mac にもとからある機能です。時間は自分で決めるので、MyStudy の予定には合わせて動きません。")
                }
            }
            .themedList()
            .navigationTitle("集中モード")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("閉じる") { dismiss() }
                }
            }
        }
    }
}
