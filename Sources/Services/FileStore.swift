import Foundation

/// Documents 目录下的 JSON / 文本文件持久化。
/// 结构：
///   books.json / sources.json / bookmarks.json / settings.json
///   chapters/<bookID>.json        每本书的目录
///   content/<bookID>/<index>.txt  在线章节正文缓存
enum FileStore {
    static var documentsURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    private static func url(for relativePath: String) -> URL {
        documentsURL.appendingPathComponent(relativePath)
    }

    private static func ensureParentDirectory(of fileURL: URL) {
        let dir = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    // MARK: Codable JSON

    static func load<T: Decodable>(_ type: T.Type, from relativePath: String) -> T? {
        let fileURL = url(for: relativePath)
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(T.self, from: data)
    }

    static func save<T: Encodable>(_ value: T, to relativePath: String) {
        let fileURL = url(for: relativePath)
        ensureParentDirectory(of: fileURL)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(value) else { return }
        try? data.write(to: fileURL, options: [.atomic])
    }

    // MARK: 章节目录

    static func loadChapters(bookID: UUID) -> [Chapter] {
        load([Chapter].self, from: "chapters/\(bookID.uuidString).json") ?? []
    }

    static func saveChapters(_ chapters: [Chapter], bookID: UUID) {
        save(chapters, to: "chapters/\(bookID.uuidString).json")
    }

    // MARK: 正文缓存

    static func cachedContent(bookID: UUID, chapterIndex: Int) -> String? {
        let fileURL = url(for: "content/\(bookID.uuidString)/\(chapterIndex).txt")
        return try? String(contentsOf: fileURL, encoding: .utf8)
    }

    static func saveContent(_ text: String, bookID: UUID, chapterIndex: Int) {
        let fileURL = url(for: "content/\(bookID.uuidString)/\(chapterIndex).txt")
        ensureParentDirectory(of: fileURL)
        try? text.write(to: fileURL, atomically: true, encoding: .utf8)
    }

    static func clearContentCache(bookID: UUID) {
        let dir = url(for: "content/\(bookID.uuidString)")
        try? FileManager.default.removeItem(at: dir)
    }

    static func clearAllContentCache() {
        let dir = url(for: "content")
        try? FileManager.default.removeItem(at: dir)
    }

    static func deleteBookFiles(bookID: UUID) {
        try? FileManager.default.removeItem(at: url(for: "chapters/\(bookID.uuidString).json"))
        clearContentCache(bookID: bookID)
    }
}
