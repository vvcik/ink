import Foundation
import SwiftSoup

/// Legado/阅读书源规则解析（常用子集），基于 SwiftSoup。
///
/// 支持：
/// - CSS 选择器：`.book a`、`#list li`、`div.item > a`
/// - Legado 前缀链：`class.book@tag.a@text`、`id.content@html`、`tag.li.0@text`
/// - `text.下一章` 按文本定位；`children` 子元素
/// - 提取后缀：`@text` / `@html` / `@href` / `@src` / 其它属性名（如 `@data-src`）
/// - `##正则##替换` 清理（省略替换即删除匹配）
/// - `||` 备选规则（取第一个有结果的）
/// - `@css:` 前缀；相对 URL 按页面地址补全
///
/// 不支持：XPath、JSONPath（`$...`）、`@js:` / `<js>` 脚本规则。
enum RuleEngine {

    private struct ParsedRule {
        var selectorSegments: [String]
        var extractor: String
        var cleanupPattern: String?
        var cleanupReplacement: String
    }

    private static let knownExtractors: Set<String> = [
        "text", "html", "href", "src", "content",
        "data-src", "data-original", "title", "alt", "value"
    ]

    // MARK: - 对外接口

    /// 按规则选出元素列表（用于 bookList / chapterList）
    static func selectElements(rule: String?, in root: Element) -> [Element] {
        guard let rule, !rule.trimmingCharacters(in: .whitespaces).isEmpty else { return [] }
        for alternative in rule.components(separatedBy: "||") {
            guard let parsed = parse(alternative) else { continue }
            let elements = select(segments: parsed.selectorSegments, in: root)
            if !elements.isEmpty { return elements }
        }
        return []
    }

    /// 按规则提取字符串（书名/作者/链接/正文等）
    static func extract(rule: String?, in root: Element, baseURL: URL) -> String {
        guard let rule, !rule.trimmingCharacters(in: .whitespaces).isEmpty else { return "" }
        for alternative in rule.components(separatedBy: "||") {
            guard let parsed = parse(alternative) else { continue }
            let elements = parsed.selectorSegments.isEmpty
                ? [root]
                : select(segments: parsed.selectorSegments, in: root)
            guard let element = elements.first else { continue }
            var value = extractValue(from: element, extractor: parsed.extractor, baseURL: baseURL)
            if let pattern = parsed.cleanupPattern, !pattern.isEmpty {
                value = applyCleanup(value, pattern: pattern, replacement: parsed.cleanupReplacement)
            }
            value = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty { return value }
        }
        return ""
    }

