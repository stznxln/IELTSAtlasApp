// Models.swift — Codable models for Exams.json (schema IELTSAtlasExamsV1).
// Field-for-field from tools/SCHEMA.md. No network, no scripting engine.
import Foundation

// MARK: - Top level

struct ExamsFile: Codable, Hashable {
    let schemaVersion: String
    let source: ExamSource
    let examCount: Int
    let exams: [Exam]
}

struct ExamSource: Codable, Hashable {
    let project: String
    let version: String
}

// MARK: - Exam

struct Exam: Codable, Identifiable, Hashable {
    let examId: String
    let title: String
    let category: String          // "P1" / "P2" / "P3"
    let frequency: String         // "高频" / "中频" / "低频"
    let difficultyScore: Double?  // null in 53 exams — unknown, never default to 0
    let questionTypes: [String]   // derived true types, first-appearance order
    let questionOrder: [String]
    let displayMap: [String: String]   // questionId -> display number as String ("38-40" anomaly)
    let answerKey: [String: AnswerKeyValue]
    let passage: Passage
    let groups: [QuestionGroup]
    let media: [MediaRef]
    let explanations: Explanations

    var id: String { examId }
    var questionCount: Int { questionOrder.count }

    /// Groups with mixed groups expanded into their sub-tasks, in display order.
    var flattenedGroups: [QuestionGroup] {
        groups.flatMap { $0.type == "mixed" ? ($0.subGroups ?? []) : [$0] }
    }

    /// All question ids in display order.
    var allQuestionIds: [String] { questionOrder }

    func displayNumber(for questionId: String) -> String {
        displayMap[questionId] ?? questionId
    }

    /// Number of blank fields for a question in its group's content
    /// (2 for the two multi-blank questions, 1 otherwise, 0 if none in content).
    func blankCount(for questionId: String) -> Int {
        var count = 0
        for group in flattenedGroups {
            guard let content = group.content else { continue }
            count += content.blankSegments.filter { $0.questionId == questionId }.count
        }
        return count
    }

    /// The group (flattened) that owns a question id.
    func group(for questionId: String) -> QuestionGroup? {
        flattenedGroups.first { $0.items.contains { $0.questionId == questionId } }
    }

    /// Explanation for one question: per-question item first, else the owning
    /// section's full text (MC2 pair/triple sections and parse misses), else nil.
    func explanation(for questionId: String) -> String? {
        if let text = explanations.byQuestion[questionId] { return text }
        for section in explanations.sections {
            if section.items.contains(where: { $0.questionId == questionId }) {
                return section.text
            }
            if let range = section.questionRange,
               let n = Int(displayNumber(for: questionId).split(separator: "-").first ?? ""),
               n >= range.start && n <= range.end, let text = section.text {
                return text
            }
        }
        return nil
    }
}

// MARK: - Answer key value: a string, or an array of strings.
// Array = alternatives (any one matches), EXCEPT the two compressed MC2 sets
// and the two multi-blank part lists (distinguished by the scorer via context).
enum AnswerKeyValue: Codable, Hashable {
    case string(String)
    case array([String])

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let s = try? container.decode(String.self) { self = .string(s); return }
        self = .array(try container.decode([String].self))
    }
    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let s): try container.encode(s)
        case .array(let a): try container.encode(a)
        }
    }
    var strings: [String] {
        switch self { case .string(let s): return [s]; case .array(let a): return a }
    }
    var singleString: String? {
        if case .string(let s) = self { return s }
        return nil
    }
}

// MARK: - Passage

struct Passage: Codable, Hashable {
    let title: String?
    let subtitle: String?
    let intro: String?
    let paragraphs: [Paragraph]
}

struct Paragraph: Codable, Identifiable, Hashable {
    let letter: String?   // "A"..."I", null for 136 unlabelled passages
    let role: String      // "paragraph" or "subhead"
    let text: String
    var id: String { (letter ?? "x") + "-" + String(text.prefix(24)) }
}

// MARK: - Groups

struct QuestionGroup: Codable, Identifiable, Hashable {
    let groupId: String?
    let kind: String?              // upstream widget kind, reference only
    let type: String               // derived true type; "mixed" only for the 6 mega-groups
    let heading: String?
    let instruction: String
    let items: [QuestionItem]
    let options: [GroupOption]?
    let stem: String?
    let howMany: Int?
    let isMultiSelect: Bool
    let choiceSet: String?         // "TFNG" / "YNNG"
    let wordLimit: WordLimit?
    let content: GroupContent?
    let image: ImageRef?
    let subGroups: [QuestionGroup]?

