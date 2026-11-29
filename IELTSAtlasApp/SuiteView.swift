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

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Text("套题练习").font(.largeTitle).fontWeight(.bold)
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
                Spacer()
            }
            .padding()
            .navigationDestination(isPresented: Binding(
                get: { session != nil && !showCombinedScore },
                set: { if !$0 { session = nil } }
            )) {
                if let session = session, session.currentIndex < session.exams.count {
                    ReaderView(exam: session.exams[session.currentIndex],
                               context: .suite(session: session, onAdvance: advance))
                        .id(session.exams[session.currentIndex].examId)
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
        }
    }

    private func startRandomSuite() {
        let exams = dataStore.randomSuitePick(practisedIds: recordStore.practisedExamIds)
        guard exams.count == 3 else { return }
        session = SuiteSession(exams: exams)
        combinedResults = []
    }

    private func advance() {
        guard let session = session else { return }
        if session.currentIndex < session.exams.count - 1 {
            session.currentIndex += 1
        } else {
            // All three done: build the combined record (plain sums, no weighting).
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
}

extension DateFormatter {
    static let suiteTitle: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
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
