import Combine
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
        didSet {
            FileStore.save(settings, to: "settings.json")
            // 本机改设置记时间戳供 WebDAV 同步比大小；
            // 应用远程设置时不记，避免把远程时间戳冲掉
            if !isApplyingRemoteSync {
                WebDAVSyncManager.shared.noteSettingsChanged()
            }
        }
    }
    /// 正在应用 WebDAV 同步合并结果（抑制设置变更通知）
    private(set) var isApplyingRemoteSync = false
    /// 已加载到内存的目录缓存：bookID -> 章节列表
    @Published private(set) var chaptersByBook: [UUID: [Chapter]] = [:]
    /// 自定义阅读背景图片数据（存 Documents/background-image.data）
    @Published private(set) var backgroundImageData: Data? = nil

    private static let backgroundImagePath = "background-image.data"

    init() {
        books = FileStore.load([Book].self, from: "books.json") ?? []
        bookmarks = FileStore.load([Bookmark].self, from: "bookmarks.json") ?? []
        settings = FileStore.load(ReaderSettings.self, from: "settings.json") ?? ReaderSettings()
        backgroundImageData = FileStore.loadData(from: Self.backgroundImagePath)
        // 设置说要用自定义背景但图片文件已不存在时，自动回落到预设背景
        if settings.useCustomBackground && backgroundImageData == nil {
            settings.useCustomBackground = false
        }
        WebDAVSyncManager.shared.attach(store: self)
    }

    // MARK: - WebDAV 同步应用

    /// 把同步合并后的书架/书签/设置应用到本地。
    /// settings 为 nil 表示远程设置不比本机新，保持本机设置。
    func applySyncedState(books newBooks: [Book],
                          bookmarks newBookmarks: [Bookmark],
                          settings newSettings: ReaderSettings?,
                          invalidatedChapterBookIDs: Set<UUID>) {
        isApplyingRemoteSync = true
        books = newBooks
        bookmarks = newBookmarks
        if let newSettings {
            settings = newSettings
            // 自定义背景图片不同步：本机没图片时回落预设背景显示
            if settings.useCustomBackground && backgroundImageData == nil {
                settings.useCustomBackground = false
            }
        }
        for id in invalidatedChapterBookIDs {
            chaptersByBook[id] = nil
        }
        isApplyingRemoteSync = false
    }

    // MARK: - 自定义背景

    func setCustomBackground(data: Data) {
        FileStore.saveData(data, to: Self.backgroundImagePath)
        backgroundImageData = data
        settings.useCustomBackground = true
    }

    func removeCustomBackground() {
        FileStore.deleteFile(at: Self.backgroundImagePath)
        backgroundImageData = nil
        settings.useCustomBackground = false
    }

    // MARK: - 书架

    /// 最近读过的一本书（启动后继续上次阅读用）。
    /// 没有阅读记录、或书已删除（不在书架里）时为 nil，启动进书架。
    var lastReadBook: Book? {
        books
            .filter { $0.lastReadAt != nil }
            .max { ($0.lastReadAt ?? .distantPast) < ($1.lastReadAt ?? .distantPast) }
    }

    func book(id: UUID) -> Book? {
        books.first { $0.id == id }
    }

    /// 入库：先写章节文件，成功后再进书架；返回是否持久化成功。
    /// 失败时不把书放进书架，避免「书架有书但正文丢了」且无提示。
    @discardableResult
    func addBook(title: String, author: String = "", chapters: [Chapter]) -> Bool {
        var book = Book(title: title, author: author)
        book.coverColorIndex = title.unicodeScalars.reduce(0) { $0 + Int($1.value) } % BookCoverView.paletteCount
        book.totalChapters = chapters.count
        chaptersByBook[book.id] = chapters
        guard FileStore.saveChapters(chapters, bookID: book.id) else {
            chaptersByBook[book.id] = nil
            return false
        }
        books.insert(book, at: 0) // didSet 同步写 books.json
        let saved = FileStore.save(books, to: "books.json")
        if saved { WebDAVSyncManager.shared.noteLibraryChanged() }
        return saved
    }

    /// 自定义书名/作者：书名去空白后不能为空，作者可空。
    /// 保存后落盘（books didSet），并标记书集变化走全量同步通道，
    /// 另一台设备同步后更新书名/作者；章节内容与进度不动。
    /// 返回是否保存成功（书不存在或书名为空为 false）。
    @discardableResult
    func updateBookMetadata(bookID: UUID, title: String, author: String) -> Bool {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty,
              let index = books.firstIndex(where: { $0.id == bookID }) else { return false }
        let trimmedAuthor = author.trimmingCharacters(in: .whitespacesAndNewlines)
        guard books[index].title != trimmedTitle || books[index].author != trimmedAuthor else {
            return true // 没改动，不触发同步
        }
        books[index].title = trimmedTitle
        books[index].author = trimmedAuthor
        books[index].metadataUpdatedAt = Date()
        WebDAVSyncManager.shared.noteLibraryChanged()
        return true
    }

    func deleteBook(_ book: Book) {
        books.removeAll { $0.id == book.id }
        bookmarks.removeAll { $0.bookID == book.id }
        chaptersByBook[book.id] = nil
        FileStore.deleteBookFiles(bookID: book.id)
        // 记 tombstone 同步删除远程，避免被其他设备同步回来
        WebDAVSyncManager.shared.noteBookDeleted(id: book.id)
    }

    func updateProgress(bookID: UUID, chapterIndex: Int, pageIndex: Int = 0) {
        guard let index = books.firstIndex(where: { $0.id == bookID }) else { return }
        books[index].lastReadChapterIndex = chapterIndex
        books[index].lastReadPageIndex = max(0, pageIndex)
        books[index].lastReadAt = Date()
        // 进度变化防抖 60 秒合并后只同步阅读足迹（轻量省电）
        WebDAVSyncManager.shared.noteProgressChanged()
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
        // 章节内容变化需全量同步（哈希基线此时已过期，靠待同步标记兜底）
        WebDAVSyncManager.shared.noteLibraryChanged()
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
            WebDAVSyncManager.shared.noteBookmarkDeleted(id: existing.id)
        } else {
            bookmarks.append(Bookmark(
                bookID: book.id,
                chapterIndex: chapter.index,
                chapterTitle: chapter.title,
                excerpt: String(excerpt.prefix(80))
            ))
            WebDAVSyncManager.shared.noteFootprintChanged()
        }
    }

    func deleteBookmark(id: UUID) {
        bookmarks.removeAll { $0.id == id }
        WebDAVSyncManager.shared.noteBookmarkDeleted(id: id)
    }
}
