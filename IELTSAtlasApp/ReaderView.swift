// ReaderView.swift — the core reading screen.
// In-hierarchy view (pushed on the navigation stack, never a modal):
// fullscreen native passage + a bottom questions panel (not a modal sheet,
// so the passage above the panel stays scrollable, tappable and
// double-tappable). The panel slides up with a spring, like a sheet, and
// adjusts freely to any height between 45% and 95% by dragging its header
// only; scrolling the questions never resizes it, and there is no grabber
// bar at the top. The question numbers jump to a question without closing
// the panel, and are only tappable after submitting (before that they just
// show answered/unanswered). Once an attempt is submitted — this attempt,
// a viewed record, or review mode — the reader stays in review: the timer
// stops, the questions turn read-only, and the top-right button becomes
// 重做 instead of 提交. Back uses the system's own iOS 26 content
// backswipe: swipe back from anywhere in the content, the page
// follows the finger and the return can be cancelled by swiping
// back — no custom drag, no offset. That gesture only works when
// the system navigation bar and the default back button are kept.
// In suite mode the three passages live in a paging TabView (see
// SuiteReaderView): swiping left/right turns the page like a book,
// the pages follow the finger, and the top bar stays put — no
// hand-rolled drag, which fought the passage ScrollView and rebuilt
// the whole destination on every switch. The suite toolbar lives on
// that paging container, not on each page: a per-page toolbar
// duplicated during page turns and overflowed the bar with a "..."
// menu beside 提交. The container's bar shows 第 x/y 篇 (no chevron
// switch buttons — swiping is the way to switch), a 题目 icon, the
// shared countdown and 提交/重做; its buttons reach the visible
// page through the session's toolbarRequest, which the page consumes.
// Leaving without submitting saves the work as a draft, and
// reopening offers to resume (asked in the library, before opening).
// The toolbar's 题目 is an icon (list.bullet), not text, and the
// trailing cluster is fixed-size: the full text cluster overflowed
// the bar during a page turn and showed a "..." menu beside 提交.
// The questions panel lifts above the keyboard (keyboardHeight
// offset) so a focused fill-in field is never covered — a custom
// overlay gets no automatic avoidance.
// Long-press a word in the questions to look it up in the system dictionary:
// all question text (stems, statements, options, assign stems, completion
// text) is a selectable UITextView, so the system's own long-press selects
// the word and offers Look Up. The text sits inside the row's Button, so
// tapping anywhere in a row selects that option / opens the picker, while
// the text view's own long-press cancels the Button tap, so looking a word
// up never also selects it. Double-tap a word in the passage to
// toggle a yellow highlight mark (persisted per exam);
// double-tap again to clear it.
import SwiftUI
import UIKit

/// Light haptic tap feedback, used for row taps and answer selections.
/// (Top-level so both the reader and the library can use it.)
func lightHaptic() {
    UIImpactFeedbackGenerator(style: .light).impactOccurred()
}

// MARK: - Reader context

/// A one-shot request from the suite toolbar to the visible page.
/// The toolbar lives on the paging container (SuiteReaderView), not
/// on each page — a per-page toolbar duplicates during TabView page
/// turns and overflows the bar with a "..." menu — so the container
/// cannot touch a page's own @State directly. It sets this instead;
/// the visible page consumes it (see ReaderView's onChange) and
/// clears it so the other pages do not act on it again.
enum SuiteToolbarRequest {
    case showQuestions
    case submit
    case redo
}

final class SuiteSession: ObservableObject {
    let id: String
    var exams: [Exam]
    @Published var currentIndex = 0
    let anchor: Date
    @Published var pausedSeconds: TimeInterval = 0
    private var pausedAt: Date?
    /// Submitted results per exam. @Published so the container toolbar
    /// (which owns 提交/重做) updates when a passage is submitted.
    @Published var resultsByExam: [String: [QuestionResult]] = [:]
    var answersByExam: [String: [String: [String]]] = [:]
    var elapsedByExam: [String: Int] = [:]
    /// @Published so the container toolbar's timer colour updates when
    /// the pause toggles (the pause itself is session-level already).
    @Published var isPaused = false
    /// One-shot toolbar request for the visible page (see above).
    @Published var toolbarRequest: SuiteToolbarRequest?
    /// Set when all three passages are submitted and the combined score
    /// is shown; the reader then must not save a draft for this session.
    var isComplete = false

    init(exams: [Exam]) {
        self.id = "suite_" + String(Int(Date().timeIntervalSince1970), radix: 36) + "_" + UUID().uuidString.prefix(6)
        self.exams = exams
        self.anchor = Date()
    }

    /// Restore a suite from a saved draft: the anchor is back-dated so the
    /// shared 60-minute countdown resumes where it left off, and the
    /// already-submitted passages keep their results toward the combined
    /// score.
    init(draft: SuiteDraft, exams: [Exam]) {
        self.id = draft.sessionId
        self.exams = exams
        self.currentIndex = draft.currentIndex
        self.answersByExam = draft.answersByExam
        self.resultsByExam = draft.resultsByExam
        self.anchor = Date().addingTimeInterval(TimeInterval(-draft.elapsedSeconds))
    }
    var remainingSeconds: Int {
        max(0, 3600 - Int(Date().timeIntervalSince(anchor) - pausedSeconds))
    }
    var elapsedSeconds: Int { 3600 - remainingSeconds }
    func togglePause() {
        if isPaused {
            if let at = pausedAt { pausedSeconds += Date().timeIntervalSince(at) }
            pausedAt = nil; isPaused = false
        } else { pausedAt = Date(); isPaused = true }
    }
}

enum ReaderContext {
    case single(openMode: SingleOpenMode, onSubmit: ([QuestionResult], [String: [String]], Int) -> Void)
    case suite(session: SuiteSession, onAdvance: () -> Void, onSwitch: (Int) -> Void)
    case review(record: PracticeRecord)
}

// MARK: - Wrapping flow layout for inline blanks

struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 0
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0
        for sub in subviews {
            let s = sub.sizeThatFits(.init(width: width, height: nil))
            if x > 0 && x + s.width > width { x = 0; y += rowH + spacing; rowH = 0 }
            x += s.width + spacing; rowH = max(rowH, s.height)
        }
        return CGSize(width: width, height: y + rowH)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for sub in subviews {
            let s = sub.sizeThatFits(.init(width: bounds.width, height: nil))
            if x > bounds.minX && x + s.width > bounds.maxX { x = bounds.minX; y += rowH + spacing; rowH = 0 }
            sub.place(at: CGPoint(x: x, y: y), proposal: .init(width: s.width, height: s.height))
            x += s.width + spacing; rowH = max(rowH, s.height)
        }
    }
}

