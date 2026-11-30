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
/// The press feedback for a tappable row (library, records history,
/// suite drafts/finished). The highlight is a rounded rectangle in
/// the system fill colour — and it is deliberately larger than the
/// text: the label gets padding first, so the background extends
/// past the words on every side instead of hugging them (a tight
/// highlight looks cramped). A plain button in a List shows no
/// feedback at all, which is why the rows use this style.
struct RowPressButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.vertical, 6)
            .padding(.horizontal, 8)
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
    /// 全部 / 未做 / 正在做 / 已提交. 未做 = 无草稿也无提交记录；
    /// 正在做 = 有未完成的草稿（答过题但没提交）；已提交 = 有提交记录。
    @State private var statusFilter = "全部"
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
                filterBar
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

    /// The filters as ONE row of Menu buttons （分类 / 频率 / 题型 /
    /// 状态）, not four rows of chips: four chip rows plus the search
    /// bar took ~110 pt and pushed the list far down. Each Menu shows
    /// its current value (e.g. 分类：P1, 状态：未做); tapping it opens
    /// the options. A horizontal scroll is there only in case the
    /// four buttons do not fit on a narrow screen.
    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                filterMenu(title: "分类", options: ["全部", "P1", "P2", "P3"], selection: $categoryFilter)
                filterMenu(title: "频率", options: ["全部", "高频", "中频", "低频"], selection: $frequencyFilter)
                filterMenu(title: "状态", options: ["全部", "未做", "正在做", "已提交"], selection: $statusFilter)
                filterMenu(title: "题型", options: [(value: "全部", label: "全部")] + QuestionTypeLabel.allTypes.map { (value: $0, label: QuestionTypeLabel.short($0)) }, selection: $questionTypeFilter)
            }
            .padding(.horizontal)
        }
        .padding(.vertical, 8)
    }

    private func filterMenu(title: String, options: [String], selection: Binding<String>) -> some View {
        filterMenu(title: title, options: options.map { (value: $0, label: $0) }, selection: selection)
    }

    private func filterMenu(title: String, options: [(value: String, label: String)], selection: Binding<String>) -> some View {
        let current = options.first(where: { $0.value == selection.wrappedValue })?.label ?? selection.wrappedValue
        return Menu {
            ForEach(options, id: \.value) { option in
                Button(option.label) { selection.wrappedValue = option.value }
            }
        } label: {
            HStack(spacing: 2) {
                Text(title).foregroundColor(.secondary)
                Text(current)
                Image(systemName: "chevron.down").font(.caption2).foregroundColor(.secondary)
            }
            .font(.subheadline)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(Color.secondary.opacity(0.12), in: Capsule())
        }
    }

    /// This exam's practice status, for the 状态 filter. 已提交 = a
    /// submitted record exists; 正在做 = an unfinished draft exists
    /// (the user answered something but has not submitted); 未做 =
    /// neither. A draft is only saved when at least one question was
    /// answered (see saveDraftIfNeeded), so merely opening an exam
    /// never makes it 正在做.
    private func status(of exam: Exam) -> String {
        if recordStore.hasPractised(exam.examId) { return "已提交" }
        if recordStore.singleDraft(for: exam.examId) != nil { return "正在做" }
        return "未做"
    }

    private var examList: some View {
        // Sorted alphabetically by title (case-insensitive, so 'A ...'
        // comes before 'a ...' and digits sort before letters), after
        // all four filters have been applied.
        let exams = dataStore.filteredExams(query: query, category: categoryFilter, frequency: frequencyFilter, questionType: questionTypeFilter)
            .filter { statusFilter == "全部" || status(of: $0) == statusFilter }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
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
