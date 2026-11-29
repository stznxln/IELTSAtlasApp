// Scorer.swift — Swift port of the upstream answer comparator
// (answerMatchCore.js + unifiedReadingPage.js multi-choice paths).
// Rules, verified against the upstream code in notes/phase1-scoring.md:
//  - normalizeToken: curly quotes -> straight, dashes -> hyphen, collapse
//    whitespace, strip leading/trailing punctuation.
//  - Boolean synonyms: true/t/yes/y -> true; false/f/no/n -> false;
//    ng/notgiven/not-given -> "not given". So YES == TRUE, NO == FALSE.
//    WARNING: bare N normalises to false, so N is NOT a NOT GIVEN answer.
//  - Single letter vs anything else that differs: wrong, no loose fallback.
//  - Loose fallback: lowercase, strip every non a-z0-9 char.
//  - Numbers are digits only: NO number<->word map. No spelling tolerance.
//  - Word limit is NOT enforced. Blank answer is wrong.
//  - Array keys: 1 user token -> any element matches (alternatives);
//    >1 token, or a set key -> order-insensitive set equality.
//  - MC2 partial credit ONLY for the two MC2 shapes; everything else binary.
import Foundation

enum Scorer {

    // MARK: - Normalisation

    static func normalizeToken(_ value: String) -> String {
        var s = value
        s = s.replacingOccurrences(of: "“", with: "\"").replacingOccurrences(of: "”", with: "\"")
        s = s.replacingOccurrences(of: "‘", with: "'").replacingOccurrences(of: "’", with: "'")
        for dash in ["‐", "‑", "‒", "–", "—"] { s = s.replacingOccurrences(of: dash, with: "-") }
        s = s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        s = s.trimmingCharacters(in: .whitespaces)
        let edge = CharacterSet(charactersIn: "\"'`()[]{}<>.,;:!? ").union(.whitespaces)
        s = s.trimmingCharacters(in: edge)
        let lower = s.lowercased()
        switch lower {
        case "true", "t", "yes", "y": return "true"
        case "false", "f", "no", "n": return "false"
        case "ng", "notgiven", "not-given": return "not given"
        default: break
        }
        // A leading "B. ..." / "(B)" reduces to the letter B.
        if s.count >= 2 {
            let first = s[s.startIndex]
            let second = s[s.index(after: s.startIndex)]
            if first.isLetter && (second == "." || second == ")") {
                let rest = s.dropFirst(2).trimmingCharacters(in: .whitespaces)
                if rest.isEmpty || rest.first == " " { return String(first).uppercased() }
                if second == "." { return String(first).uppercased() }
            }
        }
        if s.count == 1, let c = s.first, c.isLetter { return s.uppercased() }
        return s
    }

    static func looseToken(_ value: String) -> String {
        normalizeToken(value).lowercased().unicodeScalars
            .filter { ("a"..."z").contains(Character($0)) || ("0"..."9").contains(Character($0)) }
            .map { String($0) }.joined()
    }

    static func areTokensEquivalent(_ left: String, _ right: String) -> Bool {
        let l = normalizeToken(left), r = normalizeToken(right)
        if l == r { return true }
        let singleLetter: (String) -> Bool = { $0.count == 1 && $0.first?.isLetter == true && $0.uppercased() == $0 }
        if singleLetter(l) || singleLetter(r) { return false }
        return looseToken(l) == looseToken(r) && !looseToken(l).isEmpty
    }

