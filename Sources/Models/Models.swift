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
    /// 上次读到的章内页码下标（0 起，翻页模式用；滚动模式忽略）
    var lastReadPageIndex: Int = 0
    var lastReadAt: Date? = nil
    /// 目录章节数，用于进度百分比
    var totalChapters: Int = 0
    /// 书名/作者最后手动编辑时间（同步时元数据按它后写胜出；
    /// 从未编辑为 nil，老存档无此字段也为 nil）
    var metadataUpdatedAt: Date? = nil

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

extension Book {
    // 自定义解码：老版本 books.json 没有 lastReadPageIndex 等新字段时
    // 用默认值，避免整架书解码失败丢失。放在 extension 里保留成员初始化器。
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
        author = try container.decodeIfPresent(String.self, forKey: .author) ?? ""
        coverColorIndex = try container.decodeIfPresent(Int.self, forKey: .coverColorIndex) ?? 0
        addedAt = try container.decodeIfPresent(Date.self, forKey: .addedAt) ?? Date()
        lastReadChapterIndex = try container.decodeIfPresent(Int.self, forKey: .lastReadChapterIndex) ?? 0
        lastReadPageIndex = try container.decodeIfPresent(Int.self, forKey: .lastReadPageIndex) ?? 0
        lastReadAt = try container.decodeIfPresent(Date.self, forKey: .lastReadAt)
        totalChapters = try container.decodeIfPresent(Int.self, forKey: .totalChapters) ?? 0
        metadataUpdatedAt = try container.decodeIfPresent(Date.self, forKey: .metadataUpdatedAt)
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, author, coverColorIndex, addedAt
        case lastReadChapterIndex, lastReadPageIndex, lastReadAt, totalChapters
        case metadataUpdatedAt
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

/// 阅读字体：内置系统/华康苹方/宋体/仿宋，外加用户导入的自定义字体。
/// 实际 UIFont 解析与导入管理见 ReaderFont.swift。
/// 自定义字体以 PostScript 名标识，持久化为 "custom:<PostScript名>"；
/// 字体文件被删/注册失败时解析回退系统字体，不丢设置。
enum ReaderFontFamily: Codable, Hashable, Sendable {
    case system         // 系统默认
    case pingfang       // 华康苹方（系统 PingFang SC）
    case songti         // 宋体（系统 Songti SC，可下载字体）
    case fangsong       // 仿宋（系统 STFangsong，可下载字体）
    case custom(String) // 用户导入字体，关联值为 PostScript 名

    /// 旧版内置字体清单（设置页字体一节仍遍历它，保持原样；
    /// 阅读页字体面板单独列全四款内置 + 自定义字体）。
    static var allCases: [ReaderFontFamily] {
        [.system, .songti, .fangsong]
    }

    var displayName: String {
        switch self {
        case .system: return "系统"
        case .pingfang: return "华康苹方"
        case .songti: return "宋体"
        case .fangsong: return "仿宋"
        // 自定义字体的友好名在导入元数据里，面板显示时覆盖；
        // 这里回退 PostScript 名，保证任何地方都有可读文本。
        case .custom(let name): return name
        }
    }

    /// 持久化标识，与旧版本存的字符串兼容
    /// （旧值 system/songti/fangsong 不变）。
    var rawValue: String {
        switch self {
        case .system: return "system"
        case .pingfang: return "pingfang"
        case .songti: return "songti"
        case .fangsong: return "fangsong"
        case .custom(let name): return "custom:\(name)"
        }
    }

    init?(rawValue: String) {
        switch rawValue {
        case "system": self = .system
        case "pingfang": self = .pingfang
        case "songti": self = .songti
        case "fangsong": self = .fangsong
        default:
            let prefix = "custom:"
            guard rawValue.hasPrefix(prefix), rawValue.count > prefix.count else {
                return nil
            }
            self = .custom(String(rawValue.dropFirst(prefix.count)))
        }
    }

    // Codable 存单个字符串（rawValue），与旧 settings.json 格式一致；
    // 未知值回退系统字体，不让整份设置解码失败。
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        self = ReaderFontFamily(rawValue: raw) ?? .system
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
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

/// 翻页模式下的翻页动画
enum ReaderPageAnimation: String, Codable, CaseIterable, Sendable {
    case none   // 无动画，直接切换
    case slide  // 左右平移，跟手拖动
    case curl   // 仿真翻页（pageCurl 卷页）

    var displayName: String {
        switch self {
        case .none: return "无动画"
        case .slide: return "左右平移"
        case .curl: return "仿真翻页"
        }
    }
}

/// 阅读页底部页脚显示内容
enum ReaderFooterContent: String, Codable, CaseIterable, Sendable {
    case chapterAndProgress  // 章节名 + 页码/进度
    case progressOnly        // 仅页码/进度
    case chapterOnly         // 仅章节名
    case percentOnly         // 仅全书进度百分比

