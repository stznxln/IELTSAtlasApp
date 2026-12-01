// SuiteView.swift — 套题 mode: one random unpractised exam per category
// P1 -> P2 -> P3 (fallback to the full pool when a category is fully
// practised), or three hand-picked exams. Three sequential reader sessions
// share one 3,600 s countdown and one combined score screen at the end.
import SwiftUI

struct SuiteView: View {
    @EnvironmentObject private var dataStore: DataStore
    @EnvironmentObject private var recordStore: RecordStore

    @State private var session: SuiteSession?
    @State private var showPicker = false
    @State private var picked: [String: Exam] = [:]  // category -> exam
    @State private var combinedResults: [(exam: Exam, results: [QuestionResult])] = []
    @State private var showCombinedScore = false
    /// A finished suite record tapped for its score breakdown.
    @State private var scoreRecord: PracticeRecord?

    var body: some View {
        NavigationStack {
            // A top-level List (not a List nested in a VStack): the
            // suite records' swipe-to-delete only works reliably when
            // the List is the root view, the way the history tab is.
            // A List nested inside the VStack did not reveal the delete
            // button on swipe. The top controls live in the first
            // section; the records (unfinished drafts + finished) in
            // the second, both swipeable.
            List {
                Section {
                    Text("按 P1 → P2 → P3 各抽一篇，共 60 分钟，计时三篇共享。结束时合并计分。")
                        .font(.subheadline).foregroundColor(.secondary)
                    Button("随机抽一套（优先未练过）") { startRandomSuite() }
                        .buttonStyle(.borderedProminent)
                    Button("自选三篇") { showPicker = true }
                        .buttonStyle(.bordered)
                    if let session = session {
                        Text("进行中：第 \(session.currentIndex + 1)/3 篇")
                            .font(.subheadline).foregroundColor(.secondary)
                    }
                }
                Section("套题记录") {
                    let drafts = recordStore.sortedSuiteDrafts
                    let finished = recordStore.suiteRecords
                    if drafts.isEmpty && finished.isEmpty {
                        Text("还没有套题记录。做完一套或中途返回后，这里会出现记录。")
                            .font(.subheadline).foregroundColor(.secondary)
                    }
                    ForEach(drafts) { draft in
                        Button { resumeDraft(draft) } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(draft.date, style: .date) 套题练习")
                                        .font(.body)
                                    Text("未完成 · 第 \(draft.currentIndex + 1)/\(draft.examIds.count) 篇 · 用时 \(draft.elapsedSeconds / 60) 分 \(draft.elapsedSeconds % 60) 秒")
                                        .font(.caption).foregroundColor(.secondary)
                                }
                                Spacer()
                                Text("继续").font(.subheadline).fontWeight(.semibold)
                                    .foregroundColor(.blue)
                            }
                        }
                        // Same press feedback as the library rows: a plain
                        // button shows no feedback at all.
                        .buttonStyle(RowPressButtonStyle())
                        // Swipe left to discard an unfinished suite.
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) {
                                recordStore.deleteSuiteDraft(sessionId: draft.sessionId)
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                    ForEach(finished) { record in
                        Button { scoreRecord = record } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(record.examTitle).font(.body)
                                    Text("\(record.date, style: .date) · 已完成 · 用时 \(record.elapsedSeconds / 60) 分 \(record.elapsedSeconds % 60) 秒")
                                        .font(.caption).foregroundColor(.secondary)
                                }
                                Spacer()
                                Text(record.scoreText).fontWeight(.semibold)
                            }
                        }
                        .buttonStyle(RowPressButtonStyle())
                        // Swipe left to delete a finished suite record.
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) {
                                recordStore.deleteRecord(id: record.id)
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                }
            }
            // The title lives in the navigation bar (inline), like the
            // other three tabs — not as a large title in the content.
            // The old large in-content title sat at a different height
            // from the other tabs' bars.
            .navigationTitle("套题练习")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(isPresented: Binding(
                get: { session != nil && !showCombinedScore },
                set: { if !$0 { session = nil } }
            )) {
                // One destination for the whole suite: a paging TabView
                // of the three passages (see SuiteReaderView). Swiping
                // turns the page; the TabView is bound to the session's
                // current index, so the toolbar buttons and the submit
                // advance move it the same way.
                if let session = session {
                    SuiteReaderView(session: session, onAdvance: advance, onSwitch: goToPassage)
                }
            }
            .sheet(isPresented: $showPicker) {
                SuitePickerView(picked: $picked, onConfirm: { exams in
                    session = SuiteSession(exams: exams)
                    showPicker = false
                })
            }
            .sheet(isPresented: $showCombinedScore) {
                CombinedScoreView(entries: combinedResults, sessionId: session?.id ?? "") {
                    showCombinedScore = false
                    session = nil
                    combinedResults = []
                }
            }
            .sheet(item: $scoreRecord) { record in
                CombinedScoreView(entries: entries(for: record), sessionId: record.suiteSessionId ?? "") {
                    scoreRecord = nil
                }
            }
        }
    }

    private func startRandomSuite() {
        let exams = dataStore.randomSuitePick(practisedIds: recordStore.practisedExamIds)
        guard exams.count == 3 else { return }
        session = SuiteSession(exams: exams)
        combinedResults = []
    }

    /// Switch to another passage of the suite. Only the session's
    /// current index changes — the suite reader's paging TabView is
    /// bound to it, so it animates to the new passage on its own.
    /// (Earlier versions also mirrored the index in this screen's own
    /// @State, because the session is an ObservableObject held in
    /// @State and this screen did not re-render when its @Published
    /// index changed; the TabView observes the session directly, so
    /// that mirror is no longer needed.)
    private func goToPassage(_ index: Int) {
        guard let session = session,
              index >= 0, index < session.exams.count,
              index != session.currentIndex else { return }
        withAnimation(.easeInOut(duration: 0.3)) {
            session.currentIndex = index
        }
    }

    private func advance() {
        guard let session = session else { return }
        // Move to the next passage that has not been submitted yet
        // (searching forward from the current one, then wrapping around),
        // so passages can be done in any order and re-submitted.
        let n = session.exams.count
        var next: Int?
        for step in 1...n {
            let idx = (session.currentIndex + step) % n
            if session.resultsByExam[session.exams[idx].examId] == nil {
                next = idx
                break
            }
        }
        if let next = next {
            // Forward to the next unsubmitted passage, sliding like a page.
            withAnimation(.easeInOut(duration: 0.3)) {
                session.currentIndex = next
            }
        } else {
            // All three done: build the combined record (plain sums, no weighting).
            session.isComplete = true
            recordStore.clearSuiteDraft(sessionId: session.id)
            combinedResults = session.exams.compactMap { exam in
                session.resultsByExam[exam.examId].map { (exam, $0) }
            }
            let totalCorrect = combinedResults.flatMap { $0.results }.reduce(0) { $0 + $1.partialCorrect }
            let total = combinedResults.flatMap { $0.results }.reduce(0) { $0 + $1.weight }
            var allResults: [QuestionResult] = []
            var allAnswers: [String: [String]] = [:]
            for entry in combinedResults {
                allResults.append(contentsOf: entry.results)
                for (qid, values) in session.answersByExam[entry.exam.examId] ?? [:] {
                    allAnswers["\(entry.exam.examId)::\(qid)"] = values
                }
            }
            let record = PracticeRecord(
                id: session.id,
                examId: "suite-" + session.id,
                examTitle: "\(DateFormatter.suiteTitle.string(from: Date()))套题练习",
                category: "套题",
                date: Date(), mode: "suite", suiteSessionId: session.id,
                correct: totalCorrect, total: total,
                elapsedSeconds: session.elapsedSeconds,
                results: allResults, answers: allAnswers)
            recordStore.add(record)
            showCombinedScore = true
        }
    }

    /// Resume an unfinished suite: rebuild the session (same three exams,
    /// same place, same answers and results, countdown where it left off)
    /// and open the reader at the saved passage.
    private func resumeDraft(_ draft: SuiteDraft) {
        let exams = draft.examIds.compactMap { dataStore.exam(id: $0) }
        guard exams.count == draft.examIds.count else { return }
        combinedResults = []
        showCombinedScore = false
        session = SuiteSession(draft: draft, exams: exams)
    }

    /// Per-exam results for a finished suite record, rebuilt from the
    /// record (its answers are keyed "examId::questionId").
    private func entries(for record: PracticeRecord) -> [(exam: Exam, results: [QuestionResult])] {
        let examIds = Set(record.answers.keys.compactMap { $0.split(separator: "::").first.map(String.init) })
        return examIds.compactMap { id in
            guard let exam = dataStore.exam(id: id) else { return nil }
            let qids = Set(exam.questionOrder)
            return (exam, record.results.filter { qids.contains($0.questionId) })
        }.sorted { $0.exam.category < $1.exam.category }
    }

}

