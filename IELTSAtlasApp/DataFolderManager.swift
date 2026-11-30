// DataFolderManager.swift — the folder where practice data lives.
// By default the three JSON files (records, single drafts, suite
// drafts) live in Application Support, as before. The user can pick
// another folder (e.g. one in iCloud Drive) so iCloud Drive syncs the
// files between devices; the files are moved there and RecordStore
// reads and writes from the chosen folder instead. The choice is kept
// as a plain bookmark in UserDefaults: on iOS a folder picked through
// the document picker already carries access, so no security-scope
// option is needed when saving the bookmark — that option is macOS
// only and does not compile for iOS.
import Foundation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

final class DataFolderManager: ObservableObject {
    static let shared = DataFolderManager()

    /// The three data files RecordStore keeps. Defined here so the
    /// migration moves exactly the files RecordStore reads.
    static let dataFileNames = [
        "IELTSAtlasRecords.json",
        "IELTSAtlasSingleDrafts.json",
        "IELTSAtlasSuiteDrafts.json",
    ]

    private let bookmarkKey = "dataFolderBookmark"

    @Published private(set) var folderName: String = "App 默认位置"
    @Published private(set) var isCustomFolder: Bool = false

    private var defaultDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
    }

    /// The directory RecordStore reads and writes. The chosen folder
    /// when one is set, otherwise Application Support.
    var dataDirectory: URL {
        customFolderURL ?? defaultDirectory
    }

    private var customFolderURL: URL? {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }
        var isStale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &isStale) else { return nil }
        if isStale, let fresh = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(fresh, forKey: bookmarkKey)
        }
        return url
    }

    init() { refresh() }

    private func refresh() {
        if let url = customFolderURL {
            folderName = url.lastPathComponent
            isCustomFolder = true
        } else {
            folderName = "App 默认位置"
            isCustomFolder = false
        }
    }

    /// Move the data files from `from` to `to`. A file already present
    /// in the destination is left alone — it is the copy another device
    /// already synced there; a file missing there is moved over.
    private func migrate(from: URL, to: URL) {
        let fm = FileManager.default
        try? fm.createDirectory(at: to, withIntermediateDirectories: true)
        for name in Self.dataFileNames {
            let src = from.appendingPathComponent(name)
            let dst = to.appendingPathComponent(name)
            guard fm.fileExists(atPath: src.path) else { continue }
            guard !fm.fileExists(atPath: dst.path) else { continue }
            try? fm.moveItem(at: src, to: dst)
        }
    }

    /// Point the data at a folder the user picked. Moves the current
    /// files there and saves the bookmark. Returns false when the
    /// bookmark could not be saved.
    @discardableResult
    func useFolder(_ url: URL) -> Bool {
        let oldDir = dataDirectory
        guard let bookmark = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) else { return false }
        UserDefaults.standard.set(bookmark, forKey: bookmarkKey)
        migrate(from: oldDir, to: url)
        refresh()
        return true
    }

    /// Go back to Application Support. Moves the files back and clears
    /// the bookmark.
    func restoreDefault() {
        let oldDir = dataDirectory
        UserDefaults.standard.removeObject(forKey: bookmarkKey)
        migrate(from: oldDir, to: defaultDirectory)
        refresh()
    }
}

/// A document picker that lets the user choose a FOLDER. Presented as
/// a sheet from ProfileView; the picked folder URL is handed back
/// through onPick. `asCopy: false` returns the real folder (not a
/// copy), so the data written there is the data iCloud Drive syncs.
struct FolderPicker: UIViewControllerRepresentable {
    var onPick: (URL) -> Void
    var onCancel: () -> Void

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
        picker.delegate = context.coordinator
        picker.allowsMultipleSelection = false
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let parent: FolderPicker
        init(_ parent: FolderPicker) { self.parent = parent }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if let url = urls.first { parent.onPick(url) }
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            parent.onCancel()
        }
    }
}
