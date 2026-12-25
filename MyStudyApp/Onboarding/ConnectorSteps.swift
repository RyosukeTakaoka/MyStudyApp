import SwiftUI
import UIKit

/// ふだん使っている AI
enum AIKind: String, CaseIterable, Identifiable {
    case claude = "Claude", chatGPT = "ChatGPT", other = "ほかのAI"
    var id: String { rawValue }

    var note: String { self == .other ? "手順を見ながらつなぎます" : "コネクタでつなぎます" }

    /// コネクタの設定の画面(ほかの AI は決まっていないので nil)
    var settingsURL: URL? {
        switch self {
        case .claude: URL(string: "https://claude.ai/settings/connectors")
        case .chatGPT: URL(string: "https://chatgpt.com/#settings/Connectors")
        case .other: nil
        }
    }
    var chatURL: URL? {
        switch self {
        case .claude: URL(string: "https://claude.ai/new")
        case .chatGPT: URL(string: "https://chatgpt.com/")
        case .other: nil
        }
    }
    var openTitle: String { self == .other ? "コピーした" : "\(rawValue) を開く" }

    var steps: [String] {
        switch self {
        case .claude: ["URLをコピーする", "Claude の 設定 → コネクタ を開く", "「カスタムコネクタを追加」でURLを貼る", "「追加」を押す"]
        case .chatGPT: ["URLをコピーする", "ChatGPT の 設定 → コネクタ(アプリ) を開く", "自分のコネクタを作る画面で、URLを貼る", "認証は「なし」を選んで、作る"]
        case .other: ["URLをコピーする", "AI の設定で「MCP」か「コネクタ」をさがす", "「リモートMCPサーバー」としてURLを貼る", "認証は「なし」を選ぶ"]
        }
    }
}

/// あなた専用のURL と、つなぎかた(はじめての設定と、設定の画面の両方で使う)
struct ConnectorSteps: View {
    let kind: AIKind
    private var connector: ConnectorStore { .shared }
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 10) {
                Text("あなた専用のURL").font(.system(size: 13)).foregroundStyle(Theme.secondary)
                if let url = connector.url {
                    HStack(spacing: 10) {
                        Text(url)
                            .font(.system(size: 13).monospaced())
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(Theme.text)
                        Spacer(minLength: 0)
                        Button(copied ? "コピーしました" : "コピー") {
                            // ほかの端末には渡さず、10分で消えるようにしてコピーする
                            UIPasteboard.general.setItems([["public.utf8-plain-text": url]],
                                                          options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(600)])
                            copied = true
                        }
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Color.appYellow)
                        .fixedSize()
                        .frame(minHeight: 36)
                    }
                } else if connector.isWorking {
                    ProgressView().frame(maxWidth: .infinity)
                } else {
                    if let problem = connector.problem { Text(problem).note() }
                    Button("URLを作る") { Task { await connector.create() } }
                        .buttonStyle(OutlineButtonStyle(height: 44))
                }
            }
            .card()
            VStack(alignment: .leading, spacing: 14) {
                ForEach(Array(kind.steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text("\(index + 1)").font(.system(size: 14, weight: .heavy)).foregroundStyle(Color.appYellow).frame(width: 14)
                        Text(step).font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.text)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .card()
            Text("このURLで読み書きできるのは、あなたの予定と記録だけです。いつでも設定から切れます。URLは鍵と同じなので、ほかの人に見せないでください。").note()
        }
        .task { await connector.create() }
    }
}

/// 設定から開く「AIをつなぐ」の画面
struct ConnectorSettingsView: View {
    @AppStorage("connector.kind") private var kind: AIKind = .claude
    private var connector: ConnectorStore { .shared }
    @Environment(\.openURL) private var openURL
    @State private var confirmsRevoke = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                (Text(kind == .other ? "AI に" : "\(kind.rawValue) に") + Text("\nこのアプリをつなぎます")).headline()
                if let used = connector.lastUsedAt {
                    Text("つながっています(最後に使ったのは \(used.formatted(date: .abbreviated, time: .shortened)))")
                        .font(.system(size: 13, weight: .bold)).foregroundStyle(Color.appGreen)
                }
                Picker("AI", selection: $kind) {
                    ForEach(AIKind.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                ConnectorSteps(kind: kind)
                if let url = kind.settingsURL {
                    Button(kind.openTitle) { openURL(url) }.buttonStyle(PrimaryButtonStyle())
                }
                if connector.url != nil {
                    Button("URLを作り直す(前のURLは使えなくなります)") { Task { await connector.create(replacing: true) } }
                        .buttonStyle(OutlineButtonStyle(height: 44))
                }
                if connector.url != nil || connector.isConnected {
                    Button("つながりを切る") { confirmsRevoke = true }
                        .buttonStyle(OutlineButtonStyle(height: 44, color: .appRed))
                }
            }
            .padding(20)
        }
        .background(Theme.bg)
        .navigationTitle("AIをつなぐ")
        .navigationBarTitleDisplayMode(.inline)
        .task { await connector.refresh() }
        .confirmationDialog("つながりを切りますか?", isPresented: $confirmsRevoke, titleVisibility: .visible) {
            Button("切る", role: .destructive) { Task { await connector.revoke() } }
        } message: {
            Text("いまのURLは使えなくなります。予定と記録は消えません。")
        }
    }
}
