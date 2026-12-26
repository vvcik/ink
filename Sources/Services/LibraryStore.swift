import Foundation

/// 全局状态：书架 / 书源 / 书签 / 阅读设置，JSON 持久化到 Documents。
@MainActor
final class LibraryStore: ObservableObject {
    @Published var books: [Book] = [] {
        didSet { FileStore.save(books, to: "books.json") }
    }
    @Published var sources: [BookSource] = [] {
        didSet { FileStore.save(sources, to: "sources.json") }
    }
    @Published var bookmarks: [Bookmark] = [] {
        didSet { FileStore.save(bookmarks, to: "bookmarks.json") }
    }
    @Published var settings: ReaderSettings = ReaderSettings() {
        didSet { FileStore.save(settings, to: "settings.json") }
    }
    /// 已加载到内存的目录缓存：bookID -> 章节列表
    @Published private(set) var chaptersByBook: [UUID: [Chapter]] = [:]

    private let sourceService = SourceService()

    init() {
        books = FileStore.load([Book].self, from: "books.json") ?? []
        sources = FileStore.load([BookSource].self, from: "sources.json") ?? []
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

    func isInShelf(bookURLString: String) -> Bool {
        books.contains { $0.bookURLString == bookURLString }
    }

    @discardableResult
    func addLocalBook(title: String, chapters: [Chapter]) -> Book {
        var book = Book(title: title, isLocal: true)
        book.totalChapters = chapters.count
        books.insert(book, at: 0)
        saveChapters(chapters, for: book.id)
        return book
    }

    @discardableResult
    func addOnlineBook(result: SearchResult, info: SourceService.BookInfoAndTOC) -> Book {
        if let existing = books.first(where: { $0.bookURLString == result.bookURLString }) {
            return existing
        }
        var book = Book(
            title: result.title,
            author: result.author,
            intro: info.intro.isEmpty ? result.intro : info.intro,
            coverURLString: info.coverURLString ?? result.coverURLString,
            bookURLString: result.bookURLString,
            sourceID: result.sourceID,
            sourceName: result.sourceName,
            isLocal: false
        )
        book.totalChapters = info.chapters.count
        books.insert(book, at: 0)
        saveChapters(info.chapters, for: book.id)
        prefetchContent(book: book, chapters: info.chapters, count: 5)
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

    // MARK: - 目录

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

    /// 在线书刷新目录；目录变化后清掉旧正文缓存，避免章号错位。
    func refreshTOC(book: Book) async throws {
        guard let sourceID = book.sourceID,
              let source = sources.first(where: { $0.id == sourceID }),
              let bookURL = book.bookURLString else {
            throw SourceServiceError.sourceMissing
        }
        let info = try await sourceService.fetchBookInfoAndTOC(
            source: source,
            bookURLString: bookURL
        )
        FileStore.clearContentCache(bookID: book.id)
        saveChapters(info.chapters, for: book.id)
        if let index = books.firstIndex(where: { $0.id == book.id }) {
            if !info.intro.isEmpty { books[index].intro = info.intro }
            if let cover = info.coverURLString { books[index].coverURLString = cover }
        }
    }

    // MARK: - 正文

    /// 取章节正文：本地内嵌 -> 本地缓存文件 -> 在线抓取并缓存。
    func chapterContent(book: Book, chapter: Chapter) async throws -> String {
        if let inline = chapter.inlineContent, !inline.isEmpty {
            return inline
        }
        if let cached = FileStore.cachedContent(bookID: book.id, chapterIndex: chapter.index),
           !cached.isEmpty {
            return cached
        }
        guard let sourceID = book.sourceID,
              let source = sources.first(where: { $0.id == sourceID }),
              let chapterURL = chapter.urlString else {
            throw SourceServiceError.sourceMissing
        }
        let content = try await sourceService.fetchContent(
            source: source,
            chapterURLString: chapterURL
        )
        FileStore.saveContent(content, bookID: book.id, chapterIndex: chapter.index)
        return content
    }

    /// 加入书架后后台预缓存前几章正文
    private func prefetchContent(book: Book, chapters: [Chapter], count: Int) {
        let targets = Array(chapters.prefix(count))
        Task { [weak self] in
            for chapter in targets {
                guard let self else { return }
                _ = try? await self.chapterContent(book: book, chapter: chapter)
            }
        }
    }

    func clearAllContentCache() {
        FileStore.clearAllContentCache()
    }

    // MARK: - 书源

    /// 导入书源：同名同址的替换旧的，返回导入条数
    @discardableResult
    func importSources(_ newSources: [BookSource]) -> Int {
        var merged = sources
        for newSource in newSources {
            if let index = merged.firstIndex(where: {
                $0.name == newSource.name && $0.url == newSource.url
            }) {
                var replacement = newSource
                replacement.id = merged[index].id
                merged[index] = replacement
            } else {
                merged.append(newSource)
            }
        }
        sources = merged
        return newSources.count
    }

    func setSourceEnabled(id: UUID, enabled: Bool) {
        guard let index = sources.firstIndex(where: { $0.id == id }) else { return }
        sources[index].enabled = enabled
    }

    func deleteSource(id: UUID) {
        sources.removeAll { $0.id == id }
    }

    var enabledSourceCount: Int {
        sources.filter { $0.canSearch }.count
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
