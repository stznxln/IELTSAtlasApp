import SwiftUI

/// Tab 3 — profile. Native list; the learning tools and data management
/// open the site's own pages in a sheet (labelled honestly as web pages).
struct ProfileView: View {
    private enum Sheet: String, Identifiable {
        case vocab
        case memorize
        case achievements
        case settings

        var id: String { rawValue }

        var title: String {
            switch self {
            case .vocab: return "词汇练习"
            case .memorize: return "阅读背题"
            case .achievements: return "成就"
            case .settings: return "备份与导出"
            }
        }

        var navigateJS: String {
            switch self {
            case .vocab: return SiteNav.vocab
            case .memorize: return SiteNav.memorize
            case .achievements: return SiteNav.achievements
            case .settings: return SiteNav.settings
            }
        }
    }

    @State private var sheet: Sheet?

    var body: some View {
        NavigationStack {
            List {
                Section("学习") {
                    Button(action: { sheet = .vocab }) {
                        ProfileRow(
                            icon: "brain.head.profile",
                            title: "词汇练习",
                            subtitle: "SM-2 记忆算法，随时继续"
                        )
                    }
                    Button(action: { sheet = .memorize }) {
                        ProfileRow(
                            icon: "book.pages",
                            title: "阅读背题",
                            subtitle: "查看答案、解析与定位高亮"
                        )
                    }
                    Button(action: { sheet = .achievements }) {
                        ProfileRow(
                            icon: "trophy",
                            title: "成就",
                            subtitle: "已解锁的徽章和荣誉"
                        )
                    }
                }

                Section("数据") {
                    Button(action: { sheet = .settings }) {
                        ProfileRow(
                            icon: "externaldrive",
                            title: "备份与导出",
                            subtitle: "在设置页中备份、导出或导入数据"
                        )
                    }
                }

                Section("关于") {
                    HStack {
                        Text("版本")
                        Spacer()
                        Text("0.6.3（IELTS Atlas v0.6.3.2）")
                            .foregroundColor(.secondary)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("题库与练习来自 sallowayma-git/IELTS-practice（GPL-3.0）。")
                        Text("仅限个人自学使用，请勿公开分发或出售。")
                            .foregroundColor(.secondary)
                    }
                    .font(.subheadline)
                }
            }
            .navigationTitle("我的")
            .sheet(item: $sheet) { item in
                NavigationStack {
                    SiteWebView(navigateJS: item.navigateJS)
                        .navigationTitle(item.title)
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("完成") { sheet = nil }
                            }
                        }
                }
            }
        }
    }
}

private struct ProfileRow: View {
    let icon: String
    let title: String
    let subtitle: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 18))
                .foregroundColor(.blue)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body)
                    .foregroundColor(.primary)
                Text(subtitle)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundColor(.secondary)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}
