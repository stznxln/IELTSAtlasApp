// DataStore.swift — loads Exams.json from the bundle on a background queue.
import Foundation
import Combine

final class DataStore: ObservableObject {
    @Published private(set) var exams: [Exam] = []
    @Published private(set) var isLoaded = false
    @Published private(set) var loadError: String?

    private var byId: [String: Exam] = [:]

    func load() {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let url = Bundle.main.url(forResource: "Exams", withExtension: "json") else {
                DispatchQueue.main.async { self?.loadError = "Exams.json not found in bundle" }
                return
            }
            do {
                let data = try Data(contentsOf: url)
                let file = try JSONDecoder().decode(ExamsFile.self, from: data)
                DispatchQueue.main.async {
                    self?.exams = file.exams
                    self?.byId = Dictionary(uniqueKeysWithValues: file.exams.map { ($0.examId, $0) })
                    self?.isLoaded = true
                }
            } catch {
                DispatchQueue.main.async { self?.loadError = "Failed to decode Exams.json: \(error.localizedDescription)" }
            }
        }
    }

    func exam(id: String) -> Exam? { byId[id] }

    /// Search by title text plus category / frequency / question-type filters.
    /// questionType is a raw type id from QuestionTypeLabel.allTypes, or "全部".
    func filteredExams(query: String, category: String?, frequency: String?, questionType: String? = nil) -> [Exam] {
        exams.filter { exam in
            if let c = category, c != "全部", exam.category != c { return false }
            if let f = frequency, f != "全部", exam.frequency != f { return false }
            if let t = questionType, t != "全部", !exam.questionTypes.contains(t) { return false }
            if !query.isEmpty {
                let q = query.lowercased()
                return exam.title.lowercased().contains(q) || exam.examId.lowercased().contains(q)
            }
            return true
        }
    }

    /// Random unpractised exam per category (upstream suite rule), falling
    /// back to the full pool when a category is fully practised.
    func randomSuitePick(practisedIds: Set<String>) -> [Exam] {
        ["P1", "P2", "P3"].compactMap { category in
            let pool = exams.filter { $0.category == category }
            let fresh = pool.filter { !practisedIds.contains($0.examId) }
            return (fresh.isEmpty ? pool : fresh).randomElement()
        }
    }
}

// MARK: - Bundled English dictionary (long-press lookup)

/// One dictionary entry: part of speech + English definition.
struct DictEntry: Decodable {
    let pos: String
    let def: String
}

/// Loads Dictionary.json (a compact English-English dictionary filtered to
/// the words used in the exams) from the bundle on a background queue.
/// Lookup is case-insensitive and tries simple morphological fallbacks
/// (plurals, -ed, -ing, comparatives) so inflected forms find their base
/// word's definitions.
final class DictionaryStore: ObservableObject {
    @Published private(set) var entries: [String: [DictEntry]] = [:]
    @Published private(set) var isLoaded = false

    func load() {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let url = Bundle.main.url(forResource: "Dictionary", withExtension: "json"),
                  let data = try? Data(contentsOf: url),
                  let decoded = try? JSONDecoder().decode([String: [DictEntry]].self, from: data) else {
                DispatchQueue.main.async { self?.isLoaded = true }
                return
            }
            DispatchQueue.main.async {
                self?.entries = decoded
                self?.isLoaded = true
            }
        }
    }

    func definitions(for rawWord: String) -> [DictEntry] {
        let word = rawWord.lowercased().trimmingCharacters(in: .punctuationCharacters)
        guard !word.isEmpty else { return [] }
        if let found = entries[word] { return found }
        for candidate in morphologicalVariants(of: word) {
            if let found = entries[candidate] { return found }
        }
        return []
    }

    private func morphologicalVariants(of word: String) -> [String] {
        var out: [String] = []
        func add(_ s: String) { if s.count > 1 && !out.contains(s) { out.append(s) } }
        if word.hasSuffix("ies") && word.count > 3 { add(String(word.dropLast(3)) + "y") }
        if word.hasSuffix("es") && word.count > 2 { add(String(word.dropLast(2))) }
        if word.hasSuffix("s") && word.count > 1 { add(String(word.dropLast(1))) }
        if word.hasSuffix("ing") && word.count > 3 {
            let base = String(word.dropLast(3))
            add(base)
            // Doubled consonant: running -> run.
            if base.count > 1, base.last == base.dropLast().last { add(String(base.dropLast())) }
            // Dropped e: making -> make.
            add(base + "e")
        }
        if word.hasSuffix("ed") && word.count > 2 {
            let base = String(word.dropLast(2))
            add(base)
            if base.count > 1, base.last == base.dropLast().last { add(String(base.dropLast())) }
            add(base + "e")
            add(String(word.dropLast(1)))
        }
        if word.hasSuffix("er") && word.count > 2 { add(String(word.dropLast(2))) }
        if word.hasSuffix("est") && word.count > 3 { add(String(word.dropLast(3))) }
        return out
    }
}

// MARK: - Type labels

enum QuestionTypeLabel {
    /// All 16 derived question types, in library filter order.
    static let allTypes = [
        "heading-matching", "matching-features", "matching-information",
        "classification", "matching-sentence-endings",
        "true-false-not-given", "yes-no-not-given",
        "multiple-choice-single", "multiple-choice-choose-2-3",
        "summary-completion", "note-completion", "sentence-completion",
        "table-completion", "flow-chart", "diagram-labelling", "short-answer",
    ]

    static func chinese(_ type: String) -> String {
        switch type {
        case "heading-matching": return "段落标题匹配"
        case "matching-features": return "配对（特征）"
        case "matching-information": return "配对（信息）"
        case "classification": return "分类"
        case "matching-sentence-endings": return "句子结尾配对"
        case "true-false-not-given": return "判断 TRUE/FALSE/NOT GIVEN"
        case "yes-no-not-given": return "判断 YES/NO/NOT GIVEN"
        case "multiple-choice-single": return "单项选择"
        case "multiple-choice-choose-2-3": return "多项选择"
        case "summary-completion": return "摘要填空"
        case "note-completion": return "笔记填空"
        case "sentence-completion": return "句子填空"
        case "table-completion": return "表格填空"
        case "flow-chart": return "流程图填空"
        case "diagram-labelling": return "图表标注"
        case "short-answer": return "简答"
        default: return type
        }
    }
    static func short(_ type: String) -> String {
        switch type {
        case "heading-matching": return "标题匹配"
        case "matching-features": return "特征配对"
        case "matching-information": return "信息配对"
        case "classification": return "分类"
        case "matching-sentence-endings": return "句尾配对"
        case "true-false-not-given": return "TFNG"
        case "yes-no-not-given": return "YNNG"
        case "multiple-choice-single": return "单选"
        case "multiple-choice-choose-2-3": return "多选"
        case "summary-completion": return "摘要"
        case "note-completion": return "笔记"
        case "sentence-completion": return "句子"
        case "table-completion": return "表格"
        case "flow-chart": return "流程图"
        case "diagram-labelling": return "图表"
        case "short-answer": return "简答"
        default: return type
        }
    }
}
