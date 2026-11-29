import SwiftUI
import WebKit

/// Shared process pool so the main web view and the practice popup web view
/// live in the same web process. The upstream site opens the reading page
/// with window.open and reports scores back via window.opener.postMessage,
/// which only works when both pages share a process pool.
enum AtlasWebConfig {
    static let sharedPool = WKProcessPool()

    static func makeConfiguration() -> WKWebViewConfiguration {
        let config = WKWebViewConfiguration()
        config.processPool = sharedPool
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.preferences.javaScriptCanOpenWindowsAutomatically = true

        // The site is loaded from file:// URLs and fetches local assets
        // from them; without these, XHR/fetch from file pages is blocked.
        config.preferences.setValue(true, forKey: "allowFileAccessFromFileURLs")
        config.preferences.setValue(true, forKey: "allowUniversalAccessFromFileURLs")

        let contentController = WKUserContentController()

        // Inject the mobile-adapter CSS at document start so the page never
        // flashes its desktop layout. The CSS is wrapped in JS that creates
        // a <style> element; at document start document.head may not exist
        // yet, so we append to documentElement (a <style> child of <html>
        // still applies).
        if let cssURL = Bundle.main.url(forResource: "mobile-adapter", withExtension: "css"),
           let css = try? String(contentsOf: cssURL, encoding: .utf8) {
            let cssJS = """
            (function(){var s=document.createElement('style');\
            s.id='ielts-mobile-adapter';\
            s.textContent=`\(escapeForTemplateLiteral(css))`;\
            (document.head||document.documentElement).appendChild(s);})();
            """
            contentController.addUserScript(
                WKUserScript(source: cssJS,
                             injectionTime: .atDocumentStart,
                             forMainFrameOnly: false))
        }

        // Inject the mobile-adapter JS at document end (DOM is ready).
        if let jsURL = Bundle.main.url(forResource: "mobile-adapter", withExtension: "js"),
           let js = try? String(contentsOf: jsURL, encoding: .utf8) {
            contentController.addUserScript(
                WKUserScript(source: js,
                             injectionTime: .atDocumentEnd,
                             forMainFrameOnly: false))
        }

        config.userContentController = contentController
        return config
    }

    /// Escape a string so it can be embedded safely inside a JS template
    /// literal (backticks / ${ ... } would otherwise break out of it).
    private static func escapeForTemplateLiteral(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "`", with: "\\`")
            .replacingOccurrences(of: "${", with: "\\${")
    }
}

/// Small shared helpers for the web views: PDF gating and alerts.
enum AtlasWebHelpers {
    /// True when the URL points at a PDF file that is NOT on disk.
    /// The release ZIP contains no PDF files, so the site's PDF buttons
    /// (the exam entries claim hasPdf) would otherwise open a dead
    /// window. A file URL that does exist is allowed through — WKWebView
    /// renders bundled PDFs inline. Non-file URLs are never blocked.
    static func isMissingBundledPDF(_ url: URL) -> Bool {
        guard url.pathExtension.lowercased() == "pdf", url.isFileURL else {
            return false
        }
        return !FileManager.default.fileExists(atPath: url.path)
    }

    static func topViewController() -> UIViewController? {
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

    static func showMissingPDFAlert() {
        let alert = UIAlertController(
            title: "无法打开 PDF",
            message: "这篇的 PDF 文件没有包含在这次打包里",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "确定", style: .default))
        topViewController()?.present(alert, animated: true)
    }
}

struct AtlasWebView: UIViewRepresentable {
    let url: URL
    let readAccessURL: URL
    var onCreatePopup: ((WKWebView) -> Void)?
    var onClosePopup: (() -> Void)?
    var onWebViewCreated: ((WKWebView) -> Void)?