    var displayName: String {
        switch self {
        case .chapterAndProgress: return "章节名+页码"
        case .progressOnly: return "仅页码"
        case .chapterOnly: return "仅章节名"
        case .percentOnly: return "进度百分比"
        }
    }
}

struct ReaderSettings: Codable, Sendable {
    var theme: ReaderTheme = .xuanzhi
    /// 阅读字体，默认系统字体
    var fontFamily: ReaderFontFamily = .system
    var fontSize: Double = 19
    var lineSpacing: Double = 8
    /// 翻页 / 滚动，默认翻页
    var pageMode: ReaderPageMode = .page
    /// 翻页动画，默认左右平移
    var pageAnimation: ReaderPageAnimation = .slide
    /// 冷启动后直接打开上次阅读的书并恢复章节/页码。默认开；
    /// 关闭时启动进书架。从阅读页返回书架不会再次触发。
    var resumeOnLaunch: Bool = true
    /// 阅读时屏幕常亮。默认开：看书时长时间不触屏，
    /// 系统自动锁屏会打断阅读；可在设置里关闭省电。
    var keepScreenOn: Bool = true
    /// 是否使用相册自定义背景图片（图片存 Documents/background-image.data）
    var useCustomBackground: Bool = false
    /// 自定义背景图片不透明度（叠在预设底色之上，越低文字越清晰）
    var backgroundImageOpacity: Double = 0.4
    /// 是否在阅读页左上角显示当前章节名小字（工具栏收起时显示，
    /// 与底部页脚的章节名互不影响）。默认开。
    var showChapterHeader: Bool = true
    /// 左上角章节名位置偏移（pt）：在自动避让灵动岛/刘海的默认位置
    /// 基础上左右/上下微调，纯覆盖层偏移，不影响正文边距与分页。
    /// 默认 0 = 自动位置；用户调过以用户为准。
    var chapterHeaderOffsetX: Double = 0
    var chapterHeaderOffsetY: Double = 0
    /// 是否显示阅读页底部页脚（章节名/页码小字）。隐藏时正文可用高度增加。
    var showFooter: Bool = true
    /// 页脚显示内容组合
    var footerContent: ReaderFooterContent = .chapterAndProgress
    /// 页脚字号
    var footerFontSize: Double = 11
    /// 正文左右边距（每侧），分页宽度 = 屏宽 − 左右边距×2
    var sideMargin: Double = 20
    /// 正文上边距：顶部安全区之外再留的空白
    var topMargin: Double = 8
    /// 正文下边距：正文底部到页脚（或屏幕底）之间的额外留白，
    /// 页脚显示/隐藏时都叠加到正文底部预留上
    var bottomMargin: Double = 4

    init() {}

    // 自定义解码：新增字段缺失时用默认值，避免设置丢失或解码失败。
    // fontFamily 先按字符串读再映射：老版本存的未知字体名回退系统字体，
    // 不会因为枚举解码失败丢掉整份设置。
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        theme = try container.decodeIfPresent(ReaderTheme.self, forKey: .theme) ?? .xuanzhi
        let fontFamilyRaw = try container.decodeIfPresent(String.self, forKey: .fontFamily)
        fontFamily = fontFamilyRaw.flatMap(ReaderFontFamily.init(rawValue:)) ?? .system
        fontSize = try container.decodeIfPresent(Double.self, forKey: .fontSize) ?? 19
        lineSpacing = try container.decodeIfPresent(Double.self, forKey: .lineSpacing) ?? 8
        pageMode = try container.decodeIfPresent(ReaderPageMode.self, forKey: .pageMode) ?? .page
        pageAnimation = try container.decodeIfPresent(ReaderPageAnimation.self, forKey: .pageAnimation) ?? .slide
        resumeOnLaunch = try container.decodeIfPresent(Bool.self, forKey: .resumeOnLaunch) ?? true
        keepScreenOn = try container.decodeIfPresent(Bool.self, forKey: .keepScreenOn) ?? true
        useCustomBackground = try container.decodeIfPresent(Bool.self, forKey: .useCustomBackground) ?? false
        backgroundImageOpacity = try container.decodeIfPresent(Double.self, forKey: .backgroundImageOpacity) ?? 0.4
        showChapterHeader = try container.decodeIfPresent(Bool.self, forKey: .showChapterHeader) ?? true
        chapterHeaderOffsetX = try container.decodeIfPresent(Double.self, forKey: .chapterHeaderOffsetX) ?? 0
        chapterHeaderOffsetY = try container.decodeIfPresent(Double.self, forKey: .chapterHeaderOffsetY) ?? 0
        showFooter = try container.decodeIfPresent(Bool.self, forKey: .showFooter) ?? true
        footerContent = try container.decodeIfPresent(ReaderFooterContent.self, forKey: .footerContent) ?? .chapterAndProgress
        footerFontSize = try container.decodeIfPresent(Double.self, forKey: .footerFontSize) ?? 11
        sideMargin = try container.decodeIfPresent(Double.self, forKey: .sideMargin) ?? 20
        topMargin = try container.decodeIfPresent(Double.self, forKey: .topMargin) ?? 8
        bottomMargin = try container.decodeIfPresent(Double.self, forKey: .bottomMargin) ?? 4
    }

    private enum CodingKeys: String, CodingKey {
        case theme, fontFamily, fontSize, lineSpacing, pageMode, pageAnimation
        case resumeOnLaunch
        case keepScreenOn, useCustomBackground, backgroundImageOpacity
        case showChapterHeader, chapterHeaderOffsetX, chapterHeaderOffsetY
        case showFooter, footerContent, footerFontSize
        case sideMargin, topMargin, bottomMargin
    }
}
