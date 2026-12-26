import Foundation

// MARK: - 书籍

struct Book: Identifiable, Codable, Sendable {
    var id: UUID = UUID()
    var title: String
    var author: String = ""
    var intro: String = ""
    var coverURLString: String? = nil
    /// 在线书的详情页地址；本地书为 nil
    var bookURLString: String? = nil
    /// 来源书源 id（书源被删后刷新目录会失败）；本地书为 nil
    var sourceID: UUID? = nil
    var sourceName: String? = nil
    var isLocal: Bool = false
    var addedAt: Date = Date()
    /// 上次读到的章节下标（0 起）
    var lastReadChapterIndex: Int = 0
    var lastReadAt: Date? = nil
    /// 已缓存的目录章节数，用于进度百分比
    var totalChapters: Int = 0

    var progressFraction: Double {
        guard totalChapters > 0 else { return 0 }
        let value = Double(lastReadChapterIndex + 1) / Double(totalChapters)
        return min(max(value, 0), 1)
    }

    var progressPercentText: String {
        guard totalChapters > 0 else { return "未开始" }
        return "\(Int((progressFraction * 100).rounded()))%"
    }
}

// MARK: - 章节

struct Chapter: Identifiable, Codable, Sendable {
    var id: UUID = UUID()
    var index: Int
    var title: String
    /// 在线章节地址；本地书为 nil
    var urlString: String? = nil
    /// 本地书的正文直接存这里；在线书正文按章缓存为独立文件
    var inlineContent: String? = nil
}

// MARK: - 书签

struct Bookmark: Identifiable, Codable, Sendable {
    var id: UUID = UUID()
    var bookID: UUID
    var chapterIndex: Int
    var chapterTitle: String
    var excerpt: String = ""
    var createdAt: Date = Date()
}

// MARK: - 搜索结果

struct SearchResult: Identifiable, Sendable {
    var id: String { sourceID.uuidString + "|" + bookURLString }
    var title: String
    var author: String
    var intro: String
    var coverURLString: String?
    var lastChapter: String
    var bookURLString: String
    var sourceID: UUID
    var sourceName: String
}

// MARK: - 阅读设置

enum ReaderTheme: String, Codable, CaseIterable, Sendable {
    case xuanzhi   // 宣纸
    case white     // 纯白
    case eyeCare   // 护眼
    case night     // 夜间

    var displayName: String {
        switch self {
        case .xuanzhi: return "宣纸"
        case .white: return "纯白"
        case .eyeCare: return "护眼"
        case .night: return "夜间"
        }
    }
}

enum ReaderFontFamily: String, Codable, CaseIterable, Sendable {
    case system
    case songti    // 宋体
    case heiti     // 黑体

    var displayName: String {
        switch self {
        case .system: return "系统"
        case .songti: return "宋体"
        case .heiti: return "黑体"
        }
    }
}

struct ReaderSettings: Codable, Sendable {
    var theme: ReaderTheme = .xuanzhi
    var fontSize: Double = 19
    var lineSpacing: Double = 8
    var fontFamily: ReaderFontFamily = .system
}