extension DateFormatter {
    static let suiteTitle: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
}

// MARK: - Suite reader (paging TabView)

/// The suite reader: a paging TabView of the three passages. Swiping
/// left/right turns the page with the system's own paging — the pages
/// follow the finger, the motion is smooth, and the system navigation
/// bar stays put. This replaces the hand-rolled drag + navigation
/// destination swap (v18–v26), which fought the passage ScrollView
/// for the gesture, rebuilt the whole reader on every switch, and
/// stayed janky through three iterations. The TabView's selection is
/// bound to the session's current index, so the toolbar prev/next
/// buttons and the submit advance move it the same way a swipe does.
/// The session is observed here (@ObservedObject), so changing its
/// @Published current index re-renders this view and pages the TabView.
struct SuiteReaderView: View {
    @ObservedObject var session: SuiteSession
    let onAdvance: () -> Void
    let onSwitch: (Int) -> Void
    /// Ticker so the countdown in the toolbar updates every second:
    /// remainingSeconds is computed from the clock, not a @Published
    /// value, so nothing else re-renders the bar once a second.
    /// `tick` is only a render trigger; the text reads the session.
    @State private var ticker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    @State private var tick = 0

    private var timerText: String {
        let s = session.remainingSeconds
        return String(format: "%02d:%02d", s / 60, s % 60)
    }
    private var timerIsLow: Bool { session.remainingSeconds <= 300 }
    /// Whether the passage on screen is already submitted (its results
    /// are in the session): the toolbar shows 重做 for it, 提交 for a
    /// fresh one. resultsByExam is @Published so this updates.
    private var isCurrentSubmitted: Bool {
        session.resultsByExam[session.exams[session.currentIndex].examId] != nil
    }

