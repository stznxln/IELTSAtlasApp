// RecordStore.swift — local practice history as JSON files in the
// data folder (Application Support by default, or a folder the user
// picked in Profile, e.g. in iCloud Drive). No SwiftData, no cloud,
// no network — the folder itself is what syncs.
import Foundation
import Combine

final class RecordStore: ObservableObject {
    @Published private(set) var records: [PracticeRecord] = []
    /// Unfinished single readings, keyed by examId. Saved when the reader
    /// leaves without submitting; cleared when that exam is submitted.
    @Published private(set) var singleDrafts: [String: SingleDraft] = [:]
    /// Unfinished suites, keyed by sessionId. Saved when the reader leaves
    /// without finishing the suite; cleared when the suite is submitted.
    @Published private(set) var suiteDrafts: [String: SuiteDraft] = [:]

    /// Read one data file from the current data folder. The read runs
    /// inside DataFolderManager.withDataDirectory, which holds
    /// security-scoped access when the folder is a user-picked one
    /// (e.g. in iCloud Drive) — without that, reads outside the
    /// sandbox silently fail and records come back empty.
    private func readData(named name: String) -> Data? {
        DataFolderManager.shared.withDataDirectory { dir in
            try? Data(contentsOf: dir.appendingPathComponent(name))
        }
    }

    /// Write one data file into the current data folder, same scoped
    /// access as readData.
    private func writeData(_ data: Data, named name: String) {
        DataFolderManager.shared.withDataDirectory { dir in
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? data.write(to: dir.appendingPathComponent(name), options: .atomic)
        }
    }

    init() { load(); loadDrafts() }

    /// Re-read everything from the current data folder (after the
    /// folder was switched in Profile, so the screen shows the new
    /// folder's records and drafts instead of stale in-memory ones).
    func reload() {
        load()
        loadDrafts()
    }

    func load() {
        guard let data = readData(named: "IELTSAtlasRecords.json") else { records = []; return }
        records = (try? JSONDecoder().decode([PracticeRecord].self, from: data)) ?? []
        records.sort { $0.date > $1.date }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(records) {
            writeData(data, named: "IELTSAtlasRecords.json")
        }
    }

    // MARK: - Drafts

    private func loadDrafts() {
        if let data = readData(named: "IELTSAtlasSingleDrafts.json"),
           let decoded = try? JSONDecoder().decode([String: SingleDraft].self, from: data) {
            singleDrafts = decoded
        } else {
            singleDrafts = [:]
        }
        if let data = readData(named: "IELTSAtlasSuiteDrafts.json"),
           let decoded = try? JSONDecoder().decode([String: SuiteDraft].self, from: data) {
            suiteDrafts = decoded
        } else {
            suiteDrafts = [:]
        }
    }

    private func saveSingleDrafts() {
        if let data = try? JSONEncoder().encode(singleDrafts) {
            writeData(data, named: "IELTSAtlasSingleDrafts.json")
        }
    }

    private func saveSuiteDrafts() {
        if let data = try? JSONEncoder().encode(suiteDrafts) {
            writeData(data, named: "IELTSAtlasSuiteDrafts.json")
        }
    }

    func saveSingleDraft(_ draft: SingleDraft) {
        singleDrafts[draft.examId] = draft
        saveSingleDrafts()
    }

    func clearSingleDraft(examId: String) {
        singleDrafts.removeValue(forKey: examId)
        saveSingleDrafts()
    }

    func singleDraft(for examId: String) -> SingleDraft? { singleDrafts[examId] }

    func saveSuiteDraft(_ draft: SuiteDraft) {
        suiteDrafts[draft.sessionId] = draft
        saveSuiteDrafts()
    }

    func clearSuiteDraft(sessionId: String) {
        suiteDrafts.removeValue(forKey: sessionId)
        saveSuiteDrafts()
    }

    var sortedSuiteDrafts: [SuiteDraft] {
        suiteDrafts.values.sorted { $0.date > $1.date }
    }

    var suiteRecords: [PracticeRecord] {
        records.filter { $0.mode == "suite" }
    }

    func add(_ record: PracticeRecord) {
        records.removeAll { $0.id == record.id }
        records.insert(record, at: 0)
        save()
    }

    /// Delete one record by id (swipe-to-delete in the history and in
    /// the suite tab). Also drops the suite draft with the same id, if
    /// one exists, so a deleted suite leaves nothing behind.
    func deleteRecord(id: String) {
        records.removeAll { $0.id == id }
        save()
        if suiteDrafts[id] != nil {
            suiteDrafts.removeValue(forKey: id)
            saveSuiteDrafts()
        }
    }

    /// Discard an unfinished suite draft (swipe-to-delete in the suite
    /// tab). A draft is not a submitted record, so it has no entry in
    /// `records` — only the draft file is cleared.
    func deleteSuiteDraft(sessionId: String) {
        guard suiteDrafts[sessionId] != nil else { return }
        suiteDrafts.removeValue(forKey: sessionId)
        saveSuiteDrafts()
    }

    func bestScore(for examId: String) -> PracticeRecord? {
        records.filter { $0.examId == examId }.max { $0.accuracy < $1.accuracy }
    }

    /// The most recent submitted record for an exam, if it was ever
    /// submitted (records are kept newest first).
    func latestRecord(for examId: String) -> PracticeRecord? {
        records.first { $0.examId == examId }
    }

    func hasPractised(_ examId: String) -> Bool {
        records.contains { $0.examId == examId }
    }

    var practisedExamIds: Set<String> { Set(records.map { $0.examId }) }

    /// Clear everything: submitted records AND unfinished drafts.
    /// Previously only `records` was cleared, so unfinished suites
    /// (kept in suiteDrafts) still showed in the suite tab's 套题记录
    /// after "清空全部记录", which looked like the suite records
    /// had not been cleared.
    func clearAll() {
        records = []
        save()
        singleDrafts = [:]
        saveSingleDrafts()
        suiteDrafts = [:]
        saveSuiteDrafts()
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

    func accuracy(forCategory category: String) -> Double? {
        accuracy(forCategory: category, in: records)
    }

    /// The same, but over a given slice of records (the trend range):
    /// the P1/P2/P3 rows in the trend follow the selected range.
    func accuracy(forCategory category: String, in slice: [PracticeRecord]) -> Double? {
        let subset = slice.filter { $0.category == category }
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