    var id: String { groupId ?? (type + "-" + (heading ?? instruction)) }
    var isMixed: Bool { type == "mixed" }
    var isWordBank: Bool { options != nil && (type == "summary-completion" || type == "note-completion" || type == "sentence-completion") }
    /// True when this is a compressed MC2 group: one item whose key is the whole letter set.
    func isCompressedMC2(in exam: Exam) -> Bool {
        type == "multiple-choice-choose-2-3" && items.count == 1
            && (exam.answerKey[items[0].questionId].map { if case .array(let a) = $0 { return a.count == (howMany ?? 0) } else { return false } } ?? false)
    }
}

struct QuestionItem: Codable, Identifiable, Hashable {
    let questionId: String
    let displayNumber: String
    let stem: String?
    let statement: String?
    let paragraph: String?   // heading-matching only; authoritative, do not derive
    let label: String?       // diagram-labelling only
    let options: [GroupOption]?  // multiple-choice-single: per-item options

    var id: String { questionId }
}

struct GroupOption: Codable, Identifiable, Hashable {
    let id: String        // compared against the answer key
    let label: String     // shown to the user (roman numerals stay lowercase)
    let text: String?     // null for bare-letter pools
    var displayText: String {
        if let text = text { return "\(label). \(text)" }
        return label
    }
}

struct WordLimit: Codable, Hashable {
    let raw: String
    let maxWords: Int
    let allowsNumber: Bool
    var hint: String {
        var s = raw
        if allowsNumber && !s.contains("NUMBER") { s += " AND/OR A NUMBER" }
        return s
    }
}

struct ImageRef: Codable, Hashable {
    let file: String   // bundled filename under Media/
    let alt: String
}

struct MediaRef: Codable, Hashable {
    let file: String
    let sourceFile: String
    let alt: String
    let groupId: String
    let questionIds: [String]
}

// MARK: - Completion content

enum GroupContent: Codable, Hashable {
    case text(blocks: [ContentBlock])
    case table(headers: [String], rows: [[ContentCell]])
    case flowChart(title: String?, steps: [FlowStep])

    enum CodingKeys: String, CodingKey { case kind, blocks, headers, rows, title, steps }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .kind) {
        case "text": self = .text(blocks: try c.decode([ContentBlock].self, forKey: .blocks))
        case "table": self = .table(headers: try c.decode([String].self, forKey: .headers),
                                    rows: try c.decode([[ContentCell]].self, forKey: .rows))
        case "flow-chart": self = .flowChart(title: try c.decodeIfPresent(String.self, forKey: .title),
                                             steps: try c.decode([FlowStep].self, forKey: .steps))
        default: throw DecodingError.dataCorruptedError(forKey: .kind, in: c, debugDescription: "unknown content kind")
        }
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .text(let b): try c.encode("text", forKey: .kind); try c.encode(b, forKey: .blocks)
        case .table(let h, let r): try c.encode("table", forKey: .kind); try c.encode(h, forKey: .headers); try c.encode(r, forKey: .rows)
        case .flowChart(let t, let s): try c.encode("flow-chart", forKey: .kind); try c.encodeIfPresent(t, forKey: .title); try c.encode(s, forKey: .steps)
        }
    }

    var blankSegments: [ContentSegment] {
        switch self {
        case .text(let blocks): return blocks.flatMap { $0.segments }.filter { $0.isBlank }
        case .table(_, let rows): return rows.flatMap { $0 }.flatMap { $0.segments }.filter { $0.isBlank }
        case .flowChart(_, let steps): return steps.flatMap { $0.blocks }.flatMap { $0.segments }.filter { $0.isBlank }
        }
    }
}

struct ContentBlock: Codable, Identifiable, Hashable {
    let heading: String?
    let level: Int
    let segments: [ContentSegment]
    var id: String { (heading ?? "") + String(segments.map { $0.debugText }.joined(separator: "|").prefix(40)) }
}

struct ContentCell: Codable, Hashable {
    let segments: [ContentSegment]
}

struct FlowStep: Codable, Identifiable, Hashable {
    let heading: String?
    let blocks: [ContentBlock]
    var id: String { (heading ?? "") + blocks.map { $0.id }.joined() }
}

