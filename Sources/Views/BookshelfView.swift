import SwiftUI
import UniformTypeIdentifiers

struct BookshelfView: View {
    @EnvironmentObject private var store: LibraryStore
    @AppStorage("bookshelfLayout") private var layout: String = "grid"
    @State private var showingImporter = false
    /// 左上角齿轮打开设置页（全屏淡入，含全部设置项与 WebDAV 云同步）
    @State private var showingSettings = false
    /// 点书直接进阅读器（全屏呈现，恢复上次章节/页码），不经详情页
    @State private var readingTarget: ReaderTarget? = nil
    @State private var alertMessage: String? = nil
    /// 长按「编辑书名/作者」正在编辑的书与输入框内容
    @State private var editingBook: Book? = nil
    @State private var editTitle: String = ""
    @State private var editAuthor: String = ""
    @State private var isImporting = false
    /// 导入批次号：看门狗与完成回调靠它对齐，避免旧批次误复位新批次
    @State private var importGeneration = 0

    /// 可选文件类型：TXT / EPUB 优先，.data 兜底（微信/网盘的 txt 常被标成 data）
    private static var importContentTypes: [UTType] {
        var types: [UTType] = [.plainText, .text]
        if let epub = UTType(filenameExtension: "epub") {
            types.append(epub)
        }
        types.append(.data)
        return types
    }

