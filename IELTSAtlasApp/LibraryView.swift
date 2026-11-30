// LibraryView.swift — native exam list: search + filter chips, done state,
// best score, question-type tags. Tapping an exam opens the reader;
// done exams also offer 精读 (review) from the record.
import SwiftUI

/// A row button that fills the whole row and shows a visible pressed
/// highlight. A plain-styled Button in a List shows no press feedback at
/// all, so a tap felt dead even when it worked. The highlight is a
/// rounded rectangle in the system's fill colour, not a sharp-cornered
/// slab: on iOS 27 the rows are rounded cards (insetGrouped), and a
/// square grey block inside one looks wrong.
struct RowPressButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(configuration.isPressed ? Color.secondary.opacity(0.12) : Color.clear)
            )
    }
}

struct LibraryView: View {
    @EnvironmentObject private var dataStore: DataStore
    @EnvironmentObject private var recordStore: RecordStore

    @State private var query = ""
    @State private var categoryFilter = "全部"
    @State private var frequencyFilter = "全部"
    @State private var questionTypeFilter = "全部"
    @State private var selectedExam: Exam?
    /// How the selected exam should open (set by the pre-open prompt).
    @State private var openMode: SingleOpenMode = .fresh
    @State private var reviewRecord: PracticeRecord?
    /// The exam the user tapped that needs a choice first (unfinished
    /// draft, or already submitted): the prompt asks before the article
    /// opens, instead of opening first and asking inside the reader.
    @State private var openPrompt: SingleOpenPrompt?

