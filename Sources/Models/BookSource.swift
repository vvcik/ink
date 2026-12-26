import Foundation

// MARK: - 书源规则（Legado/阅读格式子集）

struct RuleSearch: Codable, Sendable {
    var bookList: String? = nil
    var name: String? = nil
    var author: String? = nil
    var bookUrl: String? = nil
    var coverUrl: String? = nil
    var intro: String? = nil
    var lastChapter: String? = nil
}

struct RuleBookInfo: Codable, Sendable {
    var name: String? = nil
    var author: String? = nil
    var intro: String? = nil
    var coverUrl: String? = nil
    var lastChapter: String? = nil
    var tocUrl: String? = nil
}

struct RuleToc: Codable, Sendable {
    var chapterList: String? = nil
    var chapterName: String? = nil
    var chapterUrl: String? = nil
}

struct RuleContent: Codable, Sendable {
    var content: String? = nil
    var nextContentUrl: String? = nil
}

struct BookSource: Identifiable, Codable, Sendable {
    var id: UUID = UUID()
    var name: String
    var url: String
    var searchUrl: String? = nil
    var ruleSearch: RuleSearch? = nil
    var ruleBookInfo: RuleBookInfo? = nil
    var ruleToc: RuleToc? = nil
    var ruleContent: RuleContent? = nil
    var enabled: Bool = true
    /// 导入时的原始 JSON，便于查看规则
    var rawJSON: String = ""

    var canSearch: Bool {
        enabled && !(searchUrl ?? "").isEmpty && !(ruleSearch?.bookList ?? "").isEmpty
    }
}

// MARK: - Legado JSON 解码

/// Legado/阅读导出的书源 JSON 结构（只取本应用用到的字段，其余忽略）
private struct LegadoSource: Decodable {
    var bookSourceName: String?
    var bookSourceUrl: String?
    var searchUrl: String?
    var enabled: Bool?
    var ruleSearch: RuleSearch?
    var ruleBookInfo: RuleBookInfo?
    var ruleToc: RuleToc?
    var ruleContent: RuleContent?
}

enum BookSourceImportError: LocalizedError {
    case empty
    case invalidJSON
    case noValidSource

    var errorDescription: String? {
        switch self {
        case .empty: return "内容为空"
        case .invalidJSON: return "不是有效的书源 JSON"
        case .noValidSource: return "没有解析到有效书源（缺少 bookSourceName / bookSourceUrl）"
        }
    }
}

enum BookSourceImporter {
    /// 解析 Legado 书源 JSON：支持单个对象或对象数组。
    static func parse(data: Data) throws -> [BookSource] {
        let trimmed = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmed.isEmpty else { throw BookSourceImportError.empty }

        let decoder = JSONDecoder()
        var legadoList: [LegadoSource] = []
        if let array = try? decoder.decode([LegadoSource].self, from: data) {
            legadoList = array
        } else if let single = try? decoder.decode(LegadoSource.self, from: data) {
            legadoList = [single]
        } else {
            throw BookSourceImportError.invalidJSON
        }

        // 原始 JSON 按条拆分保存，方便在详情里查看规则
        let rawItems = rawJSONItems(data: data, count: legadoList.count)

        var sources: [BookSource] = []
        for (index, item) in legadoList.enumerated() {
            guard let name = item.bookSourceName?.trimmingCharacters(in: .whitespaces),
                  !name.isEmpty,
                  let url = item.bookSourceUrl?.trimmingCharacters(in: .whitespaces),
                  !url.isEmpty else {
                continue
            }
            sources.append(BookSource(
                name: name,
                url: url,
                searchUrl: item.searchUrl,
                ruleSearch: item.ruleSearch,
                ruleBookInfo: item.ruleBookInfo,
                ruleToc: item.ruleToc,
                ruleContent: item.ruleContent,
                enabled: item.enabled ?? true,
                rawJSON: index < rawItems.count ? rawItems[index] : ""
            ))
        }
        guard !sources.isEmpty else { throw BookSourceImportError.noValidSource }
        return sources
    }

    static func parse(text: String) throws -> [BookSource] {
        guard let data = text.data(using: .utf8) else {
            throw BookSourceImportError.invalidJSON
        }
        return try parse(data: data)
    }

    private static func rawJSONItems(data: Data, count: Int) -> [String] {
        guard let object = try? JSONSerialization.jsonObject(with: data) else { return [] }
        let items: [Any]
        if let array = object as? [Any] {
            items = array
        } else {
            items = [object]
        }
        return items.map { item in
            guard JSONSerialization.isValidJSONObject(item),
                  let itemData = try? JSONSerialization.data(
                    withJSONObject: item,
                    options: [.prettyPrinted, .sortedKeys]
                  ),
                  let text = String(data: itemData, encoding: .utf8) else {
                return ""
            }
            return text
        }
    }
}