    var body: some View {
        NavigationStack {
            Group {
                if store.books.isEmpty {
                    emptyState
                } else {
                    ScrollView {
                        Group {
                            if layout == "grid" {
                                gridView
                            } else {
                                listView
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                        .padding(.bottom, 16)
                    }
                }
            }
            .navigationTitle("书架")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        openSettings()
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("设置")
                }
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button {
                        layout = layout == "grid" ? "list" : "grid"
                    } label: {
                        Image(systemName: layout == "grid" ? "list.bullet" : "square.grid.2x2")
                    }
                    .accessibilityLabel("切换布局")
                    Button {
                        startPickingFiles()
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("导入小说")
                }
            }
        }
        // 选择器 / alert / 遮罩都在 NavigationStack 外层同级挂载，
        // 避免呈现层级冲突导致选完文件没反应、报错弹窗不显示。
        .fullScreenCover(item: $readingTarget) { target in
            ReaderView(
                bookID: target.bookID,
                startChapterIndex: target.chapterIndex,
                startPageIndex: target.pageIndex,
                // 打开时已用无动画事务呈现，阅读页立即淡入
                presentationAnimated: false
            )
        }
        .fullScreenCover(isPresented: $showingSettings) {
            SettingsView()
        }
        .sheet(isPresented: $showingImporter) {
            DocumentPickerView(contentTypes: Self.importContentTypes) { urls in
                showingImporter = false
                if urls.isEmpty {
                    // 用户取消：不打扰
                    return
                }
                importURLs(urls, cleanupCopies: true)
            }
            .ignoresSafeArea()
        }
        .alert("提示", isPresented: alertBinding) {
            Button("好", role: .cancel) {}
        } message: {
            Text(alertMessage ?? "")
        }
        .alert("编辑书名/作者", isPresented: editingBinding) {
            TextField("书名", text: $editTitle)
            TextField("作者（可空）", text: $editAuthor)
            Button("取消", role: .cancel) {
                editingBook = nil
            }
            Button("保存") {
                saveBookMetadata()
            }
        } message: {
            Text("书名不能为空，作者可空。")
        }
        .overlay {
            if isImporting {
                importingOverlay
            }
        }
        .onAppear {
            // 空闲时预热最近读的书的章节缓存（两千多章 JSON 解码较重），
            // 点开时不再同步解码卡住淡入首帧
            if let recent = store.books
                .filter({ $0.lastReadAt != nil })
                .max(by: { ($0.lastReadAt ?? .distantPast) < ($1.lastReadAt ?? .distantPast) }) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    _ = store.chapters(for: recent.id)
                }
            }
        }
        .onOpenURL { url in
            // 在「文件」等 App 里「用 ink 打开」TXT / EPUB 时走这里
            importURLs([url], cleanupCopies: false)
        }
    }

    /// 左上角齿轮打开设置：无动画事务呈现，关掉系统从下往上滑入，
    /// 改由设置页淡入（关闭在 SettingsView 内淡出后 dismiss）。
    private func openSettings() {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            showingSettings = true
        }
    }

    private func startPickingFiles() {
        if isImporting {
            alertMessage = "正在导入上一批文件，请稍候"
            return
        }
        showingImporter = true
    }

    private var importingOverlay: some View {
        ZStack {
            Color.black.opacity(0.25)
                .ignoresSafeArea()
            VStack(spacing: 12) {
                ProgressView()
                Text("正在导入…")
                    .font(.subheadline)
            }
            .padding(24)
            .background(.regularMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 14))
        }
    }

    private var alertBinding: Binding<Bool> {
        Binding(
            get: { alertMessage != nil },
            set: { if !$0 { alertMessage = nil } }
        )
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "books.vertical")
                .font(.title2)
                .foregroundColor(.secondary)
            Text("书架是空的")
                .font(.subheadline)
                .foregroundColor(.secondary)
            Text("点右上角 + 导入 TXT / EPUB")
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var gridView: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 96), spacing: 16)],
            spacing: 20
        ) {
            ForEach(store.books) { book in
                Button {
                    openBook(book)
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        BookCoverView(
                            title: book.title,
                            colorIndex: book.coverColorIndex,
                            width: 96,
                            height: 134
                        )
                        Text(book.title)
                            .font(.subheadline)
                            .foregroundColor(.primary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Text(book.progressPercentText)
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    .frame(width: 96, alignment: .leading)
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button {
                        startEditing(book)
                    } label: {
                        Label("编辑书名/作者", systemImage: "pencil")
                    }
                    Button(role: .destructive) {
                        store.deleteBook(book)
                    } label: {
                        Label("删除", systemImage: "trash")
                    }
                }
            }
        }
    }

    private var listView: some View {
        LazyVStack(spacing: 0) {
            ForEach(store.books) { book in
                Button {
                    openBook(book)
                } label: {
                    HStack(spacing: 12) {
                        BookCoverView(
                            title: book.title,
                            colorIndex: book.coverColorIndex,
                            width: 48,
                            height: 67
                        )
                        VStack(alignment: .leading, spacing: 4) {
                            Text(book.title)
                                .font(.body)
                                .foregroundColor(.primary)
                                .lineLimit(1)
                            Text(bookMeta(book))
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                            ProgressView(value: book.progressFraction)
                        }
                        Text(book.progressPercentText)
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    .padding(.vertical, 8)
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button {
                        startEditing(book)
                    } label: {
                        Label("编辑书名/作者", systemImage: "pencil")
                    }
                    Button(role: .destructive) {
                        store.deleteBook(book)
                    } label: {
                        Label("删除", systemImage: "trash")
                    }
                }
                Divider()
            }
        }
    }

    private var editingBinding: Binding<Bool> {
        Binding(
            get: { editingBook != nil },
            set: { if !$0 { editingBook = nil } }
        )
    }

    private func startEditing(_ book: Book) {
        editTitle = book.title
        editAuthor = book.author
        editingBook = book
    }

    private func saveBookMetadata() {
        guard let book = editingBook else { return }
        editingBook = nil
        if editTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            // 等编辑弹窗收起再提示，避免呈现冲突被吞
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 400_000_000)
                alertMessage = "书名不能为空，未保存"
            }
            return
        }
        store.updateBookMetadata(bookID: book.id, title: editTitle, author: editAuthor)
    }

    /// 点书直接阅读：恢复上次章节与页码。
    /// 无动画事务呈现，关掉系统从下往上滑入，改由阅读页淡入。
    private func openBook(_ book: Book) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            readingTarget = ReaderTarget(
                bookID: book.id,
                chapterIndex: book.lastReadChapterIndex,
                pageIndex: book.lastReadPageIndex
            )
        }
    }

    private func bookMeta(_ book: Book) -> String {
        var parts: [String] = []
        if !book.author.isEmpty { parts.append(book.author) }
        parts.append("共 \(book.totalChapters) 章")
        return parts.joined(separator: " · ")
    }

    /// 导入一批文件。任一步失败都弹 alert 说明阶段与原因，绝不静默；
    /// 遮罩有看门狗兜底复位，不会永久挡住界面。
    /// - cleanupCopies: 选择器 asCopy 拷贝进沙盒的文件，导入完删掉省空间；
    ///   onOpenURL 的原地文件不能删。
    private func importURLs(_ urls: [URL], cleanupCopies: Bool) {
        guard !urls.isEmpty else {
            alertMessage = "没有选到文件，请重新选择"
            return
        }
        guard !isImporting else {
            alertMessage = "正在导入上一批文件，请稍候再试"
            return
        }
        isImporting = true
        importGeneration += 1
        let generation = importGeneration

        // 看门狗：超过 3 分钟还没完成，先撤遮罩并提示，
        // 后台任务继续跑，完成时仍会入库并弹结果。
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 180_000_000_000)
            if isImporting && importGeneration == generation {
                isImporting = false
                alertMessage = "导入耗时较长，已转入后台继续，完成后会再提示"
            }
        }

        Task { @MainActor in
            // 读取 + 解码 + 切章在后台做，避免大文件卡住界面
            let results = await Task.detached(priority: .userInitiated) {
                urls.map { url -> ImportOutcome in
                    do {
                        return ImportOutcome(book: try BookImporter.importBook(url: url), errorMessage: nil)
                    } catch {
                        return ImportOutcome(book: nil, errorMessage: error.localizedDescription)
                    }
                }
            }.value

            if cleanupCopies {
                for url in urls {
                    try? FileManager.default.removeItem(at: url)
                }
            }

            var importedTitles: [String] = []
            var failures: [String] = []
            for (url, outcome) in zip(urls, results) {
                if let imported = outcome.book {
                    if imported.chapters.isEmpty {
                        failures.append("《\(imported.title)》没有可读内容")
                    } else if store.addBook(
                        title: imported.title,
                        author: imported.author,
                        chapters: imported.chapters
                    ) {
                        importedTitles.append("《\(imported.title)》\(imported.chapters.count) 章")
                    } else {
                        failures.append("《\(imported.title)》入库保存失败（存储空间不足？）")
                    }
                } else {
                    failures.append("\(url.lastPathComponent)：\(outcome.errorMessage ?? "读取失败")")
                }
            }
            if importGeneration == generation {
                isImporting = false
            }
            var message = ""
            if !importedTitles.isEmpty {
                message += "已导入 " + importedTitles.joined(separator: "、")
            }
            if !failures.isEmpty {
                if !message.isEmpty { message += "\n" }
                message += "未导入：" + failures.joined(separator: "；")
            }
            // 等选择器 sheet 收起动画结束再弹 alert，避免呈现冲突被吞
            try? await Task.sleep(nanoseconds: 400_000_000)
            alertMessage = message.isEmpty ? "导入完成" : message
        }
    }
}

/// 后台导入的单个文件结果（Sendable，可跨任务传递）
private struct ImportOutcome: Sendable {
    var book: TextImporter.ImportedBook?
    var errorMessage: String?
}