enum ContentSegment: Codable, Hashable {
    case text(String)
    case blank(questionId: String, displayNumber: String)

    enum CodingKeys: String, CodingKey { case type, text, questionId, displayNumber }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .type) {
        case "text": self = .text(try c.decode(String.self, forKey: .text))
        case "blank": self = .blank(questionId: try c.decode(String.self, forKey: .questionId),
                                    displayNumber: try c.decode(String.self, forKey: .displayNumber))
        default: throw DecodingError.dataCorruptedError(forKey: .type, in: c, debugDescription: "unknown segment type")
        }
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .text(let t): try c.encode("text", forKey: .type); try c.encode(t, forKey: .text)
        case .blank(let q, let d): try c.encode("blank", forKey: .type); try c.encode(q, forKey: .questionId); try c.encode(d, forKey: .displayNumber)
        }
    }
    var isBlank: Bool { if case .blank = self { return true }; return false }
    var questionId: String? { if case .blank(let q, _) = self { return q }; return nil }
    var debugText: String {
        switch self { case .text(let t): return t; case .blank(let q, let d): return "[\(d):\(q)]" }
    }
}

// MARK: - Explanations

struct Explanations: Codable, Hashable {
    let hasFile: Bool
    let noteType: String?
    let passageNotes: [PassageNote]
    let sections: [ExplanationSection]
    let byQuestion: [String: String]
}

struct PassageNote: Codable, Identifiable, Hashable {
    let label: String
    let text: String
    var id: String { label }
}

struct ExplanationSection: Codable, Identifiable, Hashable {
    let sectionTitle: String
    let mode: String
    let questionRange: QuestionRange?
    let text: String?
    let items: [ExplanationItem]
    var id: String { sectionTitle }
}

struct QuestionRange: Codable, Hashable {
    let start: Int
    let end: Int
}

struct ExplanationItem: Codable, Hashable {
    let questionId: String
    let questionNumber: Int
    let text: String
}

// MARK: - Records

struct QuestionResult: Codable, Identifiable, Hashable {
    var id: String { questionId }
    let questionId: String
    let displayNumber: String
    let type: String
    let isCorrect: Bool
    let partialCorrect: Int   // >0 for MC2 partial credit; equals weight when fully correct
    let weight: Int
    let userAnswer: String    // display form, "" when blank
    let correctAnswer: String // display form
    let userTokens: [String]
    let correctTokens: [String]
}

struct PracticeRecord: Codable, Identifiable, Hashable {
    let id: String
    let examId: String
    let examTitle: String
    let category: String
    let date: Date
    let mode: String          // "single" or "suite"
    let suiteSessionId: String?
    let correct: Int
    let total: Int
    let elapsedSeconds: Int
    let results: [QuestionResult]
    let answers: [String: [String]]  // questionId -> answer tokens/values

    var accuracy: Double { total > 0 ? Double(correct) / Double(total) : 0 }
    var scoreText: String { "\(correct)/\(total)" }
}

// MARK: - In-progress drafts (unsubmitted work, resumable)

// A single reading left unfinished: the answers so far and the time spent.
// Saved when the reader leaves without submitting; cleared on submit.
struct SingleDraft: Codable, Identifiable, Hashable {
    let examId: String
    var id: String { examId }
    var answers: [String: [String]]
    var elapsedSeconds: Int
    var date: Date
}

/// How a single reading is opened from the library. The library asks
/// FIRST (before the article opens) when there is something to decide —
/// an unfinished draft, or a submitted record — and passes the choice
/// here, so the reader just opens in that mode without asking again.
enum SingleOpenMode {
    case fresh
    case resumeDraft(SingleDraft)
    case viewRecord(PracticeRecord)
}

// A suite left unfinished: which three exams, where the reader was, the
// answers per exam and the time spent. Saved when the reader leaves
// without finishing the suite; cleared when the suite is submitted.
// resultsByExam keeps the passages already submitted in this session, so
// a resumed suite still counts them toward the combined score.
struct SuiteDraft: Codable, Identifiable, Hashable {
    let sessionId: String
    var id: String { sessionId }
    var examIds: [String]
    var currentIndex: Int
    var answersByExam: [String: [String: [String]]]
    var resultsByExam: [String: [QuestionResult]]
    var elapsedSeconds: Int
    var date: Date
}
