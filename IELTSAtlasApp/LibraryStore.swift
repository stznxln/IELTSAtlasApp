import Foundation

/// One reading exam from the upstream manifest
/// (assets/generated/reading-exams/manifest.js).
struct Exam: Identifiable, Hashable {
    let examId: String
    let title: String
    let category: String        // P1 / P2 / P3
    let frequency: String       // normalised: 高频 / 中频 / 低频
    let rawFrequency: String
    let difficultyScore: Double?
    let questionTypes: [String]

    var id: String { examId }

    var subtitle: String {
        var parts = [category, frequency]
        if let score = difficultyScore {
            parts.append("难度 \(String(format: "%.1f", score))")
        }
        return parts.joined(separator: " · ")
    }

    /// Normalise the manifest's frequency spellings to the three filter
    /// chips. The manifest mixes Chinese and English ("low") and has a
    /// handful of "次高频" entries, which group under 高频.
    static func normalizedFrequency(_ raw: String) -> String {
        switch raw {
        case "low", "低频": return "低频"
        case "medium", "中频": return "中频"
        case "high", "高频", "次高频": return "高频"
        default: return raw.isEmpty ? "—" : raw
        }
    }

    /// Chinese label for a question-type code from the manifest.
    static func label(for type: String) -> String {
        switch type {
        case "heading-matching": return "标题匹配"
        case "matching-features": return "特征匹配"
        case "table-completion": return "表格填空"
        case "true-false-not-given": return "判断题"
        case "multiple-choice": return "选择题"
        case "yes-no-not-given": return "是非题"
        case "summary-completion": return "摘要填空"
        case "note-completion": return "笔记填空"
        case "matching-information": return "信息匹配"
        case "short-answer": return "简答题"
        case "sentence-completion": return "句子填空"
        case "matching-sentence-endings": return "句尾匹配"
        case "diagram-labelling": return "图表标注"
        case "flow-chart": return "流程图填空"
        case "classification": return "分类题"
        default: return type
        }
    }

    init?(dict: [String: Any]) {
        guard let examId = dict["examId"] as? String, !examId.isEmpty,
              let title = dict["title"] as? String, !title.isEmpty
        else { return nil }
        self.examId = examId
        self.title = title
        self.category = dict["category"] as? String ?? ""
        let raw = dict["frequency"] as? String ?? ""
        self.rawFrequency = raw
        self.frequency = Exam.normalizedFrequency(raw)
        if let number = dict["difficultyScore"] as? NSNumber {
            self.difficultyScore = number.doubleValue
        } else {
            self.difficultyScore = nil
        }
        self.questionTypes = dict["questionTypes"] as? [String] ?? []
    }
}

/// Loads the exam list from the bundled upstream manifest at first use.
///
/// The manifest file is a JS module
/// `(function registerReadingExamManifest(global){ ... const manifest = { ... }; ... })`.
/// The store finds `const manifest = `, brace-matches to the end of that
/// object literal (string-aware, so braces inside titles cannot confuse
/// it), and decodes the result as JSON. Verified against the real
/// v0.6.3.2 manifest: 239 exams (P1 74 / P2 78 / P3 87).
final class LibraryStore: ObservableObject {
    @Published private(set) var exams: [Exam] = []
    @Published private(set) var loadError: String?

    init() {
        load()
    }

    private func load() {
        guard let url = Bundle.main.url(
            forResource: "manifest",
            withExtension: "js",
            subdirectory: "Web/assets/generated/reading-exams"
        ) else {
            loadError = "题库文件缺失（Web 文件夹没有包含在构建里）"
            return
        }
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            loadError = "题库文件读取失败"
            return
        }
        guard let jsonText = LibraryStore.extractManifestJSON(from: text),
              let data = jsonText.data(using: .utf8),
              let raw = try? JSONSerialization.jsonObject(with: data)
                as? [String: [String: Any]]
        else {
            loadError = "题库解析失败"
            return
        }
        let order = ["P1": 0, "P2": 1, "P3": 2]
        exams = raw.values.compactMap(Exam.init(dict:)).sorted {
            let a = order[$0.category] ?? 99
            let b = order[$1.category] ?? 99
            if a != b { return a < b }
            return $0.examId < $1.examId
        }
        if exams.isEmpty {
            loadError = "题库为空"
        }
    }

    /// Extract the `{ ... }` object literal after `const manifest = `.
    static func extractManifestJSON(from text: String) -> String? {
        guard let marker = text.range(of: "const manifest = ") else {
            return nil
        }
        let body = text[marker.upperBound...]
        var depth = 0
        var inString: Character?
        var escaped = false
        var end: String.Index?
        for index in body.indices {
            let ch = body[index]
            if let quote = inString {
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == quote {
                    inString = nil
                }
                continue
            }
            if ch == "\"" || ch == "'" || ch == "`" {
                inString = ch
                continue
            }
            if ch == "{" {
                depth += 1
            } else if ch == "}" {
                depth -= 1
                if depth == 0 {
                    end = body.index(after: index)
                    break
                }
            }
        }
        guard let end = end else { return nil }
        return String(body[..<end])
    }
}
