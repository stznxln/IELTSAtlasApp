// IELTSAtlasApp.swift — app entry. 100% native SwiftUI, no embedded browser.
import SwiftUI
import UIKit

/// A hosting controller that never hides the status bar. SwiftUI's
/// .statusBar(hidden: false) did not bring the status bar back in
/// landscape, so the app's root controller overrides
/// prefersStatusBarHidden directly at the UIKit level. This is the only
/// change to the app entry: the ContentView and its environment objects
/// are the same as before.
final class StatusBarVisibleHostingController<Content: View>: UIHostingController<Content> {
    override var prefersStatusBarHidden: Bool { false }
}

/// Root view that hosts the whole app inside the status-bar-visible
/// hosting controller.
struct StatusBarRootView<Content: View>: UIViewControllerRepresentable {
    let content: Content

    func makeUIViewController(context: Context) -> StatusBarVisibleHostingController<Content> {
        StatusBarVisibleHostingController(rootView: content)
    }

    func updateUIViewController(_ uiViewController: StatusBarVisibleHostingController<Content>, context: Context) {
        uiViewController.rootView = content
    }
}

@main
struct IELTSAtlasApp: App {
    @StateObject private var dataStore = DataStore()
    @StateObject private var recordStore = RecordStore()
    @StateObject private var dictionaryStore = DictionaryStore()

    var body: some Scene {
        WindowGroup {
            StatusBarRootView(content:
                ContentView()
                    .environmentObject(dataStore)
                    .environmentObject(recordStore)
                    .environmentObject(dictionaryStore)
                    .onAppear { dataStore.load(); dictionaryStore.load() }
            )
        }
    }
}
