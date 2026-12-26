import SwiftUI
import UniformTypeIdentifiers

struct BookshelfView: View {
    @EnvironmentObject private var store: LibraryStore
    @AppStorage("bookshelfLayout") private var layout: String = "grid"
    @State private var showingImporter = false
    @State private var readerTarget: ReaderTarget? = nil
    @State private var alertMessage: String? = nil
    @State private var isImporting = false

    var body: some View {
        NavigationStack {
            Group {
                if store.books.isEmpty {
                    emptyState
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            importButton
                            if let book = store.continueReadingBook {
                                continueReadingCard(book: book)
                            }
                            if layout == "grid" {
                                gridView
                            } else {
                                listView
                            }
                        }
                        .padding()
                    }
                }
            }
            .navigationTitle("书架")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        layout = layout == "grid" ? "list" : "grid"
                    } label: {
                        Image(systemName: layout == "grid" ? "list.bullet" : "square.grid.2x2")
                    }
                    .accessibilityLabel("切换布局")
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showingImporter = true
                    } label: {
                        Label("导入小说", systemImage: "plus")
                    }
                }
            }
            .fullScreenCover(item: $readerTarget) { target in
                ReaderView(bookID: target.bookID, startChapterIndex: target.chapterIndex)
            }
            .alert("提示", isPresented: alertBinding) {
                Button("好", role: .cancel) {}
            } message: {
                Text(alertMessage ?? "")
            }
            .overlay {
                if isImporting {
                    importingOverlay
                }
            }
        }
        .fileImporter(
            isPresented: $showingImporter,
            allowedContentTypes: [.plainText, .text, .data],
            allowsMultipleSelection: true
        ) { result in
            handleImport(result)
        }
        .onOpenURL { url in
            // 在「文件」等 App 里「用 ink 打开」TXT 时走这里
            importURLs([url])
        }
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

    private var importButton: some View {
        Button {
            showingImporter = true
        } label: {
            Label("导入小说（TXT）", systemImage: "square.and.arrow.down")
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
        }
        .buttonStyle(.borderedProminent)
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("书架是空的", systemImage: "books.vertical")
        } description: {
            Text("导入本地 TXT 小说即可开始阅读，支持 UTF-8 / GBK 编码与多选导入，章节会自动切分。")
        } actions: {
            Button("导入小说") { showingImporter = true }
                .buttonStyle(.borderedProminent)
        }
    }

    private func continueReadingCard(book: Book) -> some View {
        Button {
            readerTarget = ReaderTarget(
                bookID: book.id,
                chapterIndex: book.lastReadChapterIndex
            )
        } label: {
            HStack(spacing: 14) {
                BookCoverView(
                    title: book.title,
                    colorIndex: book.coverColorIndex,
                    width: 56,
                    height: 78
                )
                VStack(alignment: .leading, spacing: 6) {
                    Text("继续阅读")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Text(book.title)
                        .font(.headline)
                        .foregroundColor(.primary)
                        .lineLimit(1)
                    ProgressView(value: book.progressFraction)
                    Text("已读 \(book.progressPercentText) · 共 \(book.totalChapters) 章")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer()
                Image(systemName: "play.circle.fill")
                    .font(.title)
                    .foregroundColor(.accentColor)
            }
            .padding()
            .background(Color(.secondarySystemBackground))
            .clipShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }

    private var gridView: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 96), spacing: 16)],
            spacing: 20
        ) {
            ForEach(store.books) { book in
                NavigationLink {
                    BookDetailView(bookID: book.id)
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
                NavigationLink {
                    BookDetailView(bookID: book.id)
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

    private func bookMeta(_ book: Book) -> String {
        var parts: [String] = []
        if !book.author.isEmpty { parts.append(book.author) }
        parts.append("共 \(book.totalChapters) 章")
        return parts.joined(separator: " · ")
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            importURLs(urls)
        case .failure(let error):
            // 用户取消选择时系统也会回调 failure，不用弹提示
            let nsError = error as NSError
            if nsError.domain == NSCocoaErrorDomain && nsError.code == NSUserCancelledError {
                return
            }
            alertMessage = "导入失败：\(error.localizedDescription)"
        }
    }

    private func importURLs(_ urls: [URL]) {
        guard !urls.isEmpty, !isImporting else { return }
        isImporting = true
        Task { @MainActor in
            // 解码 + 切章在后台做，避免大文件卡住界面
            let results = await Task.detached(priority: .userInitiated) {
                urls.map { url -> ImportOutcome in
                    do {
                        return ImportOutcome(book: try TextImporter.importTXT(url: url), errorMessage: nil)
                    } catch {
                        return ImportOutcome(book: nil, errorMessage: error.localizedDescription)
                    }
                }
            }.value

            var importedTitles: [String] = []
            var failures: [String] = []
            for (url, outcome) in zip(urls, results) {
                if let imported = outcome.book {
                    if imported.chapters.isEmpty {
                        failures.append("《\(imported.title)》没有可读内容")
                    } else {
                        store.addBook(title: imported.title, chapters: imported.chapters)
                        importedTitles.append("《\(imported.title)》\(imported.chapters.count) 章")
                    }
                } else {
                    failures.append("\(url.lastPathComponent)：\(outcome.errorMessage ?? "读取失败")")
                }
            }
            isImporting = false
            var message = ""
            if !importedTitles.isEmpty {
                message += "已导入 " + importedTitles.joined(separator: "、")
            }
            if !failures.isEmpty {
                if !message.isEmpty { message += "\n" }
                message += "未导入：" + failures.joined(separator: "；")
            }
            alertMessage = message.isEmpty ? nil : message
        }
    }
}

/// 后台导入的单个文件结果（Sendable，可跨任务传递）
private struct ImportOutcome: Sendable {
    var book: TextImporter.ImportedBook?
    var errorMessage: String?
}
