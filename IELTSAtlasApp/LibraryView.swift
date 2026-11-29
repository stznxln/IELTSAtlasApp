// LibraryView.swift — native exam list: search + filter chips, done state,
// best score, question-type tags. Tapping an exam opens the reader;
// done exams also offer 精读 (review) from the record.
import SwiftUI

/// A row button that fills the whole row and shows a visible pressed
/// highlight. A plain-styled Button in a List shows no press feedback at
/// all, so a tap felt dead even when it worked.
struct RowPressButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .background(configuration.isPressed ? Color.secondary.opacity(0.12) : Color.clear)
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
    @State private var reviewRecord: PracticeRecord?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                searchBar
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
            .navigationDestination(item: $selectedExam) { exam in
                ReaderView(exam: exam, context: .single(onSubmit: { results, answers, elapsed in
                    saveRecord(exam: exam, results: results, answers: answers, elapsed: elapsed)
                }))
                .id(exam.examId)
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

    private var searchBar: some View {
        HStack {
            Image(systemName: "magnifyingglass").foregroundColor(.secondary)
            TextField("搜索标题或编号", text: $query)
        }
        .padding(8)
        .background(Color.secondary.opacity(0.1))
        .cornerRadius(10)
        .padding(.horizontal)
        .padding(.top, 8)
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
            Button { selectedExam = exam; lightHaptic() } label: {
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
        .listStyle(.plain)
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
