// ProfileView.swift — About + records export / import / clear.
import SwiftUI
import UniformTypeIdentifiers

struct ProfileView: View {
    @EnvironmentObject private var recordStore: RecordStore
    @EnvironmentObject private var dataFolderManager: DataFolderManager
    @State private var showExporter = false
    @State private var showImporter = false
    @State private var showClearConfirm = false
    @State private var showFolderPicker = false
    @State private var exportDocument: RecordsDocument?
    @State private var statusMessage: String?
    @State private var folderMessage: String?
    @AppStorage("readingFontSize") private var fontSizeRaw: String = ReadingFontSize.standard.rawValue

    /// Binding for the font-size picker (the stored value is a string).
    private var fontSizeBinding: Binding<ReadingFontSize> {
        Binding(
            get: { ReadingFontSize.from(rawValue: fontSizeRaw) },
            set: { fontSizeRaw = $0.rawValue }
        )
    }

    var body: some View {
        NavigationStack {
            List {
                Section("关于") {
                    LabeledContent("应用", value: "IELTS Atlas（原生版）")
                    Text("本题库仅供个人学习使用，请勿公开传播。")
                        .font(.caption).foregroundColor(.secondary)
                }
                Section("阅读设置") {
                    Picker("字体大小", selection: fontSizeBinding) {
                        ForEach(ReadingFontSize.allCases) { size in
                            Text(size.label).tag(size)
                        }
                    }
                    .pickerStyle(.segmented)
                    Text("调整文章与题目的字号，立即生效。")
                        .font(.caption).foregroundColor(.secondary)
                }
                Section("练习记录") {
                    Text("共 \(recordStore.records.count) 条记录")
                    Button("导出记录") {
                        if let data = recordStore.exportData() {
                            exportDocument = RecordsDocument(data: data)
                            showExporter = true
                        }
                    }
                    Button("导入记录") { showImporter = true }
                    Button("清空全部记录", role: .destructive) { showClearConfirm = true }
                    if let message = statusMessage {
                        Text(message).font(.caption).foregroundColor(.secondary)
                    }
                }
                Section("存档文件夹") {
                    LabeledContent("当前位置", value: dataFolderManager.folderName)
                    Button("选择文件夹") { showFolderPicker = true }
                    if dataFolderManager.isCustomFolder {
                        Button("恢复默认位置", role: .destructive) {
                            dataFolderManager.restoreDefault()
                            recordStore.reload()
                            folderMessage = "已恢复到 App 默认位置，数据已搬回。"
                        }
                    }
                    Text("选一个 iCloud 云盘里的文件夹，记录和草稿会存在那里，iCloud 云盘会在设备之间同步。默认是 App 自己的位置，不选就和以前一样。")
                        .font(.caption).foregroundColor(.secondary)
                    if let message = folderMessage {
                        Text(message).font(.caption).foregroundColor(.secondary)
                    }
                }
                Section("说明") {
                    Text("计时：单篇正向计时，从 00:00 开始，超过 20 分钟时间变红；套题三篇共享 60 分钟倒计时，到时自动提交当前篇。")
                        .font(.caption).foregroundColor(.secondary)
                }
            }
            .navigationTitle("我的")
            // Inline, not large: a large title pushes the list far
            // down. All four tabs use inline titles, so their
            // content starts at the same height.
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $showFolderPicker) {
                FolderPicker { url in
                    showFolderPicker = false
                    if let error = dataFolderManager.useFolder(url) {
                        folderMessage = "切换失败：\(error)"
                    } else {
                        recordStore.reload()
                        folderMessage = "已切换到“\(dataFolderManager.folderName)”，数据已搬过去。"
                    }
                } onCancel: {
                    showFolderPicker = false
                }
            }
            .fileExporter(isPresented: $showExporter, document: exportDocument, contentType: .json,
                          defaultFilename: "IELTSAtlasRecords") { result in
                if case .failure(let error) = result { statusMessage = "导出失败：\(error.localizedDescription)" }
                else { statusMessage = "已导出。" }
            }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json]) { result in
                switch result {
                case .success(let url):
                    guard url.startAccessingSecurityScopedResource() else { return }
                    defer { url.stopAccessingSecurityScopedResource() }
                    if let data = try? Data(contentsOf: url) {
                        let added = recordStore.importRecords(from: data)
                        statusMessage = "已导入 \(added) 条新记录。"
                    } else { statusMessage = "读取文件失败。" }
                case .failure(let error):
                    statusMessage = "导入失败：\(error.localizedDescription)"
                }
            }
            .alert("清空全部记录？", isPresented: $showClearConfirm) {
                Button("清空", role: .destructive) { recordStore.clearAll(); statusMessage = "已清空。" }
                Button("取消", role: .cancel) {}
            } message: {
                Text("此操作不可恢复。")
            }
        }
    }
}

struct RecordsDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
