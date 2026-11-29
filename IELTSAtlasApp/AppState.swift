import SwiftUI
import WebKit

/// Shared app state: owns the reader (practice popup) presentation and a
/// reference to the hidden engine web view that loads the site's index.html.
///
/// The engine web view must stay alive for the whole app session: the site
/// opens a practice page with window.open from it, and reports the score
/// back via window.opener.postMessage, so the reader MUST be opened from
/// that web view (see AppState.openExam) — never by loading the practice
/// page URL directly.
final class AppState: ObservableObject {
    /// The practice popup web view, once the engine has created it.
    @Published var readerWebView: WKWebView?
    /// Whether the in-hierarchy reader overlay is on screen.
    @Published var readerVisible = false
    /// The exam currently open in the reader (for the native top bar).
    @Published var selectedExam: Exam?
    /// Text of the practice page's #timer element, polled while reading.
    @Published var timerText = ""
    /// Guards against hiding the reader twice (webViewDidClose + the
    /// asyncAfter fallback in ContentView can both fire).
    @Published var isDismissingReader = false

    /// Whether an exam open is in flight (row tapped, reader not shown
    /// yet). Cleared when the reader appears, or after a timeout.
    @Published var isOpeningExam = false

    /// The hidden engine web view (index.html). Weak: AtlasWebView owns it.
    weak var engineWebView: WKWebView?

    /// Open a reading practice. This evaluates window.open on the ENGINE
    /// web view so the practice page keeps window.opener pointing at the
    /// site's main window — that is the only channel the site uses to
    /// report the score back (unifiedReadingPage.js writes no storage
    /// itself). The engine coordinator creates the popup web view and
    /// hands it to showReader via onCreatePopup.
    func openExam(_ exam: Exam) {
        guard let engine = engineWebView else { return }
        selectedExam = exam
        isOpeningExam = true
        // Safety: never leave the "opening" spinner up forever if the
        // popup never arrives (e.g. the page failed to load).
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            guard let self = self, !self.readerVisible else { return }
            self.isOpeningExam = false
        }
        let encoded = exam.examId
            .addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)
            ?? exam.examId
        let js = "window.open('assets/generated/reading-exams/reading-practice-unified.html?examId=\(encoded)', 'exam_\(encoded)')"
        engine.evaluateJavaScript(js, completionHandler: nil)
    }

    /// Show the reader overlay for a popup the engine just created.
    func showReader(_ popup: WKWebView) {
        readerWebView = popup
        isDismissingReader = false
        isOpeningExam = false
        readerVisible = true
    }

    /// Hide the reader overlay and drop the popup reference. Idempotent.
    func hideReader() {
        if isDismissingReader { return }
        isDismissingReader = true
        readerVisible = false
        readerWebView = nil
        selectedExam = nil
        timerText = ""
        isOpeningExam = false
        DispatchQueue.main.async { [weak self] in
            self?.isDismissingReader = false
        }
    }

    /// Read the practice page's countdown text into timerText.
    /// Also tracks what the page's primary action button currently does:
    /// in normal practice it is 提交; in memorize mode the page relabels
    /// it "Exit", and in review (read-only) mode the page disables it and
    /// shows its #exit-btn instead. The native top bar mirrors that so
    /// its button never promises a submit the page cannot do.
    func pollReaderState() {
        guard let popup = readerWebView else { return }
        let js = """
        (function(){var t=document.getElementById('timer');\
        var s=document.getElementById('submit-btn');\
        var e=document.getElementById('exit-btn');\
        var label=s?s.textContent.trim():'';\
        var exitVisible=e&&e.offsetParent!==null;\
        return (t?t.textContent:'')+'\\u0001'+label+'\\u0001'+(exitVisible?'1':'0')+'\\u0001'+(s?(s.disabled?'1':'0'):'1');})()
        """
        popup.evaluateJavaScript(js) { [weak self] result, _ in
            guard let self = self,
                  let text = result as? String
            else { return }
            let parts = text.split(separator: "\u{0001}", omittingEmptySubsequences: false)
            if let timer = parts.first, !timer.isEmpty {
                self.timerText = String(timer)
            }
            let label = parts.count > 1 ? String(parts[1]) : ""
            let exitVisible = parts.count > 2 && parts[2] == "1"
            let submitDisabled = parts.count > 3 && parts[3] == "1"
            if label == "Exit" {
                self.readerActionLabel = "退出"
                self.readerActionIsExit = true
                self.readerActionTarget = "submit-btn"
            } else if exitVisible && submitDisabled {
                self.readerActionLabel = "退出"
                self.readerActionIsExit = true
                self.readerActionTarget = "exit-btn"
            } else {
                self.readerActionLabel = "提交"
                self.readerActionIsExit = false
                self.readerActionTarget = "submit-btn"
            }
        }
    }

    /// Label of the native reader bar's primary button ("提交" / "退出").
    @Published var readerActionLabel = "提交"
    /// Whether the primary button exits the reader instead of submitting.
    @Published var readerActionIsExit = false
    /// Which page button the primary action clicks.
    @Published var readerActionTarget = "submit-btn"

    /// Perform the native reader bar's primary action.
    func performReaderAction() {
        tapReaderButton(id: readerActionTarget)
    }

    /// Tap a button on the practice page by element id (notes / settings /
    /// submit in the native reader top bar).
    func tapReaderButton(id: String) {
        readerWebView?.evaluateJavaScript(
            "document.getElementById('\(id)')?.click()",
            completionHandler: nil
        )
    }
}
