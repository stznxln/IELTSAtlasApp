// RecordsView.swift — history + statistics: overall accuracy, per-category
// P1/P2/P3 accuracy, per-question-type accuracy (weakest first), trend.
// Tapping a record opens review mode.
import SwiftUI

struct RecordsView: View {
    @EnvironmentObject private var dataStore: DataStore
    @EnvironmentObject private var recordStore: RecordStore
    @State private var reviewRecord: PracticeRecord?

    var body: some View {
        NavigationStack {
            List {
                statisticsSection
                historySection
            }
            .navigationTitle("记录")
            .navigationDestination(item: $reviewRecord) { record in
                if let exam = dataStore.exam(id: record.examId) {
                    ReviewView(exam: exam, record: record)
                } else if record.mode == "suite" {
                    Text("套题记录包含多篇内容，暂不支持逐篇精读。").padding()
                } else {
                    Text("找不到该篇目的题库数据。").padding()
                }
            }
        }
    }

    private var statisticsSection: some View {
        Section("统计") {
            if recordStore.records.isEmpty {
                Text("暂无练习记录。").foregroundColor(.secondary)
            } else {
                HStack {
                    Text("总体正确率")
                    Spacer()
                    Text(String(format: "%.0f%%", recordStore.overallAccuracy * 100)).fontWeight(.semibold)
                }
                ForEach(["P1", "P2", "P3"], id: \.self) { category in
                    if let accuracy = recordStore.accuracy(forCategory: category) {
                        HStack {
                            Text("\(category) 正确率")
                            Spacer()
                            Text(String(format: "%.0f%%", accuracy * 100))
                        }
                    }
                }
                let byType = recordStore.accuracyByType()
                if !byType.isEmpty {
                    Text("各题型正确率（最弱在前）").font(.subheadline).fontWeight(.semibold)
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
                Text("趋势（最早在前）").font(.subheadline).fontWeight(.semibold)
                ForEach(Array(recordStore.trend.enumerated()), id: \.offset) { _, point in
                    HStack {
                        Text(point.date, style: .date)
                        Text(point.title).lineLimit(1)
                        Spacer()
                        Text(String(format: "%.0f%%", point.accuracy * 100))
                    }
                    .font(.caption)
                }
            }
        }
    }

    private var historySection: some View {
        Section("历史") {
            ForEach(recordStore.records) { record in
                Button { reviewRecord = record } label: {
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
                .buttonStyle(.plain)
            }
        }
    }
}