/// A non-editable, non-scrolling, selectable UITextView for question text.
/// Long-press a word to look it up in the app's own bundled English
/// dictionary: an explicit UILongPressGestureRecognizer reads the word at
/// the touch point (the text view's own long-press selection, reported via
/// textViewDidChangeSelection, never fired on device) and reports it
/// through `onWordSelected` so the reader can show its English definition
/// in a small popup. The system Look Up menu is deliberately NOT used: it
/// needs a downloaded system dictionary and never appeared reliably. The
/// text view must NOT sit inside a SwiftUI Button: a Button wrapping it
/// swallowed the long-press, so the dictionary popup never appeared at
/// all (v5–v12). Rows use a plain HStack with a tap gesture instead.
/// Tapping the text is handled by the row's tap gesture (select / toggle /
/// open the picker); the text view itself has no tap action. Do NOT add
/// SwiftUI gestures or .textSelection to the wrapper.
struct SelectableTextView: UIViewRepresentable {
    let text: String
    let font: UIFont
    var textColor: UIColor = .label
    var onWordSelected: ((String) -> Void)? = nil

    /// The system edit menu (Look Up, Copy, …) is suppressed: lookup goes
    /// through the bundled dictionary popup instead.
    final class LookupTextView: UITextView {
        override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
            false
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onWordSelected: onWordSelected)
    }

    func makeUIView(context: Context) -> UITextView {
        let tv = LookupTextView()
        tv.isEditable = false
        tv.isSelectable = true
        tv.isScrollEnabled = false
        tv.backgroundColor = .clear
        tv.textContainerInset = .zero
        tv.textContainer.lineFragmentPadding = 0
        tv.textContainer.lineBreakMode = .byWordWrapping
        tv.dataDetectorTypes = []
        tv.font = font
        tv.textColor = textColor
        tv.adjustsFontForContentSizeCategory = true
        tv.text = text
        tv.delegate = context.coordinator
        context.coordinator.textView = tv
        // An explicit long-press recognizer is the lookup trigger. The
        // text view's built-in long-press selection (reported via
        // textViewDidChangeSelection) never fired on device, so the
        // dictionary popup never appeared at all. This recognizer reads
        // the word at the touch point directly and reports it, so it does
        // not depend on the selection ever changing. Its
        // cancelsTouchesInView (UIKit default true) cancels the touch for
        // the row Button the text sits inside, so a long-press does not
        // also select the option / open the picker.
        let longPress = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleLongPress(_:)))
        tv.addGestureRecognizer(longPress)
        return tv
    }

    func updateUIView(_ uiView: UITextView, context: Context) {
        if uiView.text != text { uiView.text = text }
        uiView.font = font
        uiView.textColor = textColor
        context.coordinator.onWordSelected = onWordSelected
    }

    class Coordinator: NSObject, UITextViewDelegate {
        var onWordSelected: ((String) -> Void)?
        weak var textView: UITextView?
        private var lastReportedRange: NSRange?
        private var lastReportedWord: String?
        private var lastReportedAt: Date?

        init(onWordSelected: ((String) -> Void)?) {
            self.onWordSelected = onWordSelected
        }

        /// Report a word once: the long-press recognizer and the
        /// selection-change fallback can both fire for one press, and
        /// reporting the same word twice would re-present the popup.
        private func reportWord(_ word: String) {
            let clean = word.trimmingCharacters(in: .punctuationCharacters)
            guard !clean.isEmpty else { return }
            if clean == lastReportedWord,
               let at = lastReportedAt, Date().timeIntervalSince(at) < 1.0 { return }
            lastReportedWord = clean
            lastReportedAt = Date()
            onWordSelected?(clean)
        }

        /// The long-press trigger: read the word at the touch point
        /// directly, so lookup does not depend on the text view's
        /// selection ever changing. The word is found by expanding from
        /// the touched character to the surrounding letters (apostrophes
        /// inside a word, e.g. "don't", count as part of it). The touch
        /// may land on a space or punctuation next to a word, or just
        /// past the end of the text, so the nearest letter is found by
        /// scanning outward a few characters either way. This uses plain
        /// String indices on purpose: the tokenizer's
        /// rangeEnclosingPosition needs a UITextDirection, and the SDK
        /// this project builds with has no .forward/.backward member on
        /// it, which broke the v12 build.
        @objc func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
            guard recognizer.state == .began, let tv = textView,
                  let text = tv.text, !text.isEmpty else { return }
            let point = recognizer.location(in: tv)
            guard let position = tv.closestPosition(to: point) else { return }
            let offset = tv.offset(from: tv.beginningOfDocument, to: position)
            // Find the nearest letter to the touch, scanning outward up
            // to a few characters: the touch may land on a space or
            // punctuation next to a word, or just past the end of the text.
            let clamped = min(max(offset, 0), text.count - 1)
            var letterIndex: String.Index? = nil
            for distance in 0...4 {
                let forward = clamped + distance
                if forward < text.count {
                    let idx = text.index(text.startIndex, offsetBy: forward)
                    if text[idx].isLetter { letterIndex = idx; break }
                }
                let backward = clamped - distance
                if backward >= 0 {
                    let idx = text.index(text.startIndex, offsetBy: backward)
                    if text[idx].isLetter { letterIndex = idx; break }
                }
            }
            guard let idx = letterIndex else { return }
            var start = idx
            while start > text.startIndex {
                let prev = text.index(before: start)
                if text[prev].isLetter || text[prev] == "'" { start = prev } else { break }
            }
            var end = text.index(after: idx)
            while end < text.endIndex {
                if text[end].isLetter || text[end] == "'" { end = text.index(after: end) } else { break }
            }
            let word = String(text[start..<end]).trimmingCharacters(in: .punctuationCharacters)
            reportWord(word)
            // Clear any selection the built-in text interaction made, so
            // the word is not left highlighted after the popup closes.
            DispatchQueue.main.async {
                tv.selectedRange = NSRange(location: 0, length: 0)
            }
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            let range = textView.selectedRange
            // A quick tap only moves the caret (length 0); a long-press
            // selects a whole word. Report only a new word selection.
            guard range.length > 0 else { lastReportedRange = nil; return }
            guard range != lastReportedRange else { return }
            guard let text = textView.text as NSString?,
                  range.location + range.length <= text.length else { return }
            let word = text.substring(with: range)
            lastReportedRange = range
            reportWord(word)
            // Clear the highlight so the word is not left selected (and so
            // long-pressing the same word again still reports it).
            DispatchQueue.main.async {
                textView.selectedRange = NSRange(location: range.location, length: 0)
            }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        guard let width = proposal.width else { return nil }
        uiView.isScrollEnabled = false
        if uiView.text != text { uiView.text = text }
        uiView.font = font
        let size = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: size.height)
    }
}

/// The long-press dictionary popup: a small sheet showing the word and its
/// English definitions from the bundled dictionary.
struct DictionaryPopupView: View {
    let word: String
    @EnvironmentObject private var dictionaryStore: DictionaryStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(word).font(.title2).fontWeight(.bold)
                    let entries = dictionaryStore.definitions(for: word)
                    if entries.isEmpty {
                        Text("词典中没有收录这个词。")
                            .font(.body).foregroundColor(.secondary)
                    } else {
                        ForEach(Array(entries.enumerated()), id: \.offset) { index, entry in
                            VStack(alignment: .leading, spacing: 2) {
                                if !entry.pos.isEmpty {
                                    Text(entry.pos).font(.caption).fontWeight(.semibold)
                                        .foregroundColor(.blue)
                                }
                                Text("\(index + 1). \(entry.def)").font(.body)
                            }
                        }
                    }
                }
                .padding()
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle("查词")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}