    var body: some View {
        TabView(selection: Binding(
            get: { session.currentIndex },
            set: { session.currentIndex = $0 }
        )) {
            ForEach(0..<session.exams.count, id: \.self) { index in
                ReaderView(exam: session.exams[index],
                           context: .suite(session: session, onAdvance: onAdvance, onSwitch: onSwitch))
                    .tag(index)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        // Guard the system's own pop gestures: on the first passage
        // they stay on, so a left-to-right swipe pops back to the
        // library; on later passages they are off, so the same drag
        // pages to the previous passage instead of popping.
        .background(PopGestureGuard(enabled: session.currentIndex == 0))
        // The suite toolbar lives HERE, on the paging container, not
        // on each page. A per-page toolbar duplicates during TabView
        // page turns and overflows the bar with a "..." menu beside
        // 提交. This one bar never changes when the page turns, so
        // there is no transition to overflow. Its buttons reach the
        // visible page through the session's toolbarRequest (the page
        // consumes it); the timer is session-level already.
        .toolbar {
            ToolbarItem(placement: .principal) {
                // No chevron switch buttons: swiping turns the page,
                // and the buttons crowded the bar.
                Text("第 \(session.currentIndex + 1)/\(session.exams.count) 篇")
                    .font(.headline)
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                HStack(spacing: 12) {
                    Button { session.toolbarRequest = .showQuestions } label: {
                        Image(systemName: "list.bullet")
                    }
                    Button(timerText) { session.togglePause() }
                        .font(.system(.body, design: .monospaced))
                        .foregroundColor(timerIsLow ? .red : (session.isPaused ? .gray : .primary))
                    if isCurrentSubmitted {
                        Button("重做") { session.toolbarRequest = .redo }
                            .fontWeight(.semibold)
                    } else {
                        Button("提交") { session.toolbarRequest = .submit }
                            .fontWeight(.semibold)
                    }
                }
                .fixedSize()
            }
        }
        .onReceive(ticker) { _ in tick += 1 }
    }
}

/// A zero-size probe that reaches the hosting UINavigationController so
/// the suite reader can switch the system's own pop gestures on and off.
/// There is no SwiftUI API for them; the only way to touch them is
/// this UIKit bridge. On iOS 26+ the controller has TWO pop recognizers:
/// the old edge-only `interactivePopGestureRecognizer` and the new
/// `interactiveContentPopGestureRecognizer` (swipe back from anywhere
/// in the content, finger-following, cancelable). Both are enabled here
/// or both disabled together. Every access to the content recognizer
/// is guarded with `if #available(iOS 26, *)` — it does not exist below
/// iOS 26, and touching it there would crash.
private struct PopGestureGuard: UIViewControllerRepresentable {
    var enabled: Bool

    func makeUIViewController(context: Context) -> GuardViewController {
        GuardViewController()
    }

    func updateUIViewController(_ uiViewController: GuardViewController, context: Context) {
        uiViewController.enabled = enabled
    }

    final class GuardViewController: UIViewController {
        var enabled = true {
            didSet { apply() }
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            apply()
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            // Leaving this screen: hand both gestures back on, so the
            // screen underneath keeps its normal back behaviour.
            setEnabled(true)
        }

        private func apply() {
            setEnabled(enabled)
        }

        private func setEnabled(_ value: Bool) {
            guard let nav = navigationController else { return }
            nav.interactivePopGestureRecognizer?.isEnabled = value
            if #available(iOS 26, *) {
                nav.interactiveContentPopGestureRecognizer?.isEnabled = value
            }
        }
    }
}

// MARK: - Hand-pick three exams

struct SuitePickerView: View {
    @EnvironmentObject private var dataStore: DataStore
    @Binding var picked: [String: Exam]
    let onConfirm: ([Exam]) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(["P1", "P2", "P3"], id: \.self) { category in
                    Section(category) {
                        Picker("选择\(category)", selection: Binding(
                            get: { picked[category]?.examId ?? "" },
                            set: { id in picked[category] = dataStore.exam(id: id) }
                        )) {
                            Text("未选择").tag("")
                            ForEach(dataStore.exams.filter { $0.category == category }) { exam in
                                Text(exam.title).tag(exam.examId)
                            }
                        }
                    }
                }
            }
            .navigationTitle("自选套题")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("开始") {
                        let exams = ["P1", "P2", "P3"].compactMap { picked[$0] }
                        guard exams.count == 3 else { return }
                        onConfirm(exams)
                    }
                    .disabled(["P1", "P2", "P3"].contains { picked[$0] == nil })
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Combined score screen

struct CombinedScoreView: View {
    let entries: [(exam: Exam, results: [QuestionResult])]
    let sessionId: String
    let onDone: () -> Void

    private var totalCorrect: Int { entries.flatMap { $0.results }.reduce(0) { $0 + $1.partialCorrect } }
    private var total: Int { entries.flatMap { $0.results }.reduce(0) { $0 + $1.weight } }

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Text("套题总分").font(.headline)
                Text("\(totalCorrect)/\(total)").font(.system(size: 44, weight: .bold, design: .rounded))
                List(entries, id: \.exam.examId) { entry in
                    let correct = entry.results.reduce(0) { $0 + $1.partialCorrect }
                    let total = entry.results.reduce(0) { $0 + $1.weight }
                    HStack {
                        VStack(alignment: .leading) {
                            Text(entry.exam.title).font(.body)
                            Text(entry.exam.category).font(.caption).foregroundColor(.secondary)
                        }
                        Spacer()
                        Text("\(correct)/\(total)").fontWeight(.semibold)
                    }
                }
                .listStyle(.plain)
                Button("完成") { onDone() }.buttonStyle(.borderedProminent).padding()
            }
            .navigationTitle("套题成绩")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