    func makeUIView(context: Context) -> WKWebView {
        let webView = WKWebView(frame: .zero, configuration: AtlasWebConfig.makeConfiguration())
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.loadFileURL(url, allowingReadAccessTo: readAccessURL)
        onWebViewCreated?(webView)
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        // Nothing to update: the web content owns its own state.
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onCreatePopup: onCreatePopup, onClosePopup: onClosePopup)
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        private let onCreatePopup: ((WKWebView) -> Void)?
        private let onClosePopup: (() -> Void)?
        // Strong on purpose: the popup must stay alive between
        // createWebViewWith returning it and SwiftUI retaining it (the
        // handover is async), and while the reader overlay is up.
        // WKWebView delegates are weak, so this cannot form a cycle.
        // Cleared in webViewDidClose.
        private var popupWebView: WKWebView?

        init(onCreatePopup: ((WKWebView) -> Void)?, onClosePopup: (() -> Void)?) {
            self.onCreatePopup = onCreatePopup
            self.onClosePopup = onClosePopup
        }

        // MARK: - Popup windows (window.open from the site)

        func webView(_ webView: WKWebView,
                     createWebViewWith configuration: WKWebViewConfiguration,
                     for navigationAction: WKNavigationAction,
                     windowFeatures: WKWindowFeatures) -> WKWebView? {
            // The site opens a practice page in two steps: it first
            // reserves a blank window with window.open('about:blank'),
            // then opens the real practice URL with the same window name.
            // Returning the existing popup makes the second call navigate
            // that same popup. v1 returned nil here, which pushed the
            // site into its current-window fallback and, combined with
            // presenting a modal from inside this callback, crashed.
            // A popup opening another popup is still not supported.
            if let existing = popupWebView {
                return existing
            }
            let popup = WKWebView(frame: .zero, configuration: AtlasWebConfig.makeConfiguration())
            popup.navigationDelegate = self
            popup.uiDelegate = self
            popupWebView = popup
            // Never mutate SwiftUI state synchronously inside a
            // WKUIDelegate callback (it runs during the page's JS
            // execution); hand the popup over on the next runloop turn.
            DispatchQueue.main.async { [weak self] in
                self?.onCreatePopup?(popup)
            }
            return popup
        }

        func webViewDidClose(_ webView: WKWebView) {
            if webView === popupWebView {
                popupWebView = nil
                onClosePopup?()
            }
        }

        // MARK: - Web content process

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            // A web-process crash otherwise leaves a dead white view;
            // reload so the page comes back (state lives in IndexedDB).
            if webView.url != nil {
                webView.reload()
            }
        }

        // MARK: - Navigation policy

        func webView(_ webView: WKWebView,
                     decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            // PDF gate: the site's PDF buttons (exam entries claim hasPdf)
            // open a window for a file the release ZIP does not contain.
            // Block the dead navigation, tell the user why, and — if this
            // is the practice popup — dismiss the (blank) reader overlay
            // that was just opened for it. A PDF that IS bundled renders
            // inline in the popup instead.
            if let url = navigationAction.request.url,
               AtlasWebHelpers.isMissingBundledPDF(url) {
                AtlasWebHelpers.showMissingPDFAlert()
                if webView === popupWebView {
                    DispatchQueue.main.async { [weak self] in
                        self?.onClosePopup?()
                    }
                }
                decisionHandler(.cancel)
                return
            }
            // Links that would open a new window (targetFrame == nil) are
            // loaded in the same web view instead.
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

        // MARK: - JavaScript dialogs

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

        func webView(_ webView: WKWebView,
                     runJavaScriptTextInputPanelWithPrompt prompt: String,
                     defaultText: String?,
                     initiatedByFrame frame: WKFrameInfo,
                     completionHandler: @escaping (String?) -> Void) {
            let alert = UIAlertController(title: nil, message: prompt, preferredStyle: .alert)
            alert.addTextField { $0.text = defaultText }
            alert.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in completionHandler(nil) })
            alert.addAction(UIAlertAction(title: "确定", style: .default) { _ in
                completionHandler(alert.textFields?.first?.text)
            })
            topViewController()?.present(alert, animated: true)
        }
    }
}

/// Hosts a WKWebView created by AtlasWebView's popup callback (window.open)
/// as a full-size subview, for use inside the in-hierarchy reader overlay.
struct PopupWebView: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        webView.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: container.topAnchor),
            webView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
        ])
        return container
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        // The popup web view manages its own navigation; nothing to update.
    }
}
