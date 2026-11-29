import SwiftUI
import WebKit

/// v2 root view: native tab bar + in-hierarchy reader overlay.
///
/// - Tabs: 题库 (native list) / 记录 / 我的. The site's desktop UI is no
///   longer copied; only the records/settings/tools pages are shown inside
///   web views, navigated to directly.
/// - The engine web view (index.html) is mounted as a 1x1 pt invisible
///   view that stays in the hierarchy at all times, on every tab. It is
///   the site's main window: AppState.openExam calls window.open on it,
///   so the practice page keeps window.opener and can post the score back.
///   It is 1x1 (never zero size, so its timers are not throttled) and
///   hit-testing is disabled so it can never intercept touches.
/// - The reader is an overlay in this same hierarchy — NOT a
///   fullScreenCover. v1 crashed when a modal was presented from inside
///   a WKUIDelegate callback; presenting nothing avoids that entirely.
struct ContentView: View {
    @EnvironmentObject var appState: AppState
    @State private var selectedTab = 0

    /// Ticks once a second; only polls the reader timer while reading.
    private let timer = Timer.publish(every: 1.0, on: .main, in: .common).autoconnect()

    /// The bundled upstream site. It is copied into the app bundle by the
    /// "Bundle IELTS Web" build phase (from IELTSAtlasApp/Web, downloaded
    /// from the official release by the CI workflow) as Web/index.html.
    private var webIndexURL: URL? {
        Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "Web")
    }

    var body: some View {
        Group {
            if let indexURL = webIndexURL {
                ZStack {
                    TabView(selection: $selectedTab) {
                        LibraryView()
                            .tabItem { Label("题库", systemImage: "book") }
                            .tag(0)
                        RecordsView()
                            .tabItem { Label("记录", systemImage: "chart.bar") }
                            .tag(1)
                        ProfileView()
                            .tabItem { Label("我的", systemImage: "person") }
                            .tag(2)
                    }

                    // Hidden engine (see header comment). Kept as a
                    // sibling of the TabView — not inside any tab — so it
                    // survives tab switches and is never torn down.
                    AtlasWebView(
                        url: indexURL,
                        readAccessURL: indexURL.deletingLastPathComponent(),
                        onCreatePopup: { popup in
                            appState.showReader(popup)
                        },
                        onClosePopup: {
                            appState.hideReader()
                        },
                        onWebViewCreated: { webView in
                            appState.engineWebView = webView
                        }
                    )
                    .frame(width: 1, height: 1)
                    .opacity(0)
                    .allowsHitTesting(false)

                    // Reader overlay (in-hierarchy, not a modal).
                    if appState.readerVisible,
                       let popup = appState.readerWebView {
                        readerOverlay(popup: popup)
                    }
                }
                .onReceive(timer) { _ in
                    if appState.readerVisible {
                        appState.pollReaderState()
                    }
                }
            } else {
                missingContentView
            }
        }
    }

    // MARK: - Reader overlay

    private func readerOverlay(popup: WKWebView) -> some View {
        GeometryReader { geometry in
            ZStack(alignment: .top) {
                PopupWebView(webView: popup)
                    .ignoresSafeArea()

                // Native top bar: translucent, sits above the web page's
                // own (hidden) header. The adapter hides the page header
                // and sub-header in reader mode.
                HStack(spacing: 10) {
                    Button(action: closeReader) {
                        Text("‹ 返回")
                            .font(.system(size: 16, weight: .semibold))
                    }
                    Text(appState.selectedExam?.title ?? "阅读练习")
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer()
                    if !appState.timerText.isEmpty {
                        Text(appState.timerText)
                            .font(.subheadline.monospacedDigit())
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                    Button("笔记") {
                        appState.tapReaderButton(id: "notes-drawer-btn")
                    }
                    .font(.subheadline)
                    Button("设置") {
                        appState.tapReaderButton(id: "settings-btn")
                    }
                    .font(.subheadline)
                    // Primary action mirrors the page: 提交 in normal
                    // practice, 退出 in memorize/review mode (the page
                    // relabels its submit button or shows its exit button
                    // there; see AppState.pollReaderState).
                    Button(appState.readerActionLabel) {
                        appState.performReaderAction()
                    }
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.blue)
                    .foregroundColor(.white)
                    .clipShape(Capsule())
                }
                .padding(.horizontal, 12)
                .padding(.top, geometry.safeAreaInsets.top + 8)
                .padding(.bottom, 10)
                .background(.ultraThinMaterial)
                .shadow(color: .black.opacity(0.08), radius: 4, y: 2)
            }
        }
        .ignoresSafeArea()
    }

    /// Back from the reader: ask the practice page to close itself
    /// (webViewDidClose hides the overlay), with a 0.8 s fallback that
    /// hides it even if the page never fires the close event.
    private func closeReader() {
        appState.readerWebView?.evaluateJavaScript("window.close()", completionHandler: nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            appState.hideReader()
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
