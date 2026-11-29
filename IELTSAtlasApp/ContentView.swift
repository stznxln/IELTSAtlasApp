import SwiftUI
import WebKit

struct ContentView: View {
    @State private var popupWebView: WKWebView?
    @State private var showingPractice = false

    /// The bundled upstream site. It is copied into the app bundle by the
    /// "Bundle IELTS Web" build phase (from IELTSAtlasApp/Web, downloaded
    /// from the official release by the CI workflow) as Web/index.html.
    private var webIndexURL: URL? {
        Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "Web")
    }

    var body: some View {
        Group {
            if let indexURL = webIndexURL {
                AtlasWebView(
                    url: indexURL,
                    readAccessURL: indexURL.deletingLastPathComponent(),
                    onCreatePopup: { popup in
                        popupWebView = popup
                        showingPractice = true
                    },
                    onClosePopup: {
                        showingPractice = false
                        popupWebView = nil
                    }
                )
                .ignoresSafeArea()
            } else {
                missingContentView
            }
        }
        .fullScreenCover(isPresented: $showingPractice) {
            ZStack(alignment: .bottomLeading) {
                if let popupWebView = popupWebView {
                    PopupWebView(webView: popupWebView)
                        .ignoresSafeArea()
                }
                // Fallback way back to the library. The web page's own
                // submit / exit flow is the primary path; this pill is
                // only here in case the popup cannot be closed from the
                // page itself. Dismissing here drops the popup web view.
                Button(action: {
                    showingPractice = false
                    popupWebView = nil
                }) {
                    Text("‹ 返回题库")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                }
                .background(Color.black.opacity(0.55))
                .clipShape(Capsule())
                .padding(.leading, 16)
                .padding(.bottom, 20)
            }
        }
    }

    private var missingContentView: some View {
        VStack(spacing: 16) {
            Text("缺少网页文件")
                .font(.title2.bold())
            Text("IELTS Atlas 的网页文件（Web 文件夹）没有包含在这次构建里。重新构建一次即可恢复：构建工作流会自动从官方发布下载网页文件并打进 App。")
                .font(.body)
                .multilineTextAlignment(.center)
                .foregroundColor(.secondary)
                .padding(.horizontal, 32)
            // Honest no-op: there is no bundled content to reload from, so
            // this button intentionally does nothing; a rebuild is the fix.
            Button("重试") {}
                .buttonStyle(.borderedProminent)
        }
    }
}