/// A long-press lookup request: the word to show in the dictionary popup.
private struct LookupRequest: Identifiable {
    let word: String
    var id: String { word }
}

// MARK: - Reader

struct ReaderView: View {
    let exam: Exam
    let context: ReaderContext

    @EnvironmentObject private var recordStore: RecordStore
    @EnvironmentObject private var dictionaryStore: DictionaryStore
    @Environment(\.dismiss) private var dismiss

    /// The suite session, observed. The suite toolbar lives on the
    /// paging container (SuiteReaderView), not on this page, so it
    /// reaches the page through the session's @Published
    /// toolbarRequest — but this page must OBSERVE the session for
    /// its .onChange(of: toolbarRequest) to fire at all. Without an
    /// @ObservedObject here the page never re-renders on a request
    /// (in suite mode tick() changes no state either), so the
    /// toolbar's 题目 button did nothing. In single/review mode
    /// there is no session; the placeholder is never used (its
    /// toolbarRequest stays nil and suiteSession returns nil).
    @ObservedObject private var observedSession: SuiteSession

    init(exam: Exam, context: ReaderContext) {
        self.exam = exam
        self.context = context
        if case .suite(let session, _, _) = context {
            _observedSession = ObservedObject(wrappedValue: session)
        } else {
            _observedSession = ObservedObject(wrappedValue: SuiteSession(exams: []))
        }
    }

    @State private var answers: [String: [String]] = [:]
    @State private var showQuestions = false
    @State private var panelHeightFraction: CGFloat = 0.45  // questions panel visible height, fraction of screen (opens at 45%)
    @State private var dragBaseFraction: CGFloat = 0.45     // panel height when the current header drag started
    /// Set once the open mode has been applied, so re-appearing (e.g.
    /// after the dictionary sheet closes) does not re-apply it.
    @State private var openModeApplied = false
    /// This reader's own passage index within the suite, derived from
    /// its fixed exam (not the session's shared currentIndex). The
    /// toolbar's 第 x/y 篇 display and the prev/next buttons use this,
    /// so each page of the suite's paging TabView shows its own
    /// position even while the session cursor points elsewhere.
    private var suiteIndex: Int? {
        guard let session = suiteSession else { return nil }
        return session.exams.firstIndex(where: { $0.examId == exam.examId })
    }
    /// The submitted record being viewed, if this exam was already
    /// submitted and has no unfinished draft: opening it shows the last
    /// record directly (answers + score) instead of a fresh attempt, and
    /// the top-right button becomes 重做. Nil while doing a fresh attempt.
    @State private var viewingRecord: PracticeRecord?
    /// Set when this reading was submitted, so leaving afterwards does not
    /// save a draft for work that is already a finished record.
    @State private var didSubmit = false
    /// All alerts go through this one state: SwiftUI only honours ONE
    /// .alert per view — extra .alert modifiers are silently ignored, which
    /// is why the dictionary alert never appeared in v7 (it was shadowed by
    /// the two alerts after it in the modifier chain).
    @State private var activeAlert: ReaderAlert?
    @State private var wordHighlights: Set<String> = []  // "paraIndex:wordIndex", persisted per exam
    /// Single-reading timer counts UP from 00:00 (elapsed time); it turns
    /// red after 20 minutes. Suite mode keeps the 60-minute countdown
    /// (SuiteSession.remainingSeconds) and auto-submits at zero.
    @State private var elapsedSeconds = 0
    @State private var isPaused = false
    @State private var showScore = false
    @State private var scoreResults: [QuestionResult] = []

    /// The single alert this screen can show (see activeAlert).
    private enum ReaderAlert: Identifiable {
        case submitConfirm
        var id: String {
            switch self {
            case .submitConfirm: return "submitConfirm"
            }
        }
    }
    @State private var highlightParagraph: String?
    @State private var jumpQuestionId: String?
    @State private var activeBlankKey: String?
    /// Long-press dictionary lookup: set when a word is long-pressed in
    /// the questions; presents the dictionary popup sheet.
    @State private var lookupRequest: LookupRequest?
    @FocusState private var focusedField: String?
    @State private var timerExpiredHandled = false
    /// Keyboard height, tracked so the questions panel can lift above
    /// the keyboard when a fill-in field is focused. The panel is a
    /// custom overlay, not a sheet, so it gets none of the system's
    /// automatic keyboard avoidance — without this the focused field
    /// sits under the keyboard.
    @State private var keyboardHeight: CGFloat = 0
    /// Stored ticker: created once per view identity, so body re-evaluation
    /// cannot spawn duplicate 1-second timers (an inline Timer.publish in
    /// .onReceive would re-subscribe on every render).
    @State private var ticker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private var isReview: Bool { if case .review = context { return true }; return false }
    private var reviewRecord: PracticeRecord? { if case .review(let r) = context { return r }; return nil }
    /// The suite session, via the observed object (see above) so the
    /// view re-renders when its @Published values change. Nil outside
    /// suite mode.
    private var suiteSession: SuiteSession? { if case .suite = context { return observedSession }; return nil }

