import SwiftUI
import UniformTypeIdentifiers

struct BookshelfView: View {
    @EnvironmentObject private var store: LibraryStore
    @AppStorage("bookshelfLayout") private var layout: String = "grid"
    @State private var showingImporter = false
    @State private var readerTarget: ReaderTarget? = nil
    @State private var alertMessage: String? = nil

    var body: some View {
        NavigationStack {
            Group {
                if store.books.isEmpty {
                    emptyState
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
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
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("导入 TXT")
                }
            }
            .fileImporter(
                isPresented: $showingImporter,
                allowedContentTypes: [.plainText, .text],
                allowsMultipleSelection: false
            ) { result in
                handleImport(result)
            }
            .fullScreenCover(item: $readerTarget) { target in
                ReaderView(bookID: target.bookID, startChapterIndex: target.chapterIndex)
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

    private var emptyState: some View {
        ContentUnavailableView {
            Label("书架是空的", systemImage: "books.vertical")
        } description: {
            Text("导入本地 TXT，或先到「书源」导入书源后在「搜索」里找书。")
        } actions: {
            Button("导入 TXT") { showingImporter = true }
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
                    coverURLString: book.coverURLString,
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
                            coverURLString: book.coverURLString,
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
                            coverURLString: book.coverURLString,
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
        if book.isLocal {
            parts.append("本地")
        } else if let sourceName = book.sourceName {
            parts.append(sourceName)
        }
        parts.append("共 \(book.totalChapters) 章")
        return parts.joined(separator: " · ")
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            do {
                let imported = try TextImporter.importTXT(url: url)
                guard !imported.chapters.isEmpty else {
                    alertMessage = "文件内容为空，未导入"
                    return
                }
                store.addLocalBook(title: imported.title, chapters: imported.chapters)
                alertMessage = "已导入《\(imported.title)》，共 \(imported.chapters.count) 章"
            } catch {
                alertMessage = "导入失败：\(error.localizedDescription)"
            }
        case .failure(let error):
            alertMessage = "导入失败：\(error.localizedDescription)"
        }
    }
}
