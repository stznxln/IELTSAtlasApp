// ScoreView.swift — results after submit. Shown as an in-hierarchy overlay
// inside the reader, so tapping a question can jump back to the passage.
import SwiftUI

struct ScoreView: View {
    let exam: Exam
    let results: [QuestionResult]
    let answers: [String: [String]]
    let onLocate: (QuestionResult) -> Void
    let onDone: () -> Void

    private var correctCount: Int { results.reduce(0) { $0 + $1.partialCorrect } }
    private var totalWeight: Int { results.reduce(0) { $0 + $1.weight } }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 6) {
                Text("得分").font(.headline)
                Text("\(correctCount)/\(totalWeight)")
                    .font(.system(size: 44, weight: .bold, design: .rounded))
                Text(totalWeight > 0
                     ? "正确率 \(Int(round(Double(correctCount) / Double(totalWeight) * 100)))%"
                     : "")
                    .font(.subheadline).foregroundColor(.secondary)
                Text("点一点任意题目，可回到文章定位。").font(.caption).foregroundColor(.secondary)
            }
            .padding()
            List(results) { result in
                Button { onLocate(result) } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Image(systemName: result.isCorrect ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .foregroundColor(result.isCorrect ? .green : .red)
                            Text("Q\(result.displayNumber) · \(QuestionTypeLabel.chinese(result.type))")
                                .font(.subheadline).fontWeight(.semibold)
                            Spacer()
                            if result.weight > 1 {
                                Text("\(result.partialCorrect)/\(result.weight) 分")
                                    .font(.caption).foregroundColor(.secondary)
                            }
                        }
                        Text("你的答案：\(result.userAnswer.isEmpty ? "（未作答）" : result.userAnswer)")
                            .font(.body)
                        Text("正确答案：\(result.correctAnswer)").font(.body).foregroundColor(.secondary)
                        if let explanation = exam.explanation(for: result.questionId) {
                            Text(explanation).font(.caption).foregroundColor(.secondary)
                                .padding(8).background(Color.secondary.opacity(0.07)).cornerRadius(8)
                        } else {
                            Text("暂无本题解析。").font(.caption).foregroundColor(.secondary)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
            .listStyle(.plain)
            Button("完成") { onDone() }
                .buttonStyle(.borderedProminent)
                .padding()
        }
    }
}
