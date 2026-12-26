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

/// 阅读翻页方式
enum ReaderPageMode: String, Codable, CaseIterable, Sendable {
    case page     // 左右翻页
    case scroll   // 上下滚动

    var displayName: String {
        switch self {
        case .page: return "翻页"
        case .scroll: return "滚动"
        }
    }
}

struct ReaderSettings: Codable, Sendable {
    var theme: ReaderTheme = .xuanzhi
    var fontSize: Double = 19
    var lineSpacing: Double = 8
    /// 翻页 / 滚动，默认翻页
    var pageMode: ReaderPageMode = .page
    /// 阅读时屏幕常亮。默认开：看书时长时间不触屏，
    /// 系统自动锁屏会打断阅读；可在设置里关闭省电。
    var keepScreenOn: Bool = true
    /// 是否使用相册自定义背景图片（图片存 Documents/background-image.data）
    var useCustomBackground: Bool = false
    /// 自定义背景图片不透明度（叠在预设底色之上，越低文字越清晰）
    var backgroundImageOpacity: Double = 0.4

    init() {}

    // 自定义解码：老版本 settings.json 里的 fontFamily 字段直接忽略，
    // 新增字段缺失时用默认值，避免设置丢失或解码失败。
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        theme = try container.decodeIfPresent(ReaderTheme.self, forKey: .theme) ?? .xuanzhi
        fontSize = try container.decodeIfPresent(Double.self, forKey: .fontSize) ?? 19
        lineSpacing = try container.decodeIfPresent(Double.self, forKey: .lineSpacing) ?? 8
        pageMode = try container.decodeIfPresent(ReaderPageMode.self, forKey: .pageMode) ?? .page
        keepScreenOn = try container.decodeIfPresent(Bool.self, forKey: .keepScreenOn) ?? true
        useCustomBackground = try container.decodeIfPresent(Bool.self, forKey: .useCustomBackground) ?? false
        backgroundImageOpacity = try container.decodeIfPresent(Double.self, forKey: .backgroundImageOpacity) ?? 0.4
    }

    private enum CodingKeys: String, CodingKey {
        case theme, fontSize, lineSpacing, pageMode
        case keepScreenOn, useCustomBackground, backgroundImageOpacity
    }
}
