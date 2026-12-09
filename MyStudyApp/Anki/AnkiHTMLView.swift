import SwiftUI
import WebKit

// カードの表・裏(HTML)を、Anki と同じように表示する部品。
// 中身の高さに合わせて、自分の高さを変えます(スクロールは外側の画面で行う)。
struct AnkiHTMLView: UIViewRepresentable {
    var html: String
    @Binding var height: CGFloat

    func makeCoordinator() -> Coordinator { Coordinator(height: $height) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.dataDetectorTypes = []
        let web = WKWebView(frame: .zero, configuration: config)
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.isScrollEnabled = false
        web.scrollView.bounces = false
        web.navigationDelegate = context.coordinator
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {
        let page = AnkiHTMLView.page(html)
        guard context.coordinator.loaded != page else { return }
        context.coordinator.loaded = page
        web.loadHTMLString(page, baseURL: nil)
    }

    /// 文字の大きさ・色・ダークモードをそろえた 1 ページにする
    static func page(_ body: String) -> String {
        """
        <!doctype html><html><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1">
        <style>
          :root { color-scheme: light dark; }
          body { font: -apple-system-body; font-size: 18px; line-height: 1.6; margin: 0; padding: 4px 2px;
                 color: #1c1c1e; background: transparent; word-break: break-word; }
          @media (prefers-color-scheme: dark) { body { color: #f2f2f7; } }
          ol, ul { padding-left: 1.4em; margin: 0.3em 0; }
          hr { border: none; border-top: 1px solid rgba(128,128,128,.4); margin: 0.8em 0; }
          img { max-width: 100%; height: auto; }
          mark.ok { background: rgba(52,199,89,.28); color: inherit; border-radius: 3px; }
          mark.ng { background: rgba(255,59,48,.28); color: inherit; border-radius: 3px; }
        </style></head><body>\(body)</body></html>
        """
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var height: Binding<CGFloat>
        var loaded: String?

        init(height: Binding<CGFloat>) { self.height = height }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            webView.evaluateJavaScript("document.documentElement.scrollHeight") { [height] value, _ in
                if let h = value as? CGFloat, h > 0 {
                    DispatchQueue.main.async { height.wrappedValue = h }
                }
            }
        }

        // カードの中のリンクは、Safari で開く
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
            if action.navigationType == .linkActivated, let url = action.request.url {
                UIApplication.shared.open(url)
                decisionHandler(.cancel)
            } else {
                decisionHandler(.allow)
            }
        }
    }
}

/// 高さを自分で持つ版(ふつうはこちらを使う)
struct AnkiCardHTML: View {
    var html: String
    @State private var height: CGFloat = 40

    var body: some View {
        AnkiHTMLView(html: html, height: $height)
            .frame(height: height)
    }
}
