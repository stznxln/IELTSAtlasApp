// ContentView.swift — TabView: 题库 / 套题 / 记录 / 我的.
import SwiftUI

struct ContentView: View {
    var body: some View {
        TabView {
            LibraryView()
                .tabItem { Label("题库", systemImage: "books.vertical") }
            SuiteView()
                .tabItem { Label("套题", systemImage: "rectangle.stack") }
            RecordsView()
                .tabItem { Label("记录", systemImage: "chart.bar") }
            ProfileView()
                .tabItem { Label("我的", systemImage: "person") }
        }
        // Never hide the status bar: in landscape it must stay visible
        // with space reserved for it at the top.
        .statusBar(hidden: false)
    }
}
