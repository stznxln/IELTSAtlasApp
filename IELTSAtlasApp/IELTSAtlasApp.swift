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
    /// Do not forward status-bar visibility to a child controller (the
    /// TabView / NavigationStack chain): the system would then ask the
    /// deepest controller, whose SwiftUI .statusBar preference did not
    /// bring the bar back in landscape. Returning nil makes the system
    /// use this controller's own prefersStatusBarHidden (false) instead.
    override var childForStatusBarHidden: UIViewController? { nil }
    /// Re-ask for the status bar whenever the interface rotates: the
    /// system can otherwise keep the landscape (compact-height) decision
    /// it made at launch, even though prefersStatusBarHidden is false.
    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate(alongsideTransition: { _ in
            self.setNeedsStatusBarAppearanceUpdate()
        })
    }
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
            // The status-bar preference must also be set on this outermost
            // view: the root hosting controller reads it from here, and the
            // TabView / NavigationStack chain below can otherwise leave
            // the bar hidden in landscape.
            .statusBar(hidden: false)
        }
    }
}
