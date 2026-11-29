// ProfileView.swift — About + records export / import / clear.
import SwiftUI
import UniformTypeIdentifiers

struct ProfileView: View {
    @EnvironmentObject private var recordStore: RecordStore
    @State private var showExporter = false
    @State private var showImporter = false
    @State private var showClearConfirm = false
    @State private var exportDocument: RecordsDocument?
    @State private var statusMessage: String?

    var body: some View {
        NavigationStack {
            List {
                Section("关于") {
                    LabeledContent("应用", value: "IELTS Atlas（原生版）")
                    LabeledContent("数据版本", value: "0.6.3")
                    LabeledContent("数据来源", value: "sallowayma-git/IELTS-practice v0.6.3.2")
                    LabeledContent("许可证", value: "GPL-3.0")
                    Text("本题库仅供个人学习使用，请勿公开传播。")
                        .font(.caption).foregroundColor(.secondary)
                    Text("本应用为 100% 原生 SwiftUI 实现，运行时不联网、不加载任何网页内容。")
                        .font(.caption).foregroundColor(.secondary)
                }
                Section("练习记录") {
                    Text("共 \(recordStore.records.count) 条记录")
                    Button("导出记录（JSON）") {
                        if let data = recordStore.exportData() {
                            exportDocument = RecordsDocument(data: data)
                            showExporter = true
                        }
                    }
                    Button("导入记录（JSON，按记录 id 合并，不重复）") { showImporter = true }
                    Button("清空全部记录", role: .destructive) { showClearConfirm = true }
                    if let message = statusMessage {
                        Text(message).font(.caption).foregroundColor(.secondary)
                    }
                }
                Section("说明") {
                    Text("不含听力（上游听力为空壳），不含 PDF 功能。计时：单篇 60 分钟倒计时，到时可继续作答；套题三篇共享 60 分钟，到时自动提交当前篇。")
                        .font(.caption).foregroundColor(.secondary)
                }
            }
            .navigationTitle("我的")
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
