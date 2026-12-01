// RecordsView.swift — history + statistics: overall accuracy, per-category
// P1/P2/P3 accuracy, per-question-type accuracy (weakest first), trend as
// a line chart (last 10 / 20 / all, with the average for the range).
// Tapping a record opens review mode; tapping a suite record shows its
// three passages, and tapping a passage opens that passage's review.
import SwiftUI
import Charts

/// Which slice of history the trend chart shows.
private enum TrendRange: String, CaseIterable, Hashable {
    case last10 = "最近 10 篇"
    case last20 = "最近 20 篇"
    case all = "全部"
}

struct RecordsView: View {
    @EnvironmentObject private var dataStore: DataStore
    @EnvironmentObject private var recordStore: RecordStore
    @State private var reviewRecord: PracticeRecord?
    @State private var suiteRecord: PracticeRecord?
    @State private var trendRange: TrendRange = .last10
    /// Per-type accuracy is collapsed by default: it is a long list
    /// and the trend is what the user checks first.
    @State private var showByType = false

    var body: some View {
        NavigationStack {
            List {
                statisticsSection
                historySection
            }
            .navigationTitle("记录")
            // Inline, not large: a large title pushes the statistics
            // and the history far down. All four tabs use inline
            // titles, so their content starts at the same height.
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(item: $reviewRecord) { record in
                if let exam = dataStore.exam(id: record.examId) {
                    ReviewView(exam: exam, record: record)
                } else if record.mode == "suite" {
                    Text("套题记录包含多篇内容，暂不支持逐篇精读。").padding()
                } else {
                    Text("找不到该篇目的题库数据。").padding()
                }
            }
            .navigationDestination(item: $suiteRecord) { record in
                SuiteRecordDetailView(record: record)
            }
        }
    }

    /// The records in the selected trend range, newest first
    /// (recordStore.records is kept newest first).
    private var trendRecords: [PracticeRecord] {
        switch trendRange {
        case .last10: return Array(recordStore.records.prefix(10))
        case .last20: return Array(recordStore.records.prefix(20))
        case .all: return recordStore.records
        }
    }

    /// The selected range's trend points, oldest first, so the line
    /// runs left to right in time.
    private var trendPoints: [(accuracy: Double, title: String)] {
        trendRecords.reversed().map { ($0.accuracy, $0.examTitle) }
    }

    /// The selected range's average accuracy, weighted by question
    /// count (total correct / total), not a plain mean of percentages.
    private var trendAverage: Double {
        let total = trendRecords.reduce(0) { $0 + $1.total }
        let correct = trendRecords.reduce(0) { $0 + $1.correct }
        return total > 0 ? Double(correct) / Double(total) : 0
    }

    private var statisticsSection: some View {
        Section("统计") {
            if recordStore.records.isEmpty {
                Text("暂无练习记录。").foregroundColor(.secondary)
            } else {
                // Trend as a line chart: one point per reading, oldest
                // first. The range picker switches the slice, and the
                // average and the P1/P2/P3 rows below are that slice's
                // numbers (weighted by question count). There is no
                // separate overall row: the trend's average is it.
                Text("趋势").font(.subheadline).fontWeight(.semibold)
                Picker("范围", selection: $trendRange) {
                    ForEach(TrendRange.allCases, id: \.self) { range in
                        Text(range.rawValue).tag(range)
                    }
                }
                .pickerStyle(.segmented)
                Chart {
                    ForEach(Array(trendPoints.enumerated()), id: \.offset) { index, point in
                        LineMark(
                            x: .value("篇", index + 1),
                            y: .value("正确率", point.accuracy * 100)
                        )
                        PointMark(
                            x: .value("篇", index + 1),
                            y: .value("正确率", point.accuracy * 100)
                        )
                    }
                }
                .frame(height: 180)
                .chartYScale(domain: 0...100)
                .chartYAxis {
                    AxisMarks(values: [0, 25, 50, 75, 100]) { value in
                        AxisGridLine()
                        AxisValueLabel("\(value.as(Int.self) ?? 0)%")
                    }
                }
                HStack {
                    Text("平均正确率")
                    Spacer()
                    Text(String(format: "%.0f%%", trendAverage * 100)).fontWeight(.semibold)
                }
                ForEach(["P1", "P2", "P3"], id: \.self) { category in
                    if let accuracy = recordStore.accuracy(forCategory: category, in: trendRecords) {
                        HStack {
                            Text("\(category) 正确率")
                            Spacer()
                            Text(String(format: "%.0f%%", accuracy * 100))
                        }
                    }
                }
                // Per-type accuracy, below the trend, collapsed by
                // default: it is a long list (weakest first) and the
                // trend is what the user checks first.
                let byType = recordStore.accuracyByType()
                if !byType.isEmpty {
                    DisclosureGroup("各题型正确率（最弱在前）", isExpanded: $showByType) {
                        ForEach(byType, id: \.type) { entry in
                            let accuracy = entry.total > 0 ? Double(entry.correct) / Double(entry.total) : 0
                            HStack {
                                Text(QuestionTypeLabel.chinese(entry.type))
                                Spacer()
                                Text("\(entry.correct)/\(entry.total) · \(Int(round(accuracy * 100)))%")
                                    .foregroundColor(accuracy < 0.6 ? .red : .primary)
                            }
                            .font(.caption)
                        }
                    }
                }
            }
        }
    }