    /// A pending open that needs the user to choose first. Identifiable
    /// so it can drive the alert.
    private struct SingleOpenPrompt: Identifiable {
        let id = UUID()
        let exam: Exam
        let draft: SingleDraft?
        let record: PracticeRecord?
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                filterChips
                if !dataStore.isLoaded {
                    Spacer()
                    if let error = dataStore.loadError {
                        Text(error).foregroundColor(.red).padding()
                    } else {
                        ProgressView("正在加载题库…")
                    }
                    Spacer()
                } else {
                    examList
                }
            }
            .navigationTitle("题库")
            // Inline, not large: a large title pushes the search and
            // the filter chips (and the list) far down the screen.
            // All four tabs use inline titles, so their content
            // starts at the same height.
            .navigationBarTitleDisplayMode(.inline)
            // System search, not the hand-built field: the native
            // search bar lives in the navigation bar and matches the
            // iOS 27 look everywhere else in the app. The drawer is
            // always shown: with the default (automatic) placement
            // the field is hidden until the user taps just below the
            // title to reveal it, and when it appears it covers the
            // first filter row （分类）. Always-on keeps it visible and
            // in the bar's own layout, so the chips sit below it.
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索标题或编号")
            .navigationDestination(item: $selectedExam) { exam in
                ReaderView(exam: exam, context: .single(openMode: openMode, onSubmit: { results, answers, elapsed in
                    saveRecord(exam: exam, results: results, answers: answers, elapsed: elapsed)
                }))
                .id(exam.examId)
            }
            // The pre-open prompt: asked in the library, before the
            // article opens. 取消 just dismisses it and opens nothing.
            .alert(openPromptTitle, isPresented: Binding(
                get: { openPrompt != nil },
                set: { if !$0 { openPrompt = nil } }
            ), presenting: openPrompt) { prompt in
                if let draft = prompt.draft {
                    Button("继续") {
                        openMode = .resumeDraft(draft)
                        selectedExam = prompt.exam
                    }
                    Button("重做", role: .destructive) {
                        recordStore.clearSingleDraft(examId: prompt.exam.examId)
                        openMode = .fresh
                        selectedExam = prompt.exam
                    }
                } else if let record = prompt.record {
                    Button("继续查看") {
                        openMode = .viewRecord(record)
                        selectedExam = prompt.exam
                    }
                    Button("重做", role: .destructive) {
                        openMode = .fresh
                        selectedExam = prompt.exam
                    }
                }
                Button("取消", role: .cancel) { }
            } message: { prompt in
                if let draft = prompt.draft {
                    Text("这篇阅读上次做到一半（已作答 \(draft.answers.count) 题，用时 \(draft.elapsedSeconds) 秒），要从上次的地方继续，还是重新开始？")
                } else if let record = prompt.record {
                    Text("上次得分 \(record.scoreText)，要查看上次的记录，还是重新做一遍？")
                }
            }
            .navigationDestination(item: $reviewRecord) { record in
                if let exam = dataStore.exam(id: record.examId) {
                    ReviewView(exam: exam, record: record)
                } else {
                    Text("找不到该篇目的题库数据。").padding()
                }
            }
        }
    }

    /// The pre-open prompt's title, from what the tapped exam has.
    private var openPromptTitle: String {
        if openPrompt?.draft != nil { return "继续上次的练习？" }
        if openPrompt?.record != nil { return "这篇已经做过了" }
        return ""
    }

    /// Tapping an exam: if it was left unfinished, or already submitted,
    /// ask FIRST (before the article opens) whether to continue, redo or
    /// cancel; otherwise open it straight away.
    private func tapExam(_ exam: Exam) {
        lightHaptic()
        if let draft = recordStore.singleDraft(for: exam.examId),
           !draft.answers.isEmpty || draft.elapsedSeconds > 0 {
            openPrompt = SingleOpenPrompt(exam: exam, draft: draft, record: nil)
        } else if let record = recordStore.latestRecord(for: exam.examId) {
            openPrompt = SingleOpenPrompt(exam: exam, draft: nil, record: record)
        } else {
            openMode = .fresh
            selectedExam = exam
        }
    }

    private var filterChips: some View {
        VStack(spacing: 8) {
            chipRow(title: "分类", options: ["全部", "P1", "P2", "P3"], selection: $categoryFilter)
            chipRow(title: "频率", options: ["全部", "高频", "中频", "低频"], selection: $frequencyFilter)
            chipRow(title: "题型", options: [(value: "全部", label: "全部")] + QuestionTypeLabel.allTypes.map { (value: $0, label: QuestionTypeLabel.short($0)) }, selection: $questionTypeFilter)
        }
        .padding(.vertical, 8)
    }

    private func chipRow(title: String, options: [String], selection: Binding<String>) -> some View {
        chipRow(title: title, options: options.map { (value: $0, label: $0) }, selection: selection)
    }

    private func chipRow(title: String, options: [(value: String, label: String)], selection: Binding<String>) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Text(title).font(.caption).foregroundColor(.secondary)
                ForEach(options, id: \.value) { option in
                    Button(option.label) { selection.wrappedValue = option.value }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .tint(selection.wrappedValue == option.value ? .blue : .gray)
                }
            }
            .padding(.horizontal)
        }
    }

    private var examList: some View {
        let exams = dataStore.filteredExams(query: query, category: categoryFilter, frequency: frequencyFilter, questionType: questionTypeFilter)
        return List(exams) { exam in
            // The whole row is one Button: the label fills the row width
            // and the press style makes the full row the hit area with a
            // visible pressed highlight. The type tags use FlowLayout, not
            // a horizontal ScrollView, so no subview swallows taps in its
            // band (tapping the tags used to do nothing).
            Button { tapExam(exam) } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(exam.title).font(.body).fontWeight(.medium)
                        Spacer()
                        if recordStore.hasPractised(exam.examId) {
                            Image(systemName: "checkmark.circle.fill").foregroundColor(.green)
                        }
                    }
                    Text("\(exam.category) · \(exam.frequency) · 难度 \(exam.difficultyScore.map { String(format: "%.1f", $0) } ?? "未知") · \(exam.questionCount) 题")
                        .font(.caption).foregroundColor(.secondary)
                    FlowLayout(spacing: 6) {
                        ForEach(exam.questionTypes, id: \.self) { type in
                            Text(QuestionTypeLabel.short(type))
                                .font(.caption2)
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Color.blue.opacity(0.1)).cornerRadius(6)
                        }
                    }
                    if let best = recordStore.bestScore(for: exam.examId) {
                        HStack(spacing: 8) {
                            Text("最佳 \(best.scoreText)").font(.caption).foregroundColor(.green)
                            Button("精读") { reviewRecord = best }
                                .font(.caption).buttonStyle(.bordered).controlSize(.small)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(RowPressButtonStyle())
        }
        // Rounded cards, the iOS 27 native list look: the rows are
        // inset cards instead of full-width slabs, which is also what
        // makes the rounded press highlight read as native.
        .listStyle(.insetGrouped)
    }

    private func saveRecord(exam: Exam, results: [QuestionResult], answers: [String: [String]], elapsed: Int) {
        let correct = results.reduce(0) { $0 + $1.partialCorrect }
        let total = results.reduce(0) { $0 + $1.weight }
        let record = PracticeRecord(
            id: UUID().uuidString, examId: exam.examId, examTitle: exam.title,
            category: exam.category, date: Date(), mode: "single", suiteSessionId: nil,
            correct: correct, total: total, elapsedSeconds: elapsed,
            results: results, answers: answers)
        recordStore.add(record)
    }
}
