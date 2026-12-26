import Foundation

/// 全局状态：书架 / 书签 / 阅读设置，JSON 持久化到 Documents。
@MainActor
final class LibraryStore: ObservableObject {
    @Published var books: [Book] = [] {
        didSet { FileStore.save(books, to: "books.json") }
    }
    @Published var bookmarks: [Bookmark] = [] {
        didSet { FileStore.save(bookmarks, to: "bookmarks.json") }
    }
    @Published var settings: ReaderSettings = ReaderSettings() {
        didSet { FileStore.save(settings, to: "settings.json") }
    }
    /// 已加载到内存的目录缓存：bookID -> 章节列表
    @Published private(set) var chaptersByBook: [UUID: [Chapter]] = [:]

    init() {
        books = FileStore.load([Book].self, from: "books.json") ?? []
        bookmarks = FileStore.load([Bookmark].self, from: "bookmarks.json") ?? []
        settings = FileStore.load(ReaderSettings.self, from: "settings.json") ?? ReaderSettings()
    }

    // MARK: - 书架

    var continueReadingBook: Book? {
        books
            .filter { $0.lastReadAt != nil && $0.progressFraction < 1 }
            .max { ($0.lastReadAt ?? .distantPast) < ($1.lastReadAt ?? .distantPast) }
    }

    func book(id: UUID) -> Book? {
        books.first { $0.id == id }
    }

    @discardableResult
    func addBook(title: String, author: String = "", chapters: [Chapter]) -> Book {
        var book = Book(title: title, author: author)
        book.coverColorIndex = title.unicodeScalars.reduce(0) { $0 + Int($1.value) } % BookCoverView.paletteCount
        book.totalChapters = chapters.count
        books.insert(book, at: 0)
        saveChapters(chapters, for: book.id)
        return book
    }

    func deleteBook(_ book: Book) {
        books.removeAll { $0.id == book.id }
        bookmarks.removeAll { $0.bookID == book.id }
        chaptersByBook[book.id] = nil
        FileStore.deleteBookFiles(bookID: book.id)
    }

    func updateProgress(bookID: UUID, chapterIndex: Int) {
        guard let index = books.firstIndex(where: { $0.id == bookID }) else { return }
        books[index].lastReadChapterIndex = chapterIndex
        books[index].lastReadAt = Date()
    }

    // MARK: - 目录与正文

    func chapters(for bookID: UUID) -> [Chapter] {
        if let cached = chaptersByBook[bookID] { return cached }
        let loaded = FileStore.loadChapters(bookID: bookID)
        chaptersByBook[bookID] = loaded
        return loaded
    }

    func saveChapters(_ chapters: [Chapter], for bookID: UUID) {
        chaptersByBook[bookID] = chapters
        FileStore.saveChapters(chapters, bookID: bookID)
        if let index = books.firstIndex(where: { $0.id == bookID }),
           books[index].totalChapters != chapters.count {
            books[index].totalChapters = chapters.count
        }
    }

    /// 章节正文（导入时已随目录存本地）
    func chapterContent(chapter: Chapter) -> String {
        chapter.content
    }

    // MARK: - 书签

    func bookmarks(for bookID: UUID) -> [Bookmark] {
        bookmarks
            .filter { $0.bookID == bookID }
            .sorted { $0.chapterIndex < $1.chapterIndex }
    }

    func isBookmarked(bookID: UUID, chapterIndex: Int) -> Bool {
        bookmarks.contains { $0.bookID == bookID && $0.chapterIndex == chapterIndex }
    }

    func toggleBookmark(book: Book, chapter: Chapter, excerpt: String) {
        if let existing = bookmarks.first(where: {
            $0.bookID == book.id && $0.chapterIndex == chapter.index
        }) {
            bookmarks.removeAll { $0.id == existing.id }
        } else {
            bookmarks.append(Bookmark(
                bookID: book.id,
                chapterIndex: chapter.index,
                chapterTitle: chapter.title,
                excerpt: String(excerpt.prefix(80))
            ))
        }
    }

    func deleteBookmark(id: UUID) {
        bookmarks.removeAll { $0.id == id }
    }
}