    /// Split a user answer into tokens. A string of single letters separated
    /// by , / ; ， 、 or spaces splits per letter; anything else is one token.
    static func splitAnswerTokens(_ value: String) -> [String] {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return [] }
        let separators = CharacterSet(charactersIn: ",/;，、 ")
        let parts = trimmed.components(separatedBy: separators).filter { !$0.isEmpty }
        if parts.count > 1 && parts.allSatisfy({ $0.count == 1 && $0.first?.isLetter == true }) {
            return parts.map { normalizeToken($0) }
        }
        if trimmed.contains(",") {
            let commaParts = trimmed.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            if commaParts.count > 1 && commaParts.allSatisfy({ $0.count == 1 && $0.first?.isLetter == true }) {
                return commaParts.map { normalizeToken($0) }
            }
        }
        return [normalizeToken(trimmed)]
    }

    static func splitAnswerTokens(_ values: [String]) -> [String] {
        values.flatMap { splitAnswerTokens($0) }.filter { !$0.isEmpty }
    }

    static func compareTokenSets(_ a: [String], _ b: [String]) -> Bool {
        guard a.count == b.count else { return false }
        var remaining = b
        for token in a {
            guard let idx = remaining.firstIndex(where: { areTokensEquivalent(token, $0) }) else { return false }
            remaining.remove(at: idx)
        }
        return true
    }

    /// Generic compareAnswers: user tokens vs key value.
    static func compareAnswers(userTokens: [String], key: AnswerKeyValue) -> Bool {
        let expected = key.strings.map { normalizeToken($0) }
        let actual = userTokens.map { normalizeToken($0) }.filter { !$0.isEmpty }
        if expected.isEmpty || actual.isEmpty { return false }
        if case .array = key, actual.count == 1 {
            return expected.contains { areTokensEquivalent(actual[0], $0) }
        }
        if actual.count > 1 || expected.count > 1 {
            return compareTokenSets(actual, expected)
        }
        return areTokensEquivalent(actual[0], expected[0])
    }

    /// Display form of a key for the score screen.
    static func keyDisplay(_ key: AnswerKeyValue) -> String {
        switch key {
        case .string(let s): return s
        case .array(let a): return a.joined(separator: " / ")
        }
    }

    // MARK: - Whole-exam scoring

    /// answers: questionId -> values. Single text/choice = [value]; MC2
    /// selections = sorted letter list; multi-blank = one value per blank field.
    static func score(exam: Exam, answers: [String: [String]]) -> [QuestionResult] {
        var results: [QuestionResult] = []
        // MC2 groups are scored as a unit (shared checkbox set).
        var handledMC2 = Set<String>()
        for group in exam.flattenedGroups where group.type == "multiple-choice-choose-2-3" {
            guard let howMany = group.howMany else { continue }
            let itemIds = group.items.map { $0.questionId }
            let selected = (answers[itemIds.first ?? ""] ?? []).flatMap { splitAnswerTokens($0) }
            let selectedSet = Array(Set(selected.map { normalizeToken($0) })).sorted()
            if group.isCompressedMC2(in: exam), let qid = itemIds.first, let key = exam.answerKey[qid] {
                let expected = key.strings.map { normalizeToken($0) }.sorted()
                let matched = expected.filter { e in selectedSet.contains { areTokensEquivalent(e, $0) } }.count
                let correct = compareTokenSets(selectedSet, expected)
                results.append(QuestionResult(
                    questionId: qid, displayNumber: exam.displayNumber(for: qid),
                    type: group.type, isCorrect: correct, partialCorrect: matched, weight: expected.count,
                    userAnswer: selectedSet.joined(separator: ", "),
                    correctAnswer: expected.joined(separator: ", "),
                    userTokens: selectedSet, correctTokens: expected))
                handledMC2.insert(qid)
            } else {
                // Normal split form: over-selection zeroes the whole group.
                let expectedLetters = itemIds.compactMap { exam.answerKey[$0]?.singleString }.map { normalizeToken($0) }
                if selectedSet.count > howMany {
                    for qid in itemIds {
                        results.append(QuestionResult(
                            questionId: qid, displayNumber: exam.displayNumber(for: qid),
                            type: group.type, isCorrect: false, partialCorrect: 0, weight: 1,
                            userAnswer: selectedSet.joined(separator: ", "),
                            correctAnswer: exam.answerKey[qid].map { keyDisplay($0) } ?? "",
                            userTokens: selectedSet,
                            correctTokens: exam.answerKey[qid]?.strings ?? []))
                        handledMC2.insert(qid)
                    }
                } else {
                    // Greedy match: each expected letter to a selected letter, first match wins.
                    var pool = selectedSet
                    var assigned: [String: String] = [:]
                    for (qid, expected) in zip(itemIds, expectedLetters) {
                        if let idx = pool.firstIndex(where: { areTokensEquivalent(expected, $0) }) {
                            assigned[qid] = pool[idx]; pool.remove(at: idx)
                        } else if !pool.isEmpty {
                            assigned[qid] = pool.removeFirst()
                        }
                    }
                    for qid in itemIds {
                        let key = exam.answerKey[qid]
                        let assignedLetter = assigned[qid]
                        let correct = assignedLetter.map { letter in key.map { k in compareAnswers(userTokens: [letter], key: k) } ?? false } ?? false
                        results.append(QuestionResult(
                            questionId: qid, displayNumber: exam.displayNumber(for: qid),
                            type: group.type, isCorrect: correct, partialCorrect: correct ? 1 : 0, weight: 1,
                            userAnswer: selectedSet.joined(separator: ", "),
                            correctAnswer: key.map { keyDisplay($0) } ?? "",
                            userTokens: selectedSet,
                            correctTokens: key?.strings ?? []))
                        handledMC2.insert(qid)
                    }
                }
            }
        }
        for qid in exam.questionOrder where !handledMC2.contains(qid) {
            guard let key = exam.answerKey[qid] else { continue }
            let group = exam.group(for: qid)
            let userValues = answers[qid] ?? []
            let blankCount = exam.blankCount(for: qid)
            let isMultiBlank = blankCount > 1
            let userTokens: [String]
            let correct: Bool
            if isMultiBlank {
                userTokens = splitAnswerTokens(userValues)
                correct = compareTokenSets(userTokens, key.strings.map { normalizeToken($0) })
            } else {
                userTokens = userValues.flatMap { splitAnswerTokens($0) }
                // A single free-text value must stay one token even if it
                // contains commas (e.g. "60,000"); splitAnswerTokens only
                // splits letter lists, so this is safe.
                correct = compareAnswers(userTokens: userTokens, key: key)
            }
            results.append(QuestionResult(
                questionId: qid, displayNumber: exam.displayNumber(for: qid),
                type: group?.type ?? "unknown", isCorrect: correct,
                partialCorrect: correct ? 1 : 0, weight: 1,
                userAnswer: userValues.filter { !$0.isEmpty }.joined(separator: ", "),
                correctAnswer: keyDisplay(key),
                userTokens: userTokens, correctTokens: key.strings))
        }
        // Keep display order.
        let order = Dictionary(uniqueKeysWithValues: exam.questionOrder.enumerated().map { ($1, $0) })
        return results.sorted { (order[$0.questionId] ?? 0) < (order[$1.questionId] ?? 0) }
    }
}