    private var historySection: some View {
        Section("历史") {
            ForEach(recordStore.records) { record in
                Button {
                    if record.mode == "suite" {
                        // A suite record opens its three passages
                        // (with each passage's score); a single record
                        // opens its review directly.
                        suiteRecord = record
                    } else {
                        reviewRecord = record
                    }
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(record.examTitle).font(.body)
                            Text("\(record.date, style: .date) · \(record.mode == "suite" ? "套题" : "单篇") · 用时 \(record.elapsedSeconds / 60) 分 \(record.elapsedSeconds % 60) 秒")
                                .font(.caption).foregroundColor(.secondary)
                        }
                        Spacer()
                        Text(record.scoreText).fontWeight(.semibold)
                    }
                }
                // Same press feedback as the library rows: a plain
                // button in a List shows no feedback at all.
                .buttonStyle(RowPressButtonStyle())
                // Swipe left to delete (single and suite records alike).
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
}

// MARK: - One suite record's three passages

/// A finished suite record's passages, each with its own score.
/// Tapping a passage opens that passage's review (answers, correct
/// answers and explanations), the same精读 view as a single reading.
struct SuiteRecordDetailView: View {
    let record: PracticeRecord
    @EnvironmentObject private var dataStore: DataStore
    @State private var reviewEntry: ReviewEntry?

    var body: some View {
        List(entries, id: \.exam.examId) { entry in
            let correct = entry.results.reduce(0) { $0 + $1.partialCorrect }
            let total = entry.results.reduce(0) { $0 + $1.weight }
            let accuracy = total > 0 ? Double(correct) / Double(total) : 0
            Button {
                reviewEntry = ReviewEntry(exam: entry.exam, record: perPassageRecord(for: entry))
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.exam.title).font(.body)
                        Text(entry.exam.category).font(.caption).foregroundColor(.secondary)
                    }
                    Spacer()
                    Text("\(correct)/\(total) · \(Int(round(accuracy * 100)))%").fontWeight(.semibold)
                }
            }
            .buttonStyle(RowPressButtonStyle())
        }
        .navigationTitle(record.examTitle)
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $reviewEntry) { entry in
            ReviewView(exam: entry.exam, record: entry.record)
        }
    }

    /// Per-exam results for this suite record, rebuilt from the record
    /// (its answers are keyed "examId::questionId") — the same rebuild
    /// SuiteView uses for the combined score.
    private var entries: [(exam: Exam, results: [QuestionResult])] {
        let examIds = Set(record.answers.keys.compactMap { $0.split(separator: "::").first.map(String.init) })
        return examIds.compactMap { id in
            guard let exam = dataStore.exam(id: id) else { return nil }
            let qids = Set(exam.questionOrder)
            return (exam, record.results.filter { qids.contains($0.questionId) })
        }.sorted { $0.exam.category < $1.exam.category }
    }

    /// A single passage's record, carved out of the combined suite
    /// record: its own results and answers (with the "examId::"
    /// prefix stripped from the answer keys), so ReviewView can show
    /// it exactly like a single reading's review.
    private func perPassageRecord(for entry: (exam: Exam, results: [QuestionResult])) -> PracticeRecord {
        let exam = entry.exam
        let correct = entry.results.reduce(0) { $0 + $1.partialCorrect }
        let total = entry.results.reduce(0) { $0 + $1.weight }
        var answers: [String: [String]] = [:]
        for (key, values) in record.answers {
            let parts = key.split(separator: "::", maxSplits: 1).map(String.init)
            if parts.count == 2, parts[0] == exam.examId {
                answers[parts[1]] = values
            }
        }
        return PracticeRecord(
            id: "\(record.id)-\(exam.examId)",
            examId: exam.examId, examTitle: exam.title, category: exam.category,
            date: record.date, mode: "suite", suiteSessionId: record.suiteSessionId,
            correct: correct, total: total,
            elapsedSeconds: record.elapsedSeconds,
            results: entry.results, answers: answers)
    }
}

/// One passage chosen for review from a suite record.
private struct ReviewEntry: Identifiable, Hashable {
    let exam: Exam
    let record: PracticeRecord
    var id: String { record.id }
}
