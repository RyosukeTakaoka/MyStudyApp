import SwiftUI
import WebKit

// カードの表・裏(HTML)を、Anki と同じように表示する部品。
// 中身の高さに合わせて、自分の高さを変えます(スクロールは外側の画面で行う)。
//
// 高さは、横幅が決まってから測る。一覧(LazyVStack)では、画面に出る前に横幅 0 のまま読みこみが終わることがあり、
// そのまま測ると 1 行 1 文字に折り返した、とても長い高さになって、カードの下に大きな空白が残る。
// そのため、横幅 0 で測った高さは使わず、横幅が変わったときと、中身の大きさが変わったときに測り直す。
//
// 「今日覚えるカード」の穴抜きでは、次の 2 つも使う:
//   script  … ページの見た目だけを変える JavaScript(穴の開け閉め・★)。html が同じなら読みこみ直さず、これだけ実行する
//   onCloze … ankicloze:// のリンク(穴)を押したときに呼ぶ。Safari には飛ばさない
// 勉強画面の「正しい答え」では、ハイライト用に次も使う:
//   onSelection   … 答えの中で文字を選んだ・選ぶのをやめたときに呼ぶ(選んだ文字と、その文字の何回目か)
//   onHighlightMenu … 文字を選んだときに出るメニューの「ハイライト」を押したときに呼ぶ
struct AnkiHTMLView: UIViewRepresentable {
    var html: String
    @Binding var height: CGFloat
    var script: String? = nil
    /// 文字の大きさ(pt)。nil なら 18
    var fontSize: CGFloat? = nil
    var onCloze: ((URL) -> Void)? = nil
    var onSelection: ((AnkiClozeWord?) -> Void)? = nil
    var onHighlightMenu: (() -> Void)? = nil

    func makeCoordinator() -> Coordinator { Coordinator(height: $height) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.dataDetectorTypes = []
        if onSelection != nil {
            // 弱い参照で包む(WebView と Coordinator がおたがいを持ち続けないように)
            config.userContentController.add(WeakMessageHandler(context.coordinator), name: AnkiAnswerHighlight.messageName)
        }
        config.userContentController.add(WeakMessageHandler(context.coordinator), name: AnkiHTMLPage.heightMessageName)
        config.userContentController.add(WeakMessageHandler(context.coordinator), name: AnkiPremise.messageName)
        let web = AnkiWebView(frame: .zero, configuration: config)
        web.onWidthChange = { [weak web, weak coordinator = context.coordinator] in
            guard let web else { return }
            coordinator?.widthChanged(in: web)
        }
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.isScrollEnabled = false
        web.scrollView.bounces = false
        web.allowsLinkPreview = false   // 穴(リンク)を長押ししても、リンクのプレビューを出さない
        web.navigationDelegate = context.coordinator
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {
        let coordinator = context.coordinator
        coordinator.height = $height
        coordinator.onCloze = onCloze
        coordinator.onSelection = onSelection
        (web as? AnkiWebView)?.highlightMenu = onHighlightMenu
        coordinator.script = script
        // 同じカードなら読みこみ直さない(数式のあるページは大きいので、元の HTML でくらべる)
        if coordinator.loaded != html {
            coordinator.loaded = html
            coordinator.applied = script
            coordinator.isLoaded = false
            // 最初の見た目(閉じた穴など)は、ページの中で先に決める(読みこみ途中に答えが見えないように)
            let first = script.map { "<script>\($0)</script>" } ?? ""
            web.loadHTMLString(AnkiHTMLPage.page(html + first, fontSize: fontSize), baseURL: nil)
        } else if coordinator.applied != script, let script {
            coordinator.applied = script
            coordinator.run(script, in: web)
        }
    }

    static func dismantleUIView(_ web: WKWebView, coordinator: Coordinator) {
        web.configuration.userContentController.removeScriptMessageHandler(forName: AnkiAnswerHighlight.messageName)
        web.configuration.userContentController.removeScriptMessageHandler(forName: AnkiHTMLPage.heightMessageName)
        web.configuration.userContentController.removeScriptMessageHandler(forName: AnkiPremise.messageName)
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        var height: Binding<CGFloat>
        var loaded: String?
        var script: String?
        var applied: String?
        /// いまの html の読みこみが終わったか(終わる前は、前のページや空のページを測ってしまうので測らない)
        var isLoaded = false
        var onCloze: ((URL) -> Void)?
        var onSelection: ((AnkiClozeWord?) -> Void)?

        /// 中身の高さ・前提や条文の開け閉め・答えの中で選んだところ(JavaScript から)
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            if message.name == AnkiHTMLPage.heightMessageName {
                if isLoaded, let web = message.webView { setHeight(message.body, in: web) }
                return
            }
            if message.name == AnkiPremise.messageName {
                let body = message.body as? [String: Any]
                if let kind = body?["kind"] as? String, let closed = body?["closed"] as? Bool {
                    AnkiPremise.setClosed(closed, kind: kind)
                }
                return
            }
            guard message.name == AnkiAnswerHighlight.messageName else { return }
            let body = message.body as? [String: Any]
            if let word = body?["word"] as? String, !word.isEmpty {
                let occurrence = (body?["occurrence"] as? NSNumber)?.intValue ?? 0
                onSelection?(AnkiClozeWord(word: word, occurrence: occurrence))
            } else {
                onSelection?(nil)
            }
        }

        init(height: Binding<CGFloat>) { self.height = height }

        private func setHeight(_ value: Any?, in webView: WKWebView) {
            // 横幅が決まる前に測った高さは使わない(決まったときに widthChanged で測り直す)
            guard webView.bounds.width > 0 else { return }
            let h: CGFloat? = (value as? NSNumber).map { CGFloat($0.doubleValue) } ?? (value as? CGFloat)
            guard let h, h > 0 else { return }
            DispatchQueue.main.async { [height] in
                if abs(height.wrappedValue - h) > 0.5 { height.wrappedValue = h }
            }
        }

        private func measure(_ webView: WKWebView) {
            webView.evaluateJavaScript(AnkiHTMLPage.measureJS) { [weak self, weak webView] value, _ in
                guard let webView else { return }
                self?.setHeight(value, in: webView)
            }
        }

        /// 横幅が変わったら折り返しも変わるので、高さを測り直す
        func widthChanged(in webView: WKWebView) {
            if isLoaded { measure(webView) }
        }

        /// 見た目を変える JavaScript を実行して、そのあとの高さを測り直す(読みこみ直しはしない)
        func run(_ script: String, in webView: WKWebView) {
            webView.evaluateJavaScript(script + ";\n" + AnkiHTMLPage.measureJS) { [weak self, weak webView] value, _ in
                guard let webView else { return }
                self?.setHeight(value, in: webView)
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            isLoaded = true
            // 読みこみ中に見た目が変わっていたら、いまの見た目にそろえる
            if let script, script != applied {
                applied = script
                run(script, in: webView)
            } else {
                measure(webView)
            }
            // 数式の文字(フォント)を読み終えると高さが少し変わるので、読み終えたあとにもう一度測る
            webView.callAsyncJavaScript(
                "await document.fonts.ready; return " + AnkiHTMLPage.measureJS + ";",
                arguments: [:], in: nil, in: .page
            ) { [weak self, weak webView] result in
                if case .success(let value) = result, let webView { self?.setHeight(value, in: webView) }
            }
        }

        // 穴(ankicloze://)は画面に知らせる。ほかのリンクは Safari で開く
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
            if let url = action.request.url, url.scheme == AnkiClozeHTML.scheme {
                onCloze?(url)
                decisionHandler(.cancel)
            } else if action.navigationType == .linkActivated, let url = action.request.url {
                UIApplication.shared.open(url)
                decisionHandler(.cancel)
            } else {
                decisionHandler(.allow)
            }
        }
    }
}