    private var timerText: String {
        let s = suiteSession?.remainingSeconds ?? elapsedSeconds
        return String(format: "%02d:%02d", s / 60, s % 60)
    }
    /// Red when the time is running out (suite: last 5 minutes of the
    /// 60-minute countdown) or over the 20-minute mark (single: count-up).
    private var timerIsLow: Bool {
        if let session = suiteSession { return session.remainingSeconds <= 300 }
        return elapsedSeconds > 1200
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottom) {
                passageView
                if showQuestions && !showScore {
                    questionsPanel(screenHeight: geo.size.height)
                        // Lift the whole panel above the keyboard so a
                        // focused fill-in field is never covered by it:
                        // the panel is a custom overlay, so the system
                        // does not move it on its own. The full keyboard
                        // height (not capped): a tall (95%) panel's
                        // header may slide off the top while typing, but
                        // the field itself is always visible — that is
                        // what matters while the keyboard is up, and the
                        // panel returns when the keyboard dismisses.
                        .offset(y: -keyboardHeight)
                        .transition(.move(edge: .bottom))
                }
                if showScore { scoreOverlay }
            }
            // A spring, like a sheet's own slide: the panel glides up
            // instead of snapping, and settles without bouncing.
            .animation(.spring(response: 0.35, dampingFraction: 0.85), value: showQuestions)
            .coordinateSpace(name: "readerSpace")
        }
        // The questions panel is a frame anchored at the bottom: it must
        // reach the very bottom edge of the screen, not stop at the bottom
        // safe area (home-indicator strip), or the passage shows through
        // below it. Ignoring the bottom safe area extends the panel's
        // frame down to the screen edge.
        .ignoresSafeArea(edges: .bottom)
        // The system navigation bar is KEPT (and the default back
        // button with it): that is what makes the iOS 26 native
        // content backswipe work — swipe back from anywhere in the
        // content, finger-following, cancelable. Hiding the bar (v24)
        // or replacing the back button with a custom one kills it.
        // The library uses a large title; without .inline this screen
        // would inherit it, leaving a blank band under the toolbar
        // that only closes up once the passage is scrolled.
        .navigationBarTitleDisplayMode(.inline)
        // Full-screen reading: hide the bottom tab bar while a passage is open.
        .toolbar(.hidden, for: .tabBar)
        .toolbarBackground(Color(.systemBackground), for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbar {
            // Single / review mode only. In suite mode the toolbar
            // lives on the paging container (SuiteReaderView): a
            // per-page toolbar here duplicates during TabView page
            // turns and overflows the bar with a "..." menu beside
            // 提交, which is what the user saw. An empty toolbar
            // contributes nothing, so the container's bar is the
            // only one in suite mode.
            if suiteSession == nil {
                ToolbarItem(placement: .principal) {
                    Text(exam.title).font(.headline).lineLimit(1)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    HStack(spacing: 12) {
                        // 题目 opens the questions panel: an icon, not text.
                        // The trailing cluster (题目 + timer + 提交) was wide
                        // enough that, during a suite page turn, the bar
                        // briefly overflowed and showed a "..." menu button
                        // to the right of 提交; an icon keeps it compact so
                        // the bar fits through the transition.
                        Button { showQuestions = true } label: {
                            Image(systemName: "list.bullet")
                        }
                        if !isReview {
                            Button(timerText) { togglePause() }
                                .font(.system(.body, design: .monospaced))
                                .foregroundColor(timerIsLow ? .red : (isPaused ? .gray : .primary))
                            if viewingRecord != nil || didSubmit {
                                // This exam was already submitted (either the
                                // last record is on screen, or this attempt
                                // was just submitted): redo it from scratch.
                                Button("重做") { redo() }
                                    .fontWeight(.semibold)
                            } else {
                                Button("提交") { activeAlert = .submitConfirm }
                                    .fontWeight(.semibold)
                            }
                        }
                    }
                    // Never compress during a transition: a squeezed
                    // trailing cluster is what trips the "..." overflow.
                    .fixedSize()
                }
            }
        }
        .alert(item: $activeAlert) { alert in
            switch alert {
            case .submitConfirm:
                return Alert(
                    title: Text("提交答案？"),
                    message: Text("提交后可以看到得分与解析。未作答的题目按错误计分。"),
                    primaryButton: .destructive(Text("提交")) { submit() },
                    secondaryButton: .cancel(Text("取消"))
                )
            }
        }
        // Long-press dictionary popup: a small sheet with the word's
        // English definitions from the bundled dictionary. The questions
        // panel is an overlay, not a sheet, so this is the only sheet
        // on the screen and it works from both the passage and the
        // questions.
        .sheet(item: $lookupRequest) { request in
            DictionaryPopupView(word: request.word)
                .presentationDetents([.medium])
        }
        .onAppear { onAppear() }
        .onDisappear { saveDraftIfNeeded() }
        .onReceive(ticker) { _ in tick() }
        // Suite mode: keep this passage's answers in the session as
        // they are given, so swiping to another page of the paging
        // TabView never loses them — the page switch goes through the
        // TabView binding, not through a switch function, so nothing
        // else saves them on the way out. This only writes the
        // in-memory session (answersByExam is not @Published, so it
        // triggers no re-render); the draft file itself is still
        // written on disappear, in saveDraftIfNeeded.
        .onChange(of: answers) { newAnswers in
            if let session = suiteSession {
                session.answersByExam[exam.examId] = newAnswers
            }
        }
        .onChange(of: showQuestions) { isOpen in
            if isOpen { panelHeightFraction = 0.45; dragBaseFraction = 0.45 }
        }
        // Suite toolbar requests (see SuiteToolbarRequest): the suite
        // toolbar lives on the paging container, not on this page, so
        // it cannot set this page's @State directly. It sets the
        // session's toolbarRequest instead; the visible page consumes
        // it here. The paging TabView keeps all three readers alive,
        // so all three see the request — only the page on screen
        // (suiteIndex == currentIndex) acts, then clears it so the
        // others do not act on it again.
        .onChange(of: suiteSession?.toolbarRequest) { request in
            guard let request = request, let session = suiteSession,
                  suiteIndex == session.currentIndex else { return }
            switch request {
            case .showQuestions:
                showQuestions = true
            case .submit:
                activeAlert = .submitConfirm
            case .redo:
                redo()
            }
            session.toolbarRequest = nil
        }
        // Keyboard: track its height so the questions panel can lift
        // above it (see the offset on questionsPanel below). The
        // animation matches the keyboard's own duration.
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { notification in
            guard let frame = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
            let duration = notification.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double ?? 0.25
            withAnimation(.easeOut(duration: duration)) { keyboardHeight = frame.height }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { notification in
            let duration = notification.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double ?? 0.25
            withAnimation(.easeOut(duration: duration)) { keyboardHeight = 0 }
        }
    }

    private var passageView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let title = exam.passage.title {
                        Text(title).font(.title2).fontWeight(.bold)
                    }
                    if let subtitle = exam.passage.subtitle {
                        Text(subtitle).font(.subheadline).foregroundColor(.secondary)
                    }
                    if let intro = exam.passage.intro {
                        Text(intro).font(.subheadline).foregroundColor(.secondary)
                            .padding(10).background(Color.secondary.opacity(0.08)).cornerRadius(8)
                    }
                    ForEach(Array(exam.passage.paragraphs.enumerated()), id: \.offset) { index, para in
                        paragraphView(para, index: index)
                    }
                    Color.clear.frame(height: 32)
                }
                .padding()
                .onTapGesture { withAnimation { showQuestions = true } }
            }
            .onChange(of: jumpQuestionId) { _ in jumpToQuestion(proxy: proxy) }
        }
    }

    private func paragraphView(_ para: Paragraph, index: Int) -> some View {
        let paraId = para.letter ?? "p\(index)"
        return Group {
            if para.role == "subhead" {
                wordFlowView(para.text, paraIndex: index).font(.headline).padding(.top, 6)
            } else if let letter = para.letter {
                HStack(alignment: .top, spacing: 8) {
                    Text(letter).font(.headline).foregroundColor(.blue)
                        .frame(width: 22, alignment: .leading)
                    wordFlowView(para.text, paraIndex: index).font(.body)
                }
            } else {
                wordFlowView(para.text, paraIndex: index).font(.body)
            }
        }
        .id("para-\(paraId)")
        .padding(8)
        .background(highlightParagraph == paraId ? Color.yellow.opacity(0.35) : Color.clear)
        .cornerRadius(8)
    }

    /// Passage text as individually double-tappable words: double-tap a word
    /// to toggle a yellow highlight mark (a note); double-tap again to clear
    /// it. Each word keeps its trailing space as a separate subview so the
    /// FlowLayout wraps exactly like normal text. The high-priority
    /// double-tap wins over the passage single-tap that opens the questions.
    private func wordFlowView(_ text: String, paraIndex: Int) -> some View {
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        return FlowLayout(spacing: 0) {
            ForEach(Array(words.enumerated()), id: \.offset) { wordIndex, word in
                Text(word)
                    .background(wordHighlights.contains("\(paraIndex):\(wordIndex)") ? Color.yellow.opacity(0.5) : Color.clear)
                    .highPriorityGesture(
                        TapGesture(count: 2).onEnded {
                            toggleWordHighlight(paraIndex: paraIndex, wordIndex: wordIndex)
                        }
                    )
                    // Long-press a passage word for the dictionary popup.
                    // (The questions already had this via the text view's
                    // long-press recognizer; the passage words are plain
                    // Text, so they need their own long-press here.)
                    // A long-press is not a tap, so it does not also open
                    // the questions panel or toggle the highlight.
                    .onLongPressGesture(minimumDuration: 0.5) {
                        lookupRequest = LookupRequest(word: word)
                    }
                Text(" ")
            }
        }
    }

    private var wordHighlightsKey: String { "wordHighlights.\(exam.examId)" }

    private func loadWordHighlights() {
        if let saved = UserDefaults.standard.array(forKey: wordHighlightsKey) as? [String] {
            wordHighlights = Set(saved)
        }
    }

    private func toggleWordHighlight(paraIndex: Int, wordIndex: Int) {
        let id = "\(paraIndex):\(wordIndex)"
        if wordHighlights.contains(id) { wordHighlights.remove(id) } else { wordHighlights.insert(id) }
        UserDefaults.standard.set(Array(wordHighlights).sorted(), forKey: wordHighlightsKey)
    }

    // MARK: - Questions panel (a sheet with two detents, 45% / 95%,
    // so the passage behind it stays scrollable and tappable)

    // MARK: - Questions panel (bottom panel, not a modal sheet, so the
    // passage above it stays scrollable, tappable and double-tappable)

    private let maxPanelFraction: CGFloat = 0.95  // panel can be dragged up to 95% of the screen
    private let minPanelFraction: CGFloat = 0.45  // opens at 45%; dragging below this closes it

    /// The questions panel: a frame anchored at the bottom of the screen.
    /// It is NOT a system sheet — a sheet only snaps between two fixed
    /// heights, and dragging the questions inside it drags the whole
    /// sheet taller. This panel adjusts freely to any height between
    /// 45% and 95% by dragging its header only; scrolling the questions
    /// never resizes it. There is no grabber bar at the top (it covered
    /// the question numbers); the whole header row is the drag area.
    private func questionsPanel(screenHeight: CGFloat) -> some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                HStack {
                    Text("题目").font(.headline)
                    // The question-number circles live in the header row
                    // itself (between the title and the answered count) so
                    // the panel keeps one more row of room for questions.
                    questionNumberBar
                        .frame(maxWidth: .infinity)
                    Text("\(answeredCount)/\(exam.questionCount) 已答")
                        .font(.caption).foregroundColor(.secondary)
                    Button { showQuestions = false } label: {
                        Image(systemName: "xmark.circle.fill").foregroundColor(.secondary)
                    }
                }
                .padding(.horizontal).padding(.top, 6)
                .padding(.bottom, 8)
            }
            .contentShape(Rectangle())
            .gesture(panelResizeGesture(screenHeight: screenHeight))
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    ForEach(exam.flattenedGroups) { group in
                        GroupQuestionsView(group: group, exam: exam, answers: $answers,
                                           isReview: isReview || viewingRecord != nil || didSubmit, reviewRecord: viewingRecord ?? reviewRecord,
                                           activeBlankKey: $activeBlankKey, focusedField: $focusedField,
                                           onWordSelected: { word in lookupRequest = LookupRequest(word: word) })
                            .id("group-\(group.id)")
                    }
                }
                .padding()
                // The panel reaches the very bottom edge of the screen, so
                // the last row needs room to scroll fully into view above
                // the home-indicator strip: without this bottom padding
                // the last row (e.g. the 点此选择 under Paragraph A) sits
                // half below the visible area and is covered by the
                // panel's bottom edge.
                .padding(.bottom, 40)
            }
        }
        .frame(height: screenHeight * panelHeightFraction)
        .background(Color(.systemBackground))
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 16, topTrailingRadius: 16))
        .shadow(radius: 12)
    }

    /// Only the panel header drag resizes the panel. The drag is measured
    /// as a translation from where the finger started, in the stable
    /// reader coordinate space, so the panel follows the finger without
    /// jumping as it grows. It stays wherever the drag ends (free
    /// positioning between 45% and 95% of the screen height); dragging
    /// it below 45% and releasing closes the panel. Scrolling the
    /// questions inside never resizes it.
    private func panelResizeGesture(screenHeight: CGFloat) -> some Gesture {
        DragGesture(coordinateSpace: .named("readerSpace"))
            .onChanged { value in
                // Dragging up (negative translation) grows the panel.
                let delta = -value.translation.height / screenHeight
                panelHeightFraction = min(maxPanelFraction, max(0, dragBaseFraction + delta))
            }
            .onEnded { _ in
                if panelHeightFraction < minPanelFraction {
                    showQuestions = false
                } else {
                    dragBaseFraction = panelHeightFraction
                }
            }
    }

    /// The question-number circles, shown inline in the panel header row
    /// (title | numbers | answered count | close). Horizontal scrolling
    /// lets the row hold all the numbers without taking a row of its own.
    /// Before submitting they only show the state (blue = answered) and
    /// cannot be tapped; after submitting (this attempt, a viewed record,
    /// or review mode) they jump to the question in the passage — without
    /// closing the panel, so the reader can keep jumping between
    /// questions while reviewing.
    private var questionNumberBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(exam.questionOrder, id: \.self) { qid in
                    Button(exam.displayNumber(for: qid)) {
                        jumpQuestionId = qid
                    }
                    .disabled(!(isReview || didSubmit || viewingRecord != nil))
                    .frame(width: 34, height: 34)
                    .background(isAnswered(qid) ? Color.blue : Color.secondary.opacity(0.15))
                    .foregroundColor(isAnswered(qid) ? .white : .primary)
                    .cornerRadius(17)
                    .font(.caption).fontWeight(.medium)
                }
            }
        }
    }

    private var scoreOverlay: some View {
        ScoreView(exam: exam, results: scoreResults, answers: answers,
                  onLocate: { result in
                      showScore = false
                      jumpQuestionId = result.questionId
                      showQuestions = false
                  },
                  onDone: { dismiss() })
            .background(Color(.systemBackground))
    }

    // MARK: - Logic

    private var answeredCount: Int {
        exam.questionOrder.filter { isAnswered($0) }.count
    }

    private func isAnswered(_ qid: String) -> Bool {
        guard let values = answers[qid] else { return false }
        return values.contains { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    private func onAppear() {
        loadWordHighlights()
        if let record = reviewRecord {
            answers = record.answers
        } else if let session = suiteSession, let saved = session.answersByExam[exam.examId] {
            answers = saved
        }
        // Single reading: the library already asked (before opening)
        // whether to continue, redo or view the record, and passed the
        // choice in the open mode — apply it once here, so re-appearing
        // (e.g. after the dictionary sheet closes) does not re-apply it.
        if !openModeApplied {
            openModeApplied = true
            if case .single(let openMode, _) = context {
                switch openMode {
                case .fresh:
                    break
                case .resumeDraft(let draft):
                    answers = draft.answers
                    elapsedSeconds = draft.elapsedSeconds
                case .viewRecord(let record):
                    // Show the last record directly (answers + score).
                    // The top-right button is 重做 for a fresh attempt.
                    viewingRecord = record
                    answers = record.answers
                    scoreResults = record.results
                    elapsedSeconds = record.elapsedSeconds
                    showScore = true
                }
            }
        }
    }

    /// Start this reading over from scratch: clear the viewed record,
    /// the answers and the timer, and hide the score, so it becomes a
    /// fresh attempt (the top-right button turns back into 提交).
    private func redo() {
        viewingRecord = nil
        answers = [:]
        elapsedSeconds = 0
        scoreResults = []
        showScore = false
        didSubmit = false
        timerExpiredHandled = false
    }

    /// Save the unfinished work when the reader leaves without
    /// submitting, so it can be resumed later. Single readings save
    /// their answers and time; suites save the whole session (which
    /// passage, the answers per passage, the submitted results and the
    /// time spent). A submitted single reading and a finished suite
    /// are already finished records, so nothing is saved for them.
    /// And nothing is saved at all when no question was answered:
    /// merely opening an exam and reading it must not leave a draft
    /// behind, or the library would prompt "继续上次的练习？" next
    /// time for work that never started.
    private func saveDraftIfNeeded() {
        guard !isReview, !didSubmit, viewingRecord == nil else { return }
        switch context {
        case .single(_, _):
            guard !answers.isEmpty else { return }
            recordStore.saveSingleDraft(SingleDraft(
                examId: exam.examId, answers: answers,
                elapsedSeconds: elapsedSeconds, date: Date()))
        case .suite(let session, _, _):
            guard !session.isComplete else { return }
            session.answersByExam[exam.examId] = answers
            // Only when somebody answered something in this session
            // (any passage): an untouched suite leaves no draft.
            guard session.answersByExam.values.contains(where: { !$0.isEmpty }) else { return }
            recordStore.saveSuiteDraft(SuiteDraft(
                sessionId: session.id,
                examIds: session.exams.map { $0.examId },
                currentIndex: session.currentIndex,
                answersByExam: session.answersByExam,
                resultsByExam: session.resultsByExam,
                elapsedSeconds: session.elapsedSeconds,
                date: Date()))
        case .review:
            break
        }
    }

    private func togglePause() {
        if let session = suiteSession { session.togglePause(); isPaused = session.isPaused }
        else { isPaused.toggle() }
    }

    private func tick() {
        guard !isReview, !showScore, viewingRecord == nil, !didSubmit else { return }
        if let session = suiteSession {
            // The suite's paging TabView keeps all three readers alive,
            // so all three tickers run — but only the passage on screen
            // may auto-submit when the shared countdown expires.
            guard exam.examId == session.exams[session.currentIndex].examId else { return }
            if session.remainingSeconds <= 0 && !timerExpiredHandled {
                timerExpiredHandled = true
                submit()
            }
            return
        }
        // Single mode counts UP from 00:00 with no limit; the display
        // just turns red after 20 minutes (see timerIsLow).
        if isPaused { return }
        elapsedSeconds += 1
    }

    private func submit() {
        let results = Scorer.score(exam: exam, answers: answers)
        let elapsed = suiteSession.map { $0.elapsedSeconds } ?? elapsedSeconds
        didSubmit = true
        // The questions sheet closes so the score (or the next passage
        // in a suite) is visible.
        showQuestions = false
        switch context {
        case .single(_, let onSubmit):
            // Submitted: the unfinished draft for this exam is done.
            recordStore.clearSingleDraft(examId: exam.examId)
            scoreResults = results
            showScore = true
            onSubmit(results, answers, elapsed)
        case .suite(let session, let onAdvance, _):
            session.resultsByExam[exam.examId] = results
            session.answersByExam[exam.examId] = answers
            session.elapsedByExam[exam.examId] = elapsed
            onAdvance()
        case .review:
            break
        }
    }

    private func jumpToQuestion(proxy: ScrollViewProxy? = nil) {
        guard let qid = jumpQuestionId else { return }
        // Heading items carry their paragraph letter; other questions map
        // proportionally across the passage (best available locator).
        var paraId: String?
        if let item = exam.flattenedGroups.flatMap({ $0.items }).first(where: { $0.questionId == qid }),
           let letter = item.paragraph {
            paraId = letter
        } else if let idx = exam.questionOrder.firstIndex(of: qid) {
            let n = exam.passage.paragraphs.count
            if n > 0 {
                let p = exam.passage.paragraphs[min(n - 1, idx * n / max(exam.questionOrder.count, 1))]
                paraId = p.letter ?? "p\(min(n - 1, idx * n / max(exam.questionOrder.count, 1)))"
            }
        }
        if let paraId = paraId {
            highlightParagraph = paraId
            if let proxy = proxy {
                withAnimation { proxy.scrollTo("para-\(paraId)", anchor: .top) }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                if highlightParagraph == paraId { highlightParagraph = nil }
            }
        }
        jumpQuestionId = nil
    }
}

// MARK: - One group of questions

struct GroupQuestionsView: View {
    let group: QuestionGroup
    let exam: Exam
    @Binding var answers: [String: [String]]
    let isReview: Bool
    let reviewRecord: PracticeRecord?
    @Binding var activeBlankKey: String?
    @FocusState.Binding var focusedField: String?
    var onWordSelected: ((String) -> Void)? = nil

    @State private var selectedAssignId: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let heading = group.heading {
                SelectableTextView(text: heading, font: .preferredFont(forTextStyle: .headline), onWordSelected: onWordSelected)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !group.instruction.isEmpty {
                SelectableTextView(text: group.instruction, font: .preferredFont(forTextStyle: .subheadline), textColor: .secondaryLabel, onWordSelected: onWordSelected)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let limit = group.wordLimit {
                Text(limit.hint).font(.caption).foregroundColor(.orange)
                    .padding(6).background(Color.orange.opacity(0.12)).cornerRadius(6)
            }
            if group.type == "multiple-choice-choose-2-3" {
                mc2View
            } else {
                switch group.type {
                case "true-false-not-given", "yes-no-not-given": tfngView
                case "multiple-choice-single": mcSingleView
                case "heading-matching", "matching-features", "matching-information",
                     "matching-sentence-endings", "classification": assignView
                case "summary-completion", "note-completion", "sentence-completion",
                     "table-completion", "flow-chart": completionView
                case "diagram-labelling": diagramView
                case "short-answer": shortAnswerView
                default: Text("未支持的题型：\(group.type)").foregroundColor(.red)
                }
            }
            if isReview {
                reviewExplanations
            }
        }
        .padding(12)
        .background(Color.secondary.opacity(0.06))
        .cornerRadius(12)
    }

    // MARK: TFNG / YNNG — 3-way segmented choice

    private var tfngView: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(group.items) { item in
                VStack(alignment: .leading, spacing: 6) {
                    SelectableTextView(text: "\(item.displayNumber). \(item.statement ?? "")", font: .preferredFont(forTextStyle: .body), onWordSelected: onWordSelected)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Picker("", selection: binding(for: item.questionId)) {
                        ForEach(choiceOptions, id: \.self) { option in
                            Text(option).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                    .disabled(isReview)
                    reviewAnswerLine(for: item)
                }
            }
        }
    }

    private var choiceOptions: [String] {
        group.choiceSet == "YNNG" ? ["YES", "NO", "NOT GIVEN"] : ["TRUE", "FALSE", "NOT GIVEN"]
    }

    // MARK: Multiple choice single

    private var mcSingleView: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(group.items) { item in
                VStack(alignment: .leading, spacing: 6) {
                    SelectableTextView(text: "\(item.displayNumber). \(item.stem ?? "")", font: .preferredFont(forTextStyle: .body), onWordSelected: onWordSelected)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    ForEach(item.options ?? []) { option in
                        // The row is a plain HStack with a tap gesture,
                        // NOT a Button: a Button wrapping the text view
                        // swallowed the text view's long-press, so the
                        // dictionary popup never appeared at all (v5–v12).
                        // Tap anywhere in the row (radio, text, empty
                        // space) selects the option; long-press a word in
                        // the text for the dictionary. A long-press is not
                        // a tap, so it does not also select the option.
                        HStack(alignment: .top) {
                            Image(systemName: answers[item.questionId]?.first == option.id ? "largecircle.fill.circle" : "circle")
                                .foregroundColor(.blue)
                                .frame(width: 28, height: 28)
                            SelectableTextView(text: option.displayText, font: .preferredFont(forTextStyle: .body), onWordSelected: onWordSelected)
                            Spacer()
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if !isReview {
                                answers[item.questionId] = [option.id]
                                lightHaptic()
                            }
                        }
                    }
                    reviewAnswerLine(for: item)
                }
            }
        }
    }

    // MARK: MC2 — shared checkbox set

    private var mc2View: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let stem = group.stem {
                SelectableTextView(text: stem, font: .preferredFont(forTextStyle: .body), onWordSelected: onWordSelected)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let howMany = group.howMany {
                Text("请选择 \(howMany) 个选项（选多于 \(howMany) 个则本组计 0 分）")
                    .font(.caption).foregroundColor(selectedCount > howMany ? .red : .secondary)
            }
            ForEach(group.options ?? []) { option in
                // Plain HStack with a tap gesture, NOT a Button (see the
                // MC-single row: a Button wrapping the text view swallowed
                // the text view's long-press, so the dictionary never
                // appeared). Tap anywhere toggles the option; long-press a
                // word in the text for the dictionary.
                HStack(alignment: .top) {
                    Image(systemName: currentSelections.contains(option.id) ? "checkmark.square.fill" : "square")
                        .foregroundColor(.blue)
                        .frame(width: 28, height: 28)
                    SelectableTextView(text: option.displayText, font: .preferredFont(forTextStyle: .body), onWordSelected: onWordSelected)
                    Spacer()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture {
                    if !isReview { toggleMC2(option.id) }
                }
            }
            if group.isCompressedMC2(in: exam) {
                Text("本题共 \(group.howMany ?? 0) 分，按选对的选项数给分。").font(.caption).foregroundColor(.secondary)
            }
            if isReview {
                ForEach(group.items) { item in reviewAnswerLine(for: item) }
            }
        }
    }

    private var currentSelections: Set<String> {
        Set(group.items.compactMap { answers[$0.questionId]?.first }.flatMap { Scorer.splitAnswerTokens($0) })
    }
    private var selectedCount: Int { currentSelections.count }

    private func toggleMC2(_ id: String) {
        var set = currentSelections
        if set.contains(id) { set.remove(id) } else { set.insert(id) }
        let sorted = set.sorted()
        for item in group.items { answers[item.questionId] = [sorted.joined(separator: ", ")] }
        lightHaptic()
    }

    private func toggleAssign(_ id: String) {
        selectedAssignId = (selectedAssignId == id) ? nil : id
    }

    // MARK: Assign picker (heading / matching / classification / endings)

    private var assignView: some View {
        VStack(alignment: .leading, spacing: 10) {
            if group.type == "heading-matching" {
                Text("点一点段落，再从标题列表中选择（标题为小写罗马数字 i–x）。")
                    .font(.caption).foregroundColor(.secondary)
            }
            ForEach(group.items) { item in
                VStack(alignment: .leading, spacing: 6) {
                    // Plain HStack with a tap gesture, NOT a Button (see
                    // the MC-single row: a Button wrapping the text view
                    // swallowed the text view's long-press, so the
                    // dictionary never appeared). Tap anywhere in the row
                    // — the number, the text, the empty space, or the
                    // chevron — opens the picker; long-press a word in the
                    // stem for the dictionary. .contentShape(Rectangle())
                    // is what makes the blank middle (the Spacer) tappable
                    // at all: without it only the visible subviews respond,
                    // so the empty stretch between the text and the chevron
                    // was dead.
                    HStack(alignment: .top) {
                        Text("\(item.displayNumber).").fontWeight(.semibold)
                        VStack(alignment: .leading, spacing: 2) {
                            if group.type == "heading-matching" {
                                Text("Paragraph \(item.paragraph ?? "?")").font(.body)
                            } else {
                                SelectableTextView(text: item.stem ?? "", font: .preferredFont(forTextStyle: .body), onWordSelected: onWordSelected)
                            }
                            if let chosen = answers[item.questionId]?.first, !chosen.isEmpty,
                               let option = group.options?.first(where: { $0.id == chosen }) {
                                Text("已选：\(option.displayText)").font(.subheadline).foregroundColor(.blue)
                            } else {
                                Text("点此选择").font(.subheadline).foregroundColor(.secondary)
                            }
                        }
                        Spacer()
                        Image(systemName: "chevron.down").foregroundColor(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if !isReview { toggleAssign(item.questionId) }
                    }
                    if selectedAssignId == item.questionId {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(group.options ?? []) { option in
                                Button { answers[item.questionId] = [option.id]; selectedAssignId = nil; lightHaptic() } label: {
                                    Text(option.displayText).font(.body)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(8)
                                        .background(Color.blue.opacity(0.08)).cornerRadius(8)
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                    reviewAnswerLine(for: item)
                }
            }
        }
    }

    // MARK: Completion (text / table / flow-chart), incl. word bank

    private var completionView: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let options = group.options, !options.isEmpty {
                Text("词库：点一点单词填入当前空格，也可直接输入。").font(.caption).foregroundColor(.secondary)
                FlowLayout(spacing: 8) {
                    ForEach(options) { option in
                        Button(option.displayText) { fillActiveBlank(with: option.id) }
                            .buttonStyle(.bordered).controlSize(.small).disabled(isReview)
                    }
                }
            }
            if let content = group.content {
                contentView(content)
            } else if group.items.first?.stem != nil {
                // Phrase-bank summary: items carry stems, no content.
                ForEach(group.items) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(item.displayNumber). \(item.stem ?? "")").font(.body)
                        blankField(questionId: item.questionId, blankIndex: 0, displayNumber: item.displayNumber)
                        reviewAnswerLine(for: item)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func contentView(_ content: GroupContent) -> some View {
        switch content {
        case .text(let blocks):
            VStack(alignment: .leading, spacing: 10) {
                ForEach(blocks) { block in blockView(block) }
            }
        case .table(let headers, let rows):
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    ForEach(headers, id: \.self) { header in
                        Text(header).font(.caption).fontWeight(.semibold)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }.padding(6).background(Color.secondary.opacity(0.12))
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    HStack(alignment: .top) {
                        ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                            cellSegmentsView(cell.segments)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(6)
                    Divider()
                }
            }
            .border(Color.secondary.opacity(0.3))
        case .flowChart(let title, let steps):
            VStack(alignment: .leading, spacing: 10) {
                if let title = title { Text(title).font(.headline) }
                ForEach(steps) { step in
                    VStack(alignment: .leading, spacing: 6) {
                        if let heading = step.heading { Text(heading).font(.subheadline).fontWeight(.semibold) }
                        ForEach(step.blocks) { block in blockView(block) }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.blue.opacity(0.06))
                    .cornerRadius(10)
                }
            }
        }
    }

    private func blockView(_ block: ContentBlock) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let heading = block.heading {
                Text(heading).font(.subheadline).fontWeight(.semibold)
            }
            segmentsView(block.segments)
            if block.segments.contains(where: { $0.isBlank }) {
                ForEach(block.segments.compactMap { $0.questionId }, id: \.self) { qid in
                    if let item = group.items.first(where: { $0.questionId == qid }) {
                        reviewAnswerLine(for: item)
                    }
                }
            }
        }
    }

    private func segmentsView(_ segments: [ContentSegment]) -> some View {
        FlowLayout(spacing: 6) {
            ForEach(Array(segments.enumerated()), id: \.offset) { offset, segment in
                switch segment {
                case .text(let text): SelectableTextView(text: text, font: .preferredFont(forTextStyle: .body), onWordSelected: onWordSelected)
                case .blank(let qid, let display):
                    blankField(questionId: qid, blankIndex: segments[..<offset].filter { $0.questionId == qid }.count, displayNumber: display)
                }
            }
        }
    }

    private func cellSegmentsView(_ segments: [ContentSegment]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(segments.enumerated()), id: \.offset) { offset, segment in
                switch segment {
                case .text(let text): SelectableTextView(text: text, font: .preferredFont(forTextStyle: .caption1), onWordSelected: onWordSelected)
                case .blank(let qid, let display):
                    blankField(questionId: qid, blankIndex: segments[..<offset].filter { $0.questionId == qid }.count, displayNumber: display)
                }
            }
        }
    }

    private func blankField(questionId: String, blankIndex: Int, displayNumber: String) -> some View {
        let key = "\(questionId)#\(blankIndex)"
        let placeholder = group.wordLimit.map { "≤\($0.maxWords)词\($0.allowsNumber ? "或数字" : "")" } ?? "填空"
        return TextField("Q\(displayNumber) · \(placeholder)", text: blankBinding(questionId: questionId, index: blankIndex))
            .textFieldStyle(.roundedBorder)
            .frame(minWidth: 110)
            .focused($focusedField, equals: key)
            .disabled(isReview)
            .onTapGesture { activeBlankKey = key }
            .onChange(of: focusedField) { newValue in if newValue == key { activeBlankKey = key } }
    }

    private func blankBinding(questionId: String, index: Int) -> Binding<String> {
        Binding(
            get: {
                let values = answers[questionId] ?? []
                return index < values.count ? values[index] : ""
            },
            set: { newValue in
                var values = answers[questionId] ?? []
                while values.count <= index { values.append("") }
                values[index] = newValue
                answers[questionId] = values
            })
    }

    private func fillActiveBlank(with value: String) {
        guard let key = activeBlankKey else { return }
        let parts = key.split(separator: "#")
        guard parts.count == 2, let index = Int(parts[1]) else { return }
        let qid = String(parts[0])
        var values = answers[qid] ?? []
        while values.count <= index { values.append("") }
        values[index] = value
        answers[qid] = values
        lightHaptic()
    }

    // MARK: Diagram labelling

    private var diagramView: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let image = group.image {
                if let uiImage = UIImage(named: image.file) {
                    Image(uiImage: uiImage).resizable().scaledToFit().cornerRadius(8)
                    if !image.alt.isEmpty { Text(image.alt).font(.caption).foregroundColor(.secondary) }
                } else {
                    Text("图片未找到：\(image.file)").foregroundColor(.red).font(.caption)
                }
            }
            ForEach(group.items) { item in
                HStack {
                    Text("\(item.displayNumber).（图上 \(item.label ?? item.displayNumber)）").font(.body)
                    blankField(questionId: item.questionId, blankIndex: 0, displayNumber: item.displayNumber)
                }
                reviewAnswerLine(for: item)
            }
        }
    }

    // MARK: Short answer

    private var shortAnswerView: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(group.items) { item in
                VStack(alignment: .leading, spacing: 6) {
                    SelectableTextView(text: "\(item.displayNumber). \(item.stem ?? "")", font: .preferredFont(forTextStyle: .body), onWordSelected: onWordSelected)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    blankField(questionId: item.questionId, blankIndex: 0, displayNumber: item.displayNumber)
                    reviewAnswerLine(for: item)
                }
            }
        }
    }

    // MARK: Review helpers

    private func binding(for questionId: String) -> Binding<String> {
        Binding(
            get: { answers[questionId]?.first ?? "" },
            set: {
                answers[questionId] = [$0]
                lightHaptic()
            })
    }

    @ViewBuilder
    private func reviewAnswerLine(for item: QuestionItem) -> some View {
        if isReview, let record = reviewRecord,
           let result = record.results.first(where: { $0.questionId == item.questionId }) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Image(systemName: result.isCorrect ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundColor(result.isCorrect ? .green : .red)
                    Text("你的答案：\(result.userAnswer.isEmpty ? "（未作答）" : result.userAnswer)")
                    Text("正确答案：\(result.correctAnswer)").foregroundColor(.secondary)
                }
                .font(.caption)
                if let explanation = exam.explanation(for: item.questionId) {
                    Text(explanation).font(.caption).foregroundColor(.secondary)
                        .padding(6).background(Color.secondary.opacity(0.07)).cornerRadius(6)
                }
            }
        }
    }

    private var reviewExplanations: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(exam.explanations.sections.filter { section in
                section.items.contains { group.items.map { $0.questionId }.contains($0.questionId) }
            }) { section in
                if let text = section.text {
                    Text(section.sectionTitle).font(.subheadline).fontWeight(.semibold)
                    Text(text).font(.caption).foregroundColor(.secondary)
                }
            }
            if !exam.explanations.passageNotes.isEmpty {
                DisclosureGroup("段落中文讲解") {
                    ForEach(exam.explanations.passageNotes) { note in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(note.label).font(.caption).fontWeight(.semibold)
                            Text(note.text).font(.caption).foregroundColor(.secondary)
                        }.padding(.vertical, 2)
                    }
                }
                .font(.subheadline)
            }
        }
    }
}