    /// 相对链接补全为绝对地址；无效链接返回空串
    static func resolveURL(_ value: String, baseURL: URL) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.hasPrefix("javascript:"),
              !trimmed.hasPrefix("#") else { return "" }
        if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") {
            return trimmed
        }
        if trimmed.hasPrefix("//") {
            let scheme = baseURL.scheme ?? "https"
            return "\(scheme):\(trimmed)"
        }
        if let url = URL(string: trimmed, relativeTo: baseURL) {
            return url.absoluteString
        }
        let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? trimmed
        return URL(string: encoded, relativeTo: baseURL)?.absoluteString ?? ""
    }

    // MARK: - 规则解析

    private static func parse(_ rawRule: String) -> ParsedRule? {
        var rule = rawRule.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rule.isEmpty else { return nil }
        // 不支持的规则类型直接放弃，避免误解析
        if rule.hasPrefix("$") || rule.hasPrefix("//") || rule.contains("@js:") || rule.contains("<js>") {
            return nil
        }
        if rule.hasPrefix("@css:") {
            rule = String(rule.dropFirst(5))
        } else if rule.hasPrefix("css:") {
            rule = String(rule.dropFirst(4))
        }

        var cleanupPattern: String? = nil
        var cleanupReplacement = ""
        let cleanupParts = rule.components(separatedBy: "##")
        if cleanupParts.count >= 2 {
            rule = cleanupParts[0]
            cleanupPattern = cleanupParts[1]
            if cleanupParts.count >= 3 {
                cleanupReplacement = cleanupParts[2]
            }
        }

        var segments = rule
            .components(separatedBy: "@")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        var extractor = "text"
        if let last = segments.last, knownExtractors.contains(last.lowercased()) {
            extractor = last.lowercased()
            segments.removeLast()
        }
        return ParsedRule(
            selectorSegments: segments,
            extractor: extractor,
            cleanupPattern: cleanupPattern,
            cleanupReplacement: cleanupReplacement
        )
    }

    // MARK: - 元素选择

    private static func select(segments: [String], in root: Element) -> [Element] {
        var current: [Element] = [root]
        for segment in segments {
            var next: [Element] = []
            for element in current {
                next.append(contentsOf: selectOne(segment: segment, in: element))
            }
            // 去重并保持顺序
            var seen = Set<ObjectIdentifier>()
            current = next.filter { seen.insert(ObjectIdentifier($0)).inserted }
            if current.isEmpty { break }
        }
        return current
    }

    private static func selectOne(segment: String, in element: Element) -> [Element] {
        if segment == "children" {
            return (try? element.select("> *").array()) ?? []
        }
        if segment.hasPrefix("text.") {
            let keyword = String(segment.dropFirst(5))
            guard !keyword.isEmpty,
                  let descendants = try? element.select("*").array() else { return [] }
            let matched = descendants.filter {
                ((try? $0.text()) ?? "").contains(keyword)
            }
            // 只保留最内层匹配，避免选中整个容器
            return matched.filter { candidate in
                let inner = (try? candidate.select("*").array()) ?? []
                return !inner.contains { ((try? $0.text()) ?? "").contains(keyword) }
            }
        }

        var selector = segment
        var index: Int? = nil
        if segment.hasPrefix("class.") {
            let rest = String(segment.dropFirst(6))
            let parts = rest.components(separatedBy: ".")
            if parts.count >= 2, let parsedIndex = Int(parts[parts.count - 1]) {
                index = parsedIndex
                selector = "." + parts.dropLast().joined(separator: ".")
            } else if rest.contains(" ") {
                selector = "." + rest.components(separatedBy: " ")
                    .filter { !$0.isEmpty }
                    .joined(separator: ".")
            } else {
                selector = "." + rest
            }
        } else if segment.hasPrefix("id.") {
            let rest = String(segment.dropFirst(3))
            selector = "#" + (rest.components(separatedBy: ".").first ?? rest)
        } else if segment.hasPrefix("tag.") {
            let rest = String(segment.dropFirst(4))
            let parts = rest.components(separatedBy: ".")
            selector = parts.first ?? rest
            if parts.count >= 2 {
                index = Int(parts[parts.count - 1])
            }
        }

        guard let results = try? element.select(selector).array() else { return [] }
        if let index {
            let resolved = index >= 0 ? index : results.count + index
            guard results.indices.contains(resolved) else { return [] }
            return [results[resolved]]
        }
        return results
    }

    // MARK: - 值提取

    private static func extractValue(from element: Element, extractor: String, baseURL: URL) -> String {
        switch extractor {
        case "text", "content":
            return paragraphText(of: element)
        case "html":
            let html = (try? element.html()) ?? ""
            return htmlToText(html)
        case "href":
            var value = (try? element.attr("href")) ?? ""
            if value.isEmpty, let anchor = try? element.select("a").array().first {
                value = (try? anchor.attr("href")) ?? ""
            }
            return resolveURL(value, baseURL: baseURL)
        case "src", "data-src", "data-original":
            var value = (try? element.attr(extractor)) ?? ""
            if value.isEmpty, extractor != "src" {
                value = (try? element.attr("src")) ?? ""
            }
            if value.isEmpty, let image = try? element.select("img").array().first {
                value = (try? image.attr(extractor)) ?? ""
                if value.isEmpty {
                    value = (try? image.attr("src")) ?? ""
                }
            }
            return resolveURL(value, baseURL: baseURL)
        default:
            return (try? element.attr(extractor)) ?? ""
        }
    }

    /// 正文类文本：保留段落与换行
    private static func paragraphText(of element: Element) -> String {
        let html = (try? element.html()) ?? ""
        if html.contains("<br") || html.contains("<p") {
            return htmlToText(html)
        }
        return (try? element.text()) ?? ""
    }

    static func htmlToText(_ html: String) -> String {
        var text = html
        text = replaceRegex(text, pattern: "(?i)<br\\s*/?>", replacement: "\n")
        text = replaceRegex(text, pattern: "(?i)</p\\s*>", replacement: "\n\n")
        text = replaceRegex(text, pattern: "(?i)<p(\\s[^>]*)?>", replacement: "")
        text = replaceRegex(text, pattern: "(?i)</(div|li|tr|h[1-6])\\s*>", replacement: "\n")
        text = replaceRegex(text, pattern: "<[^>]+>", replacement: "")
        text = decodeEntities(text)
        // 规整空白：行首尾去空格，连续空行最多保留一个
        let lines = text.components(separatedBy: "\n").map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        var result: [String] = []
        var lastWasEmpty = true
        for line in lines {
            if line.isEmpty {
                if !lastWasEmpty { result.append("") }
                lastWasEmpty = true
            } else {
                result.append(line)
                lastWasEmpty = false
            }
        }
        while result.last == "" { result.removeLast() }
        return result.joined(separator: "\n")
    }

    private static func decodeEntities(_ text: String) -> String {
        var result = text
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
        // 数字实体 &#123; / &#x1F600;
        if let regex = try? NSRegularExpression(pattern: "&#(x?[0-9a-fA-F]+);") {
            let nsText = result as NSString
            let matches = regex.matches(in: result, range: NSRange(location: 0, length: nsText.length))
            for match in matches.reversed() {
                let code = nsText.substring(with: match.range(at: 1))
                let value: UInt32?
                if code.hasPrefix("x") || code.hasPrefix("X") {
                    value = UInt32(code.dropFirst(), radix: 16)
                } else {
                    value = UInt32(code, radix: 10)
                }
                if let value, let scalar = UnicodeScalar(value) {
                    result = (result as NSString).replacingCharacters(
                        in: match.range, with: String(Character(scalar))
                    )
                }
            }
        }
        return result.replacingOccurrences(of: "&amp;", with: "&")
    }

    private static func applyCleanup(_ value: String, pattern: String, replacement: String) -> String {
        replaceRegex(value, pattern: pattern, replacement: replacement)
    }

    private static func replaceRegex(_ text: String, pattern: String, replacement: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let range = NSRange(location: 0, length: (text as NSString).length)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: replacement)
    }
}

extension String {
    var trimmed: String {
        trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
