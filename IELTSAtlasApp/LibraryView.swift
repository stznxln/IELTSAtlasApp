import SwiftUI

/// Native library tab: search + filter chips + exam list.
///
/// This replaces the site's desktop "题库浏览" page with a proper mobile
/// list. Tapping a row opens the reading practice through AppState, which
/// drives the site's own window.open flow so scoring still works.
struct LibraryView: View {
    @EnvironmentObject var appState: AppState
    @StateObject private var store = LibraryStore()
    @State private var query = ""
    @State private var category = "全部"
    @State private var frequency = "全部"

    private let categories = ["全部", "P1", "P2", "P3"]
    private let frequencies = ["全部", "高频", "中频", "低频"]

    private var filtered: [Exam] {
        store.exams.filter { exam in
            let matchesCategory = category == "全部" || exam.category == category
            let matchesFrequency = frequency == "全部" || exam.frequency == frequency
            let trimmed = query.trimmingCharacters(in: .whitespaces)
            let matchesQuery = trimmed.isEmpty ||
                exam.title.localizedCaseInsensitiveContains(trimmed) ||
                exam.examId.localizedCaseInsensitiveContains(trimmed)
            return matchesCategory && matchesFrequency && matchesQuery
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Search
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundColor(.secondary)
                    TextField("搜索标题或编号，例如 Tea", text: $query)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    if !query.isEmpty {
                        Button(action: { query = "" }) {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundColor(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(Color(.systemGray6))
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal, 16)
                .padding(.top, 8)

                // Filter chips
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(categories, id: \.self) { item in
                            chip(item, selected: category == item) {
                                category = item
                            }
                        }
                        Divider().frame(height: 20)
                        ForEach(frequencies, id: \.self) { item in
                            chip(item, selected: frequency == item) {
                                frequency = item
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                }

                // Result count
                HStack {
                    Text("\(filtered.count) 篇")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 4)

                // List
                if let error = store.loadError, store.exams.isEmpty {
                    ContentUnavailableView {
                        Label("题库加载失败", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(error)
                    }
                } else if filtered.isEmpty {
                    ContentUnavailableView {
                        Label("没有匹配的题目", systemImage: "magnifyingglass")
                    } description: {
                        Text("换个关键词，或放宽筛选条件再试")
                    }
                } else {
                    List(filtered) { exam in
                        Button(action: { appState.openExam(exam) }) {
                            ExamRow(exam: exam)
                        }
                        .buttonStyle(.plain)
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("题库")
            .overlay {
                if appState.isOpeningExam {
                    ZStack {
                        Color.black.opacity(0.15).ignoresSafeArea()
                        ProgressView("正在打开…")
                            .padding()
                            .background(.regularMaterial)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                }
            }
        }
    }

    private func chip(
        _ label: String,
        selected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(label)
                .font(.subheadline)
                .fontWeight(selected ? .semibold : .regular)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(selected ? Color.blue : Color(.systemGray5))
                .foregroundColor(selected ? .white : .primary)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

private struct ExamRow: View {
    let exam: Exam

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(exam.title)
                .font(.headline)
                .lineLimit(2)
            Text(exam.subtitle)
                .font(.subheadline)
                .foregroundColor(.secondary)
            if !exam.questionTypes.isEmpty {
                HStack(spacing: 6) {
                    ForEach(exam.questionTypes.prefix(3), id: \.self) { type in
                        Text(Exam.label(for: type))
                            .font(.caption)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.blue.opacity(0.12))
                            .foregroundColor(.blue)
                            .clipShape(Capsule())
                    }
                    if exam.questionTypes.count > 3 {
                        Text("+\(exam.questionTypes.count - 3)")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
            }
        }
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}
