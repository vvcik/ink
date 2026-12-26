import Foundation

// MARK: - 书籍（本地导入）

struct Book: Identifiable, Codable, Sendable {
    var id: UUID = UUID()
    var title: String
    var author: String = ""
    /// 占位封面配色下标（见 BookCoverView 的配色表）
    var coverColorIndex: Int = 0
    var addedAt: Date = Date()
    /// 上次读到的章节下标（0 起）
    var lastReadChapterIndex: Int = 0
    var lastReadAt: Date? = nil
    /// 目录章节数，用于进度百分比
    var totalChapters: Int = 0

    var progressFraction: Double {
        guard totalChapters > 0 else { return 0 }
        let value = Double(lastReadChapterIndex + 1) / Double(totalChapters)
        return min(max(value, 0), 1)
    }

    var progressPercentText: String {
        guard totalChapters > 0, lastReadAt != nil else { return "未开始" }
        return "\(Int((progressFraction * 100).rounded()))%"
    }
}

// MARK: - 章节

struct Chapter: Identifiable, Codable, Sendable {
    var id: UUID = UUID()
    var index: Int
    var title: String
    /// 正文直接随目录一起存本地
    var content: String = ""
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
