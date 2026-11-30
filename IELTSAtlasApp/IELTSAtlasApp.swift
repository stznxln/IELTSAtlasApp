// IELTSAtlasApp.swift — app entry. 100% native SwiftUI, no embedded browser.
import SwiftUI

@main
struct IELTSAtlasApp: App {
    // The folder manager first: RecordStore reads its directory when
    // it loads, so the bookmark must be resolved before that.
    @StateObject private var dataFolderManager = DataFolderManager.shared
    @StateObject private var dataStore = DataStore()
    @StateObject private var recordStore = RecordStore()
    @StateObject private var dictionaryStore = DictionaryStore()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(dataFolderManager)
                .environmentObject(dataStore)
                .environmentObject(recordStore)
                .environmentObject(dictionaryStore)
                .onAppear { dataStore.load(); dictionaryStore.load() }
        }
    }
}
