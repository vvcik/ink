import SwiftUI

struct BookDetailView: View {
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss
    var bookID: UUID

    @State private var readerTarget: ReaderTarget? = nil
    @State private var showingDeleteConfirm = false

    private var book: Book? { store.book(id: bookID) }
    private var chapters: [Chapter] { store.chaptersByBook[bookID] ?? [] }
    private var bookmarks: [Bookmark] { store.bookmarks(for: bookID) }

    var body: some View {
        Group {
            if let book {
                List {
                    headerSection(book: book)
                    actionSection(book: book)
                    if !bookmarks.isEmpty {
                        bookmarkSection(book: book)
                    }
                    chapterSection(book: book)
                    Section {
                        Button(role: .destructive) {
                            showingDeleteConfirm = true
                        } label: {
                            Label("从书架删除", systemImage: "trash")
                        }
                    }
                }
                .navigationTitle(book.title)
                .navigationBarTitleDisplayMode(.inline)
            } else {
                ContentUnavailableView("书籍不存在", systemImage: "book.closed")
            }
        }
        .onAppear {
            _ = store.chapters(for: bookID)
        }
        .fullScreenCover(item: $readerTarget) { target in
            ReaderView(
                bookID: target.bookID,
                startChapterIndex: target.chapterIndex,
                startPageIndex: target.pageIndex
            )
        }
        .confirmationDialog("确定删除这本书？", isPresented: $showingDeleteConfirm, titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                if let book {
                    store.deleteBook(book)
                }
                dismiss()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("目录、正文与书签会一并删除。")
        }
    }

    private func headerSection(book: Book) -> some View {
        Section {
            HStack(alignment: .top, spacing: 14) {
                BookCoverView(
                    title: book.title,
                    colorIndex: book.coverColorIndex,
                    width: 84,
                    height: 117
                )
                VStack(alignment: .leading, spacing: 6) {
                    Text(book.title)
                        .font(.title3.bold())
                    if !book.author.isEmpty {
                        Text(book.author)
                            .foregroundColor(.secondary)
                    }
                    Text("本地导入 · \(book.addedAt.formatted(date: .abbreviated, time: .omitted))")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Text("共 \(chapters.count) 章 · 已读 \(book.progressPercentText)")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
        }
    }

    private func actionSection(book: Book) -> some View {
        Section {
            Button {
                readerTarget = ReaderTarget(
                    bookID: book.id,
                    chapterIndex: book.lastReadChapterIndex,
                    pageIndex: book.lastReadPageIndex
                )
            } label: {
                Label(
                    book.lastReadAt == nil ? "开始阅读" : "继续阅读（第 \(book.lastReadChapterIndex + 1) 章）",
                    systemImage: "book"
                )
            }
        }
    }

    private func bookmarkSection(book: Book) -> some View {
        Section("书签") {
            ForEach(bookmarks) { bookmark in
                Button {
                    readerTarget = ReaderTarget(
                        bookID: book.id,
                        chapterIndex: bookmark.chapterIndex
                    )
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(bookmark.chapterTitle)
                            .foregroundColor(.primary)
                            .lineLimit(1)
                        if !bookmark.excerpt.isEmpty {
                            Text(bookmark.excerpt)
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .lineLimit(2)
                        }
                    }
                }
                .swipeActions {
                    Button(role: .destructive) {
                        store.deleteBookmark(id: bookmark.id)
                    } label: {
                        Label("删除", systemImage: "trash")
                    }
                }
            }
        }
    }

    private func chapterSection(book: Book) -> some View {
        Section("目录（\(chapters.count) 章）") {
            if chapters.isEmpty {
                Text("目录为空。")
                    .foregroundColor(.secondary)
            }
            ForEach(chapters) { chapter in
                Button {
                    readerTarget = ReaderTarget(
                        bookID: book.id,
                        chapterIndex: chapter.index
                    )
                } label: {
                    HStack {
                        Text(chapter.title)
                            .foregroundColor(
                                chapter.index == book.lastReadChapterIndex && book.lastReadAt != nil
                                    ? .accentColor
                                    : .primary
                            )
                            .lineLimit(1)
                        Spacer()
                        if store.isBookmarked(bookID: book.id, chapterIndex: chapter.index) {
                            Image(systemName: "bookmark.fill")
                                .font(.caption)
                                .foregroundColor(.orange)
                        }
                        Text("\(chapter.index + 1)")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
            }
        }
    }
}