/// 文字を選んだときのメニューに「ハイライト」を足し、横幅が変わったことを知らせる WebView
final class AnkiWebView: WKWebView {
    var highlightMenu: (() -> Void)?
    var onWidthChange: (() -> Void)?
    private var lastWidth: CGFloat = 0

    override func layoutSubviews() {
        super.layoutSubviews()
        guard abs(bounds.width - lastWidth) > 0.5 else { return }
        lastWidth = bounds.width
        onWidthChange?()
    }

    override func buildMenu(with builder: UIMenuBuilder) {
        super.buildMenu(with: builder)
        guard let highlightMenu, builder.system == .context, builder.menu(for: .standardEdit) != nil else { return }
        let action = UIAction(title: "ハイライト", image: UIImage(systemName: "highlighter")) { _ in highlightMenu() }
        builder.insertChild(UIMenu(title: "", options: .displayInline, children: [action]), atStartOfMenu: .standardEdit)
    }
}

/// WKUserContentController は受け取る相手を強く持つので、弱い参照で包む
private final class WeakMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ target: WKScriptMessageHandler) { self.target = target }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}

/// 高さを自分で持つ版(ふつうはこちらを使う)
struct AnkiCardHTML: View {
    var html: String
    var script: String? = nil
    var fontSize: CGFloat? = nil
    var onCloze: ((URL) -> Void)? = nil
    var onSelection: ((AnkiClozeWord?) -> Void)? = nil
    var onHighlightMenu: (() -> Void)? = nil
    @State private var height: CGFloat = 40

    var body: some View {
        AnkiHTMLView(html: html, height: $height, script: script, fontSize: fontSize, onCloze: onCloze,
                     onSelection: onSelection, onHighlightMenu: onHighlightMenu)
            .frame(height: height)
    }
}
