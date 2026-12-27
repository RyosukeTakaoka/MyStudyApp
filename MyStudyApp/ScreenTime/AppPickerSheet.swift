import FamilyControls
import SwiftUI

/// Apple のアプリ選択画面を、自分のシートの中に入れたもの。
///
/// なぜ `.familyActivityPicker` を使わないか: iOS / iPadOS 18.4 から、シートの中で開くと、選び終わったときに
/// 元のシートまで閉じてしまう不具合が報告されている(https://developer.apple.com/forums/thread/790120)。
/// 元の画面が閉じると、選んだものを受け取る前に消えてしまう。自分のシートに入れれば、「決定」を押したときに必ず受け取れる
struct AppPickerSheet: View {
    /// 「決定」を押したときの答え
    enum Check: Equatable {
        /// そのまま決める
        case accept
        /// 決める前に確かめる
        case confirm(title: String, message: String, button: String)
        /// 決められない(理由を出す)
        case reject(String)
    }

    let title: String
    var check: (FamilyActivitySelection) -> Check = { _ in .accept }
    let onDone: (FamilyActivitySelection) -> Void

    @State private var selection: FamilyActivitySelection
    @State private var question: Check?
    @State private var asks = false
    @Environment(\.dismiss) private var dismiss

    init(title: String, selection: FamilyActivitySelection,
         check: @escaping (FamilyActivitySelection) -> Check = { _ in .accept },
         onDone: @escaping (FamilyActivitySelection) -> Void) {
        self.title = title
        self.check = check
        self.onDone = onDone
        _selection = State(initialValue: selection)
    }

    var body: some View {
        NavigationStack {
            FamilyActivityPicker(selection: $selection)
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("キャンセル") { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("決定", action: decide)
                    }
                }
                .alert(alertTitle, isPresented: $asks, presenting: question) { question in
                    if case .confirm(_, _, let button) = question {
                        Button(button) { finish() }
                        Button("選び直す", role: .cancel) {}
                    } else {
                        Button("OK", role: .cancel) {}
                    }
                } message: { question in
                    switch question {
                    case .confirm(_, let message, _): Text(message)
                    case .reject(let reason): Text(reason)
                    case .accept: EmptyView()
                    }
                }
        }
        // 選んでいる途中で、下へ引いて閉じてしまわないように
        .interactiveDismissDisabled()
    }

    private var alertTitle: String {
        if case .confirm(let title, _, _) = question { return title }
        return "決められません"
    }

    private func decide() {
        let result = check(selection)
        if result == .accept {
            finish()
        } else {
            question = result
            asks = true
        }
    }

    private func finish() {
        onDone(selection)
        dismiss()
    }
}
