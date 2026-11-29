// ContentView.swift — TabView: 题库 / 套题 / 记录 / 我的.
import SwiftUI

/// Reading font size, set on the Profile （我的） page and applied to the
/// whole app via .dynamicTypeSize. Stored as a string in UserDefaults
/// (key "readingFontSize") so it survives restarts. The four steps map to
/// system Dynamic Type sizes, so every semantic font (.body, .headline,
/// …) and the question text views (which scale with the content size
/// category) grow or shrink together.
enum ReadingFontSize: String, CaseIterable, Identifiable {
    case small = "small"
    case standard = "large"
    case large = "xLarge"
    case extraLarge = "xxLarge"
    var id: String { rawValue }
    var label: String {
        switch self {
        case .small: return "小"
        case .standard: return "标准"
        case .large: return "大"
        case .extraLarge: return "特大"
        }
    }
    var dynamicTypeSize: DynamicTypeSize {
        switch self {
        case .small: return .small
        case .standard: return .large
        case .large: return .xLarge
        case .extraLarge: return .xxLarge
        }
    }
    static func from(rawValue: String) -> ReadingFontSize {
        ReadingFontSize(rawValue: rawValue) ?? .standard
    }
}

struct ContentView: View {
    @AppStorage("readingFontSize") private var fontSizeRaw: String = ReadingFontSize.standard.rawValue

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
        // The font size chosen on the Profile page.
        .dynamicTypeSize(ReadingFontSize.from(rawValue: fontSizeRaw).dynamicTypeSize)
        // Never hide the status bar: in landscape it must stay visible
        // with space reserved for it at the top.
        .statusBar(hidden: false)
    }
}
