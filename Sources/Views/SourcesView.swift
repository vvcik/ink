import SwiftUI
import UniformTypeIdentifiers

struct SourcesView: View {
    @EnvironmentObject private var store: LibraryStore
    @State private var showingImporter = false
    @State private var showingPasteImport = false
    @State private var pasteText = ""
    @State private var alertMessage: String? = nil

    var body: some View {
        NavigationStack {
            Group {
                if store.sources.isEmpty {
                    ContentUnavailableView {
                        Label("暂无书源", systemImage: "globe")
                    } description: {
                        Text("导入 Legado/阅读格式的书源 JSON 后即可搜索在线小说。香色 .xbs 加密书源需先转换成 JSON。")
                    } actions: {
                        Button("从文件导入") { showingImporter = true }
                            .buttonStyle(.borderedProminent)
                        Button("粘贴 JSON 导入") { showingPasteImport = true }
                            .buttonStyle(.bordered)
                    }
                } else {
                    List {
                        Section {
                            Text("共 \(store.sources.count) 个书源，\(store.enabledSourceCount) 个可搜索")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        Section {
                            ForEach(store.sources) { source in
                                sourceRow(source)
                            }
                        }
                    }
                }
            }
            .navigationTitle("书源")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Button {
                            showingImporter = true
                        } label: {
                            Label("从文件导入", systemImage: "folder")
                        }
                        Button {
                            showingPasteImport = true
                        } label: {
                            Label("粘贴 JSON 导入", systemImage: "doc.on.clipboard")
                        }
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("导入书源")
                }
            }
            .fileImporter(
                isPresented: $showingImporter,
                allowedContentTypes: [.json, .plainText, .text],
                allowsMultipleSelection: false
            ) { result in
                handleFileImport(result)
            }
            .sheet(isPresented: $showingPasteImport) {
                pasteImportSheet
            }
            .alert("提示", isPresented: alertBinding) {
                Button("好", role: .cancel) {}
            } message: {
                Text(alertMessage ?? "")
            }
        }
    }

    private var alertBinding: Binding<Bool> {
        Binding(
            get: { alertMessage != nil },
            set: { if !$0 { alertMessage = nil } }
        )
    }

    private func sourceRow(_ source: BookSource) -> some View {
        HStack(spacing: 12) {
            NavigationLink {
                SourceDetailView(sourceID: source.id)
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(source.name)
                        .lineLimit(1)
                    Text(source.url)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                    if !source.canSearch && source.enabled {
                        Text("缺少搜索规则，不可搜索")
                            .font(.caption2)
                            .foregroundColor(.orange)
                    }
                }
            }
            Toggle("", isOn: enabledBinding(for: source))
                .labelsHidden()
        }
        .swipeActions {
            Button(role: .destructive) {
                store.deleteSource(id: source.id)
            } label: {
                Label("删除", systemImage: "trash")
            }
        }
    }

    private func enabledBinding(for source: BookSource) -> Binding<Bool> {
        Binding(
            get: { store.sources.first { $0.id == source.id }?.enabled ?? false },
            set: { store.setSourceEnabled(id: source.id, enabled: $0) }
        )
    }

    private var pasteImportSheet: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                Text("粘贴 Legado/阅读书源 JSON（单个对象或数组）：")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                TextEditor(text: $pasteText)
                    .font(.system(.caption, design: .monospaced))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(Color.secondary.opacity(0.3))
                    )
            }
            .padding()
            .navigationTitle("粘贴导入")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showingPasteImport = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("导入") { importPastedText() }
                        .disabled(pasteText.trimmed.isEmpty)
                }
            }
        }
    }

    private func importPastedText() {
        do {
            let sources = try BookSourceImporter.parse(text: pasteText)
            let count = store.importSources(sources)
            pasteText = ""
            showingPasteImport = false
            alertMessage = "已导入 \(count) 个书源"
        } catch {
            alertMessage = "导入失败：\(error.localizedDescription)"
        }
    }

    private func handleFileImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            let accessing = url.startAccessingSecurityScopedResource()
            defer {
                if accessing { url.stopAccessingSecurityScopedResource() }
            }
            do {
                let data = try Data(contentsOf: url)
                let sources = try BookSourceImporter.parse(data: data)
                let count = store.importSources(sources)
                alertMessage = "已导入 \(count) 个书源"
            } catch {
                alertMessage = "导入失败：\(error.localizedDescription)"
            }
        case .failure(let error):
            alertMessage = "导入失败：\(error.localizedDescription)"
        }
    }
}

// MARK: - 书源详情 / 规则查看

struct SourceDetailView: View {
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss
    var sourceID: UUID
    @State private var showingDeleteConfirm = false

    private var source: BookSource? {
        store.sources.first { $0.id == sourceID }
    }

    var body: some View {
        Group {
            if let source {
                List {
                    Section("基本信息") {
                        LabeledContent("名称", value: source.name)
                        LabeledContent("地址", value: source.url)
                        Toggle("启用", isOn: enabledBinding)
                        LabeledContent("可搜索", value: source.canSearch ? "是" : "否")
                    }
                    Section("搜索规则") {
                        ruleRow("searchUrl", source.searchUrl)
                        ruleRow("bookList", source.ruleSearch?.bookList)
                        ruleRow("name", source.ruleSearch?.name)
                        ruleRow("author", source.ruleSearch?.author)
                        ruleRow("bookUrl", source.ruleSearch?.bookUrl)
                        ruleRow("coverUrl", source.ruleSearch?.coverUrl)
                        ruleRow("intro", source.ruleSearch?.intro)
                        ruleRow("lastChapter", source.ruleSearch?.lastChapter)
                    }
                    Section("目录规则") {
                        ruleRow("chapterList", source.ruleToc?.chapterList)
                        ruleRow("chapterName", source.ruleToc?.chapterName)
                        ruleRow("chapterUrl", source.ruleToc?.chapterUrl)
                        ruleRow("tocUrl", source.ruleBookInfo?.tocUrl)
                    }
                    Section("正文规则") {
                        ruleRow("content", source.ruleContent?.content)
                        ruleRow("nextContentUrl", source.ruleContent?.nextContentUrl)
                    }
                    if !source.rawJSON.isEmpty {
                        Section("原始 JSON") {
                            Text(source.rawJSON)
                                .font(.system(.caption2, design: .monospaced))
                                .textSelection(.enabled)
                        }
                    }
                    Section {
                        Button(role: .destructive) {
                            showingDeleteConfirm = true
                        } label: {
                            Label("删除书源", systemImage: "trash")
                        }
                    }
                }
                .navigationTitle(source.name)
                .navigationBarTitleDisplayMode(.inline)
            } else {
                ContentUnavailableView("书源不存在", systemImage: "globe")
            }
        }
        .confirmationDialog("确定删除该书源？", isPresented: $showingDeleteConfirm, titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                store.deleteSource(id: sourceID)
                dismiss()
            }
            Button("取消", role: .cancel) {}
        }
    }

    private var enabledBinding: Binding<Bool> {
        Binding(
            get: { source?.enabled ?? false },
            set: { store.setSourceEnabled(id: sourceID, enabled: $0) }
        )
    }

    @ViewBuilder
    private func ruleRow(_ name: String, _ value: String?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(name)
                .font(.caption)
                .foregroundColor(.secondary)
            Text(value?.isEmpty == false ? value ?? "" : "（未设置）")
                .font(.system(.footnote, design: .monospaced))
                .textSelection(.enabled)
        }
    }
}
