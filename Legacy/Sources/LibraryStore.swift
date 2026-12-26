import Foundation

/// UIKit 版全局状态：书架 / 书签 / 阅读设置。
/// 数据独立存放在 Documents/ink-legacy/ 下（JSON），与 SwiftUI 版互不干扰：
///   books.json / bookmarks.json / settings.json
///   chapters/<bookID>.json   每本书的目录与正文
///   imports/                 导入时拷贝进沙盒的 TXT 原文件
final class LegacyLibraryStore {
    private(set) var books: [LegacyBook] = [] {
        didSet { save(books, to: "books.json") }
    }
    private(set) var bookmarks: [LegacyBookmark] = [] {
        didSet { save(bookmarks, to: "bookmarks.json") }
    }
    var settings: LegacyReaderSettings = LegacyReaderSettings() {
        didSet { save(settings, to: "settings.json") }
    }
    /// 已加载到内存的目录缓存：bookID -> 章节列表
    private var chaptersByBook: [UUID: [LegacyChapter]] = [:]

    init() {
        books = load([LegacyBook].self, from: "books.json") ?? []
        bookmarks = load([LegacyBookmark].self, from: "bookmarks.json") ?? []
        settings = load(LegacyReaderSettings.self, from: "settings.json")
            ?? LegacyReaderSettings()
    }

    // MARK: - 文件位置

    static var baseDirectoryURL: URL {
        let documents = FileManager.default.urls(
            for: .documentDirectory,
            in: .userDomainMask
        )[0]
        return documents.appendingPathComponent("ink-legacy", isDirectory: true)
    }

    static var importsDirectoryURL: URL {
        baseDirectoryURL.appendingPathComponent("imports", isDirectory: true)
    }

    private func url(for relativePath: String) -> URL {
        Self.baseDirectoryURL.appendingPathComponent(relativePath)
    }

    private func ensureParentDirectory(of fileURL: URL) {
        let dir = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(
            at: dir,
            withIntermediateDirectories: true,
            attributes: nil
        )
    }

    // MARK: - Codable JSON

    private func load<T: Decodable>(_ type: T.Type, from relativePath: String) -> T? {
        let fileURL = url(for: relativePath)
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(T.self, from: data)
    }

    private func save<T: Encodable>(_ value: T, to relativePath: String) {
        let fileURL = url(for: relativePath)
        ensureParentDirectory(of: fileURL)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(value) else { return }
        try? data.write(to: fileURL, options: [.atomic])
    }

    // MARK: - 书架

    var continueReadingBook: LegacyBook? {
        books
            .filter { $0.lastReadAt != nil && $0.progressFraction < 1 }
            .max { ($0.lastReadAt ?? .distantPast) < ($1.lastReadAt ?? .distantPast) }
    }

    func book(id: UUID) -> LegacyBook? {
        books.first { $0.id == id }
    }

    @discardableResult
    func addBook(title: String, author: String = "", chapters: [LegacyChapter]) -> LegacyBook {
        var book = LegacyBook(title: title, author: author)
        book.coverColorIndex = title.unicodeScalars.reduce(0) { $0 + Int($1.value) }
            % LegacyCoverView.paletteCount
        book.totalChapters = chapters.count
        books.insert(book, at: 0)
        saveChapters(chapters, for: book.id)
        return book
    }

    func deleteBook(_ book: LegacyBook) {
        books.removeAll { $0.id == book.id }
        bookmarks.removeAll { $0.bookID == book.id }
        chaptersByBook[book.id] = nil
        try? FileManager.default.removeItem(
            at: url(for: "chapters/\(book.id.uuidString).json")
        )
    }

    func updateProgress(bookID: UUID, chapterIndex: Int) {
        guard let index = books.firstIndex(where: { $0.id == bookID }) else { return }
        books[index].lastReadChapterIndex = chapterIndex
        books[index].lastReadAt = Date()
    }

    // MARK: - 目录与正文

    func chapters(for bookID: UUID) -> [LegacyChapter] {
        if let cached = chaptersByBook[bookID] { return cached }
        let loaded = load(
            [LegacyChapter].self,
            from: "chapters/\(bookID.uuidString).json"
        ) ?? []
        chaptersByBook[bookID] = loaded
        return loaded
    }

    func saveChapters(_ chapters: [LegacyChapter], for bookID: UUID) {
        chaptersByBook[bookID] = chapters
        save(chapters, to: "chapters/\(bookID.uuidString).json")
        if let index = books.firstIndex(where: { $0.id == bookID }),
           books[index].totalChapters != chapters.count {
            books[index].totalChapters = chapters.count
        }
    }

    // MARK: - 书签

    func bookmarks(for bookID: UUID) -> [LegacyBookmark] {
        bookmarks
            .filter { $0.bookID == bookID }
            .sorted { $0.chapterIndex < $1.chapterIndex }
    }

    func isBookmarked(bookID: UUID, chapterIndex: Int) -> Bool {
        bookmarks.contains { $0.bookID == bookID && $0.chapterIndex == chapterIndex }
    }

    func toggleBookmark(book: LegacyBook, chapter: LegacyChapter, excerpt: String) {
        if let existing = bookmarks.first(where: {
            $0.bookID == book.id && $0.chapterIndex == chapter.index
        }) {
            bookmarks.removeAll { $0.id == existing.id }
        } else {
            bookmarks.append(LegacyBookmark(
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
