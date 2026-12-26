import Foundation

/// Documents 目录下的 JSON 文件持久化。
/// 结构：
///   books.json / bookmarks.json / settings.json
///   chapters/<bookID>.json   每本书的目录与正文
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

    /// 保存 JSON，返回是否成功（导入入库时要能上报失败，不能静默）。
    /// pretty=false 时不做格式化：章节正文几 MB 起，prettyPrinted 又慢又占空间。
    @discardableResult
    static func save<T: Encodable>(_ value: T, to relativePath: String, pretty: Bool = true) -> Bool {
        let fileURL = url(for: relativePath)
        ensureParentDirectory(of: fileURL)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = pretty ? [.prettyPrinted, .sortedKeys] : [.sortedKeys]
        guard let data = try? encoder.encode(value) else { return false }
        do {
            try data.write(to: fileURL, options: [.atomic])
            return true
        } catch {
            return false
        }
    }

    // MARK: 章节目录与正文

    static func loadChapters(bookID: UUID) -> [Chapter] {
        load([Chapter].self, from: "chapters/\(bookID.uuidString).json") ?? []
    }

    @discardableResult
    static func saveChapters(_ chapters: [Chapter], bookID: UUID) -> Bool {
        save(chapters, to: "chapters/\(bookID.uuidString).json", pretty: false)
    }

    // MARK: 原始数据（自定义背景图片）

    static func loadData(from relativePath: String) -> Data? {
        try? Data(contentsOf: url(for: relativePath))
    }

    static func saveData(_ data: Data, to relativePath: String) {
        let fileURL = url(for: relativePath)
        ensureParentDirectory(of: fileURL)
        try? data.write(to: fileURL, options: [.atomic])
    }

    static func deleteFile(at relativePath: String) {
        try? FileManager.default.removeItem(at: url(for: relativePath))
    }

    static func deleteBookFiles(bookID: UUID) {
        try? FileManager.default.removeItem(
            at: url(for: "chapters/\(bookID.uuidString).json")
        )
    }
}
