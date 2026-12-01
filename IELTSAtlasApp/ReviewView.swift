// ReviewView.swift — 精读 mode: reopen a finished exam from its record.
// Passage + your answers + correct answers + explanations inline.
// No timer, no submit. Implemented by reusing ReaderView in review context.
// No-op: trigger a fresh build run after the v36 runner starvation.
import SwiftUI

struct ReviewView: View {
    let exam: Exam
    let record: PracticeRecord

    var body: some View {
        ReaderView(exam: exam, context: .review(record: record))
            .navigationTitle("精读 · \(exam.title)")
            .navigationBarTitleDisplayMode(.inline)
    }
}
