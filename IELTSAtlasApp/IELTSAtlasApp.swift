// IELTSAtlasApp.swift — app entry. 100% native SwiftUI, no embedded browser.
import SwiftUI

@main
struct IELTSAtlasApp: App {
    @StateObject private var dataStore = DataStore()
    @StateObject private var recordStore = RecordStore()
    @StateObject private var dictionaryStore = DictionaryStore()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(dataStore)
                .environmentObject(recordStore)
                .environmentObject(dictionaryStore)
                .onAppear { dataStore.load(); dictionaryStore.load() }
        }
    }
}
