import SwiftUI

struct BookDetailView: View {
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss
    var bookID: UUID

    @State private var readerTarget: ReaderTarget? = nil
    @State private var isRefreshing = false
    @State private var showingDeleteConfirm = false
    @State private var alertMessage: String? = nil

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
            ReaderView(bookID: target.bookID, startChapterIndex: target.chapterIndex)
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
            Text("目录、正文缓存与书签会一并删除。")
        }
        .alert("提示", isPresented: alertBinding) {
            Button("好", role: .cancel) {}
        } message: {
            Text(alertMessage ?? "")
        }
    }

    private var alertBinding: Binding<Bool> {
        Binding(
            get: { alertMessage != nil },
            set: { if !$0 { alertMessage = nil } }
        )
    }

    private func headerSection(book: Book) -> some View {
        Section {
            HStack(alignment: .top, spacing: 14) {
                BookCoverView(
                    title: book.title,
                    coverURLString: book.coverURLString,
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
                    Text(book.isLocal ? "本地书籍" : "来源：\(book.sourceName ?? "未知书源")")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Text("共 \(chapters.count) 章 · 已读 \(book.progressPercentText)")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
            if !book.intro.isEmpty {
                Text(book.intro)
                    .font(.subheadline)
                    .foregroundColor(.secondary)
            }
        }
    }

    private func actionSection(book: Book) -> some View {
        Section {
            Button {
                readerTarget = ReaderTarget(
                    bookID: book.id,
                    chapterIndex: book.lastReadChapterIndex
                )
            } label: {
                Label(
                    book.lastReadAt == nil ? "开始阅读" : "继续阅读（第 \(book.lastReadChapterIndex + 1) 章）",
                    systemImage: "book"
                )
            }
            if !book.isLocal {
                Button {
                    refresh(book: book)
                } label: {
                    if isRefreshing {
                        HStack {
                            ProgressView()
                            Text("正在刷新目录…")
                        }
                    } else {
                        Label("刷新目录", systemImage: "arrow.clockwise")
                    }
                }
                .disabled(isRefreshing)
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
                Text("目录为空，在线书可点上方「刷新目录」重新抓取。")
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

    private func refresh(book: Book) {
        isRefreshing = true
        Task {
            do {
                try await store.refreshTOC(book: book)
                alertMessage = "目录已刷新，共 \(store.chapters(for: book.id).count) 章"
            } catch {
                alertMessage = "刷新失败：\(error.localizedDescription)"
            }
            isRefreshing = false
        }
    }
}
