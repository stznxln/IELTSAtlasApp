// DataFolderManager.swift — the folder where practice data lives.
// By default the three JSON files (records, single drafts, suite
// drafts) live in Application Support, as before. The user can pick
// another folder (e.g. one in iCloud Drive) so iCloud Drive syncs the
// files between devices; the files are moved there and RecordStore
// reads and writes from the chosen folder instead.
//
// iOS security-scoped folders — the part that was broken (v37 fix):
// A folder picked through UIDocumentPickerViewController comes back as
// a security-scoped URL. Apple's rule ("Providing access to
// directories", developer.apple.com/documentation/uikit/providing-access-to-directories):
// before you bookmark such a URL, or touch its contents, call
// startAccessingSecurityScopedResource(), and call
// stopAccessingSecurityScopedResource() when done. The old code
// created the bookmark without ever starting access, so bookmarkData
// failed and every switch reported "切换失败". The bookmark itself
// needs no special option on iOS: a bookmark made from a
// security-scoped URL resolves back into a security-scoped URL
// (Apple's iOS guide uses .minimalBookmark; .withSecurityScope is
// macOS-only). Every later read/write must again run inside
// start/stopAccessing — that is what withDataDirectory(_:) is for.
// Without it the switch would "succeed" but all reads/writes to the
// iCloud folder would silently fail and records would come back empty.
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
    /// when one is set, otherwise Application Support. The URL alone is
    /// not enough for a custom folder — file access must go through
    /// withDataDirectory(_:), which holds security-scoped access.
    var dataDirectory: URL {
        customFolderURL ?? defaultDirectory
    }

    /// The chosen folder, if one is saved, plus whether its bookmark
    /// has gone stale (folder moved or renamed since it was picked).
    private var customFolder: (url: URL, isStale: Bool)? {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }
        var isStale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &isStale) else { return nil }
        return (url, isStale)
    }

    private var customFolderURL: URL? { customFolder?.url }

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

    /// Run `work` with the data directory, holding security-scoped
    /// access to a custom folder for the duration. For the default
    /// folder (inside the sandbox) this is a plain call. A stale
    /// bookmark is refreshed while access is held.
    func withDataDirectory<T>(_ work: (URL) -> T) -> T {
        guard let (url, isStale) = customFolder else { return work(defaultDirectory) }
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        if accessing, isStale,
           let fresh = try? url.bookmarkData(options: [.minimalBookmark], includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(fresh, forKey: bookmarkKey)
        }
        return work(url)
    }

    /// Move the data files from `from` to `to`. A file already present
    /// in the destination is left alone — it is the copy another device
    /// already synced there; a file missing there is moved over.
    /// Holds security-scoped access to whichever side is a custom
    /// folder; for sandbox folders startAccessing is a harmless no-op.
    private func migrate(from: URL, to: URL) {
        let fm = FileManager.default
        let fromAccessing = from.startAccessingSecurityScopedResource()
        defer { if fromAccessing { from.stopAccessingSecurityScopedResource() } }
        let toAccessing = to.startAccessingSecurityScopedResource()
        defer { if toAccessing { to.stopAccessingSecurityScopedResource() } }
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
    /// files there and saves the bookmark. Returns nil on success, or
    /// a short reason on failure (shown in Profile).
    @discardableResult
    func useFolder(_ url: URL) -> String? {
        let oldDir = dataDirectory
        // The picked URL is security-scoped: access it BEFORE creating
        // the bookmark, or bookmarkData fails. (This missing call was
        // the whole "切换失败" bug.)
        guard url.startAccessingSecurityScopedResource() else {
            return "系统拒绝访问所选文件夹"
        }
        defer { url.stopAccessingSecurityScopedResource() }
        do {
            let bookmark = try url.bookmarkData(options: [.minimalBookmark], includingResourceValuesForKeys: nil, relativeTo: nil)
            UserDefaults.standard.set(bookmark, forKey: bookmarkKey)
        } catch {
            return "无法保存文件夹：\(error.localizedDescription)"
        }
        migrate(from: oldDir, to: url)
        refresh()
        return nil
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
