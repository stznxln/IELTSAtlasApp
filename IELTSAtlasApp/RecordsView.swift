import SwiftUI

/// Tab 2 — practice records. The records page itself (statistics, trends,
/// heatmap, history list, export) is the site's own view, shown inside a
/// SiteWebView that navigates straight to it after loading.
struct RecordsView: View {
    var body: some View {
        NavigationStack {
            SiteWebView(navigateJS: SiteNav.records)
                .navigationTitle("练习记录")
                .navigationBarTitleDisplayMode(.inline)
        }
    }
}
