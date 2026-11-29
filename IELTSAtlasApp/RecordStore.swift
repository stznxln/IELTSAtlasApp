// RecordStore.swift — local practice history as one JSON file in
// Application Support. No SwiftData, no cloud, no network.
import Foundation
import Combine

final class RecordStore: ObservableObject {
    @Published private(set) var records: [PracticeRecord] = []

    private var fileURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("IELTSAtlasRecords.json")
    }

    init() { load() }

    func load() {
        guard let data = try? Data(contentsOf: fileURL) else { records = []; return }
        records = (try? JSONDecoder().decode([PracticeRecord].self, from: data)) ?? []
        records.sort { $0.date > $1.date }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(records) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    func add(_ record: PracticeRecord) {
        records.removeAll { $0.id == record.id }
        records.insert(record, at: 0)
        save()
    }

    func bestScore(for examId: String) -> PracticeRecord? {
        records.filter { $0.examId == examId }.max { $0.accuracy < $1.accuracy }
    }

    func hasPractised(_ examId: String) -> Bool {
        records.contains { $0.examId == examId }
    }

    var practisedExamIds: Set<String> { Set(records.map { $0.examId }) }

    func clearAll() {
        records = []
        save()
    }

    /// Import records from JSON data, merging by id (no duplicates).
    /// Returns the number of new records added.
    @discardableResult
    func importRecords(from data: Data) -> Int {
        guard let incoming = try? JSONDecoder().decode([PracticeRecord].self, from: data) else { return 0 }
        let existing = Set(records.map { $0.id })
        let fresh = incoming.filter { !existing.contains($0.id) }
        records.append(contentsOf: fresh)
        records.sort { $0.date > $1.date }
        save()
        return fresh.count
    }

    func exportData() -> Data? { try? JSONEncoder().encode(records) }

    // MARK: - Statistics

    var overallAccuracy: Double {
        let total = records.reduce(0) { $0 + $1.total }
        let correct = records.reduce(0) { $0 + $1.correct }
        return total > 0 ? Double(correct) / Double(total) : 0
    }

    func accuracy(forCategory category: String) -> Double? {
        let subset = records.filter { $0.category == category }
        let total = subset.reduce(0) { $0 + $1.total }
        guard total > 0 else { return nil }
        return Double(subset.reduce(0) { $0 + $1.correct }) / Double(total)
    }

    /// Per-question-type accuracy across all records, weakest first.
    func accuracyByType() -> [(type: String, correct: Int, total: Int)] {
        var map: [String: (Int, Int)] = [:]
        for record in records {
            for result in record.results {
                var entry = map[result.type] ?? (0, 0)
                entry.0 += result.partialCorrect
                entry.1 += result.weight
                map[result.type] = entry
            }
        }
        return map.map { (type: $0.key, correct: $0.value.0, total: $0.value.1) }
            .sorted { Double($0.correct) / Double(max($0.total, 1)) < Double($1.correct) / Double(max($1.total, 1)) }
    }

    /// Accuracy trend: one point per record, oldest first.
    var trend: [(date: Date, accuracy: Double, title: String)] {
        records.reversed().map { ($0.date, $0.accuracy, $0.examTitle) }
    }
}
