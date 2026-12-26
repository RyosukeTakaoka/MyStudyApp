import Foundation

/// iPhone は、アプリを開いた瞬間に出す絵(起動画面)を、アプリの置き場所に画像で覚えている。
/// アプリを更新しても古い絵(前の版の白い画面)が残ることがあるので、版が変わったら1回だけ消す。
/// 消すと、次に開くときに iPhone が今の起動画面(黒)で作り直す。予定や記録などのデータには関係ない
enum LaunchImageCache {
    private static let key = "launchImage.clearedBuild"

    static func clearOncePerBuild() {
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        guard UserDefaults.standard.string(forKey: key) != build else { return }
        UserDefaults.standard.set(build, forKey: key)
        Task.detached(priority: .utility) {
            let folder = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0].appending(path: "SplashBoard")
            try? FileManager.default.removeItem(at: folder)
        }
    }
}
