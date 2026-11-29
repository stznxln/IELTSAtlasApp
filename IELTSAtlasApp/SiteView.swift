import SwiftUI
import WebKit

/// JavaScript snippets that drive the site's own navigation after a
/// SiteWebView finishes loading index.html.
///
/// All selectors were verified in upstream v0.6.3.2 index.html:
///   nav.main-nav button[data-view="practice"]  → 练习记录 (#practice-view)
///   nav.main-nav button[data-view="settings"]  → 系统设置 (#settings-view)
///   nav.main-nav button[data-view="more"]      → 更多工具
///   button[data-action="open-vocab"]           → 单词背诵 (#vocab-view)
///   button[data-action="open-reading-memorize"]→ 阅读背题 (#reading-notebook-view)
///   window.showAchievements()                 → 成就弹窗 (#achievements-modal, class 'show')
/// The site uses delegated click handlers, so programmatic .click() works.
/// Each snippet retries every 400 ms (up to ~5 s) because the site's
/// bundles attach their handlers lazily; clicking the same nav button
/// twice is harmless (showView is idempotent).
enum SiteNav {
    /// Click a main-nav button until its view becomes active.
    static func navJS(view: String, activeId: String) -> String {
        "(function(){var n=0;var t=setInterval(function(){n++;"
        + "var b=document.querySelector('nav.main-nav button[data-view=\"\(view)\"]');"
        + "if(b){b.click();}"
        + "var v=document.getElementById('\(activeId)');"
        + "if((v&&v.classList.contains('active'))||n>=12){clearInterval(t);}"
        + "},400);})();"
    }

    /// Open the "more" tools view, then click a tool card until its
    /// target section is no longer hidden.
    static func toolJS(actionSelector: String, targetId: String) -> String {
        "(function(){var n=0;var t=setInterval(function(){n++;"
        + "var m=document.querySelector('nav.main-nav button[data-view=\"more\"]');"
        + "if(m){m.click();}"
        + "var c=document.querySelector('\(actionSelector)');"
        + "if(c){c.click();}"
        + "var v=document.getElementById('\(targetId)');"
        + "if((v&&!v.hidden)||n>=12){clearInterval(t);}"
        + "},400);})();"
    }

    /// Open the achievements modal (window.showAchievements adds the
    /// 'show' class to #achievements-modal).
    static let achievements =
        "(function(){var n=0;var t=setInterval(function(){n++;"
        + "var m=document.querySelector('nav.main-nav button[data-view=\"more\"]');"
        + "if(m){m.click();}"
        + "if(typeof window.showAchievements==='function'){window.showAchievements();}"
        + "else{var c=document.querySelector('button[data-index-action=\"show-achievements\"]');if(c){c.click();}}"
        + "var v=document.getElementById('achievements-modal');"
        + "if((v&&v.classList.contains('show'))||n>=12){clearInterval(t);}"
        + "},400);})();"

    static let records = navJS(view: "practice", activeId: "practice-view")
    static let settings = navJS(view: "settings", activeId: "settings-view")
    static let vocab = toolJS(
        actionSelector: "button[data-action=\"open-vocab\"]",
        targetId: "vocab-view"
    )
    static let memorize = toolJS(
        actionSelector: "button[data-action=\"open-reading-memorize\"]",
        targetId: "reading-notebook-view"
    )
}

/// A WKWebView that loads the site's index.html and, once loaded, runs a
/// navigation snippet (see SiteNav) to open the wanted section.
///
/// This is a plain display web view: it shares the process pool and data
/// store with the engine, so records/settings read the same IndexedDB.
/// It deliberately does NOT implement createWebViewWith: if a link inside
/// it calls window.open, the site falls back to navigating this view
/// itself (its documented fallback); the reader is only ever opened from
/// the engine web view via AppState.openExam.
struct SiteWebView: UIViewRepresentable {
    /// JS to run after the page finishes loading (may be "").
    let navigateJS: String

    private var webIndexURL: URL? {
        Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "Web")
    }

    func makeUIView(context: Context) -> WKWebView {
        let webView = WKWebView(frame: .zero, configuration: AtlasWebConfig.makeConfiguration())
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        if let indexURL = webIndexURL {
            webView.loadFileURL(indexURL, allowingReadAccessTo: indexURL.deletingLastPathComponent())
        } else {
            webView.loadHTMLString(
                "<p style='font-family:-apple-system;padding:40px 20px'>缺少网页文件，请重新构建。</p>",
                baseURL: nil
            )
        }
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        // The site owns its own state once loaded.
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(navigateJS: navigateJS)
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        private let navigateJS: String
        private var didNavigate = false

        init(navigateJS: String) {
            self.navigateJS = navigateJS
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            // Run the navigation snippet once (the snippet itself retries
            // until the site's handlers are ready).
            if !navigateJS.isEmpty, !didNavigate {
                didNavigate = true
                webView.evaluateJavaScript(navigateJS, completionHandler: nil)
            }
        }

        func webView(_ webView: WKWebView,
                     decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            // Same PDF gate as the engine view: the site's PDF files are
            // not in the release ZIP, so a dead PDF navigation is blocked
            // with an explanation instead of a blank page.
            if let url = navigationAction.request.url,
               AtlasWebHelpers.isMissingBundledPDF(url) {
                AtlasWebHelpers.showMissingPDFAlert()
                decisionHandler(.cancel)
                return
            }
            // Links that would open a new window load in this view instead.
            if navigationAction.targetFrame == nil {
                webView.load(navigationAction.request)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView,
                     decidePolicyFor navigationResponse: WKNavigationResponse,
                     decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
            decisionHandler(.allow)
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            if webView.url != nil {
                webView.reload()
            }
        }

        // MARK: - JavaScript dialogs (same behaviour as the engine view)

        private func topViewController() -> UIViewController? {
            let scenes = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
            for scene in scenes {
                var vc = scene.keyWindow?.rootViewController
                while let presented = vc?.presentedViewController {
                    vc = presented
                }
                if let vc = vc { return vc }
            }
            return nil
        }

        func webView(_ webView: WKWebView,
                     runJavaScriptAlertPanelWithMessage message: String,
                     initiatedByFrame frame: WKFrameInfo,
                     completionHandler: @escaping () -> Void) {
            let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "确定", style: .default) { _ in completionHandler() })
            topViewController()?.present(alert, animated: true)
        }

        func webView(_ webView: WKWebView,
                     runJavaScriptConfirmPanelWithMessage message: String,
                     initiatedByFrame frame: WKFrameInfo,
                     completionHandler: @escaping (Bool) -> Void) {
            let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in completionHandler(false) })
            alert.addAction(UIAlertAction(title: "确定", style: .default) { _ in completionHandler(true) })
            topViewController()?.present(alert, animated: true)
        }
    }
}
