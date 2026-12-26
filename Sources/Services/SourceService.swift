import Foundation
import SwiftSoup

enum SourceServiceError: LocalizedError {
    case sourceMissing
    case unsupportedSearchURL
    case noChapters
    case emptyContent

    var errorDescription: String? {
        switch self {
        case .sourceMissing: return "书源不存在或已被删除"
        case .unsupportedSearchURL: return "该书源的搜索规则不受支持"
        case .noChapters: return "没有抓取到章节目录"
        case .emptyContent: return "正文为空，可能需要更新书源"
        }
    }
}

/// 基于书源规则的搜索 / 目录 / 正文抓取。
struct SourceService: Sendable {
    private let http = HTTPClient()

    // MARK: - 搜索

    func search(source: BookSource, keyword: String) async throws -> [SearchResult] {
        guard let rule = source.ruleSearch,
              let bookListRule = rule.bookList, !bookListRule.isEmpty,
              let searchUrl = source.searchUrl, !searchUrl.isEmpty else {
            return []
        }
        let request = try buildSearchRequest(source: source, searchUrl: searchUrl, keyword: keyword)
        let (html, finalURL) = try await http.fetchString(
            urlString: request.url,
            method: request.method,
            body: request.body,
            extraHeaders: request.headers
        )
        let document = try SwiftSoup.parse(html, finalURL.absoluteString)
        guard let body = document.body() else { return [] }
        let items = RuleEngine.selectElements(rule: bookListRule, in: body)
        var results: [SearchResult] = []
        for item in items {
            let title = RuleEngine.extract(rule: rule.name, in: item, baseURL: finalURL)
            let bookURL = RuleEngine.extract(rule: rule.bookUrl, in: item, baseURL: finalURL)
            guard !title.isEmpty, !bookURL.isEmpty else { continue }
            let cover = RuleEngine.extract(rule: rule.coverUrl, in: item, baseURL: finalURL)
            results.append(SearchResult(
                title: title,
                author: RuleEngine.extract(rule: rule.author, in: item, baseURL: finalURL),
                intro: cleanIntro(RuleEngine.extract(rule: rule.intro, in: item, baseURL: finalURL)),
                coverURLString: cover.isEmpty ? nil : cover,
                lastChapter: RuleEngine.extract(rule: rule.lastChapter, in: item, baseURL: finalURL),
                bookURLString: bookURL,
                sourceID: source.id,
                sourceName: source.name
            ))
        }
        return results
    }

    /// 跨所有可用书源并发搜索，单个书源失败不影响其它结果。
    func searchAll(sources: [BookSource], keyword: String) async -> [SearchResult] {
        let usable = sources.filter { $0.canSearch }
        return await withTaskGroup(of: [SearchResult].self) { group in
            for source in usable {
                group.addTask {
                    (try? await self.search(source: source, keyword: keyword)) ?? []
                }
            }
            var all: [SearchResult] = []
            for await batch in group {
                all.append(contentsOf: batch)
            }
            return all
        }
    }

    private struct SearchRequest {
        var url: String
        var method: String = "GET"
        var body: String? = nil
        var headers: [String: String] = [:]
    }

    /// 解析 Legado searchUrl：`地址,{"method":"POST","body":"key={{key}}","headers":{...}}`
    private func buildSearchRequest(
        source: BookSource,
        searchUrl: String,
        keyword: String
    ) throws -> SearchRequest {
        var urlPart = searchUrl.trimmed
        var optionsJSON: String? = nil
        if let range = urlPart.range(of: ",{") {
            optionsJSON = String(urlPart[range.lowerBound...].dropFirst())
            urlPart = String(urlPart[..<range.lowerBound]).trimmed
        }
        guard !urlPart.contains("@js:") && !urlPart.contains("<js>") else {
            throw SourceServiceError.unsupportedSearchURL
        }

        let encodedKeyword = keyword.addingPercentEncoding(
            withAllowedCharacters: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        ) ?? keyword
        var url = urlPart
            .replacingOccurrences(of: "{{key}}", with: encodedKeyword)
            .replacingOccurrences(of: "{{page}}", with: "1")
        if !url.hasPrefix("http://") && !url.hasPrefix("https://") {
            if let base = URL(string: source.url) {
                url = RuleEngine.resolveURL(url, baseURL: base)
            }
        }

        var request = SearchRequest(url: url)
        if let optionsJSON,
           let data = optionsJSON.data(using: .utf8),
           let object = try? JSONSerialization.jsonObject(with: data),
           let options = object as? [String: Any] {
            if let method = options["method"] as? String {
                request.method = method.uppercased()
            }
            if let body = options["body"] as? String {
                request.body = body
                    .replacingOccurrences(of: "{{key}}", with: encodedKeyword)
                    .replacingOccurrences(of: "{{page}}", with: "1")
            }
            if let headers = options["headers"] as? [String: Any] {
                for (key, value) in headers {
                    if let text = value as? String {
                        request.headers[key] = text
                    }
                }
            }
        }
        return request
    }

    // MARK: - 书籍信息 + 目录

    struct BookInfoAndTOC {
        var intro: String
        var coverURLString: String?
        var lastChapter: String
        var chapters: [Chapter]
    }

    func fetchBookInfoAndTOC(source: BookSource, bookURLString: String) async throws -> BookInfoAndTOC {
        let (html, finalURL) = try await http.fetchString(urlString: bookURLString)
        let document = try SwiftSoup.parse(html, finalURL.absoluteString)
        guard let body = document.body() else { throw SourceServiceError.noChapters }

        var intro = ""
        var cover: String? = nil
        var lastChapter = ""
        if let infoRule = source.ruleBookInfo {
            intro = cleanIntro(RuleEngine.extract(rule: infoRule.intro, in: body, baseURL: finalURL))
            let coverValue = RuleEngine.extract(rule: infoRule.coverUrl, in: body, baseURL: finalURL)
            cover = coverValue.isEmpty ? nil : coverValue
            lastChapter = RuleEngine.extract(rule: infoRule.lastChapter, in: body, baseURL: finalURL)
        }

        // 若详情页与目录页分离（ruleBookInfo.tocUrl），再抓目录页
        var tocBody = body
        var tocBaseURL = finalURL
        if let tocRule = source.ruleBookInfo?.tocUrl, !tocRule.isEmpty {
            let tocURL = RuleEngine.extract(rule: tocRule, in: body, baseURL: finalURL)
            if !tocURL.isEmpty && tocURL != finalURL.absoluteString {
                let (tocHTML, tocFinalURL) = try await http.fetchString(urlString: tocURL)
                let tocDocument = try SwiftSoup.parse(tocHTML, tocFinalURL.absoluteString)
                if let tocDocumentBody = tocDocument.body() {
                    tocBody = tocDocumentBody
                    tocBaseURL = tocFinalURL
                }
            }
        }

        let chapters = parseChapters(source: source, body: tocBody, baseURL: tocBaseURL)
        guard !chapters.isEmpty else { throw SourceServiceError.noChapters }
        return BookInfoAndTOC(
            intro: intro,
            coverURLString: cover,
            lastChapter: lastChapter,
            chapters: chapters
        )
    }

    private func parseChapters(source: BookSource, body: Element, baseURL: URL) -> [Chapter] {
        guard let tocRule = source.ruleToc,
              let listRule = tocRule.chapterList, !listRule.isEmpty else {
            return []
        }
        let items = RuleEngine.selectElements(rule: listRule, in: body)
        var chapters: [Chapter] = []
        var seen = Set<String>()
        for item in items {
            let title = RuleEngine.extract(rule: tocRule.chapterName, in: item, baseURL: baseURL)
            let url = RuleEngine.extract(rule: tocRule.chapterUrl, in: item, baseURL: baseURL)
            guard !title.isEmpty, !url.isEmpty else { continue }
            let key = url + "|" + title
            if seen.contains(key) { continue }
            seen.insert(key)
            chapters.append(Chapter(
                index: chapters.count,
                title: title,
                urlString: url
            ))
        }
        return chapters
    }

    // MARK: - 正文

    func fetchContent(source: BookSource, chapterURLString: String) async throws -> String {
        guard let contentRule = source.ruleContent?.content, !contentRule.isEmpty else {
            throw SourceServiceError.emptyContent
        }
        var pageURL: String? = chapterURLString
        var pages: [String] = []
        var visited = Set<String>()
        // 正文分页（nextContentUrl）最多跟 10 页
        while let currentURL = pageURL, !visited.contains(currentURL), pages.count < 10 {
            visited.insert(currentURL)
            let (html, finalURL) = try await http.fetchString(urlString: currentURL)
            let document = try SwiftSoup.parse(html, finalURL.absoluteString)
            guard let body = document.body() else { break }
            let text = RuleEngine.extract(rule: contentRule, in: body, baseURL: finalURL)
            if !text.isEmpty {
                pages.append(text)
            }
            if let nextRule = source.ruleContent?.nextContentUrl, !nextRule.isEmpty {
                let next = RuleEngine.extract(rule: nextRule, in: body, baseURL: finalURL)
                pageURL = next.isEmpty ? nil : next
            } else {
                pageURL = nil
            }
        }
        let content = pages.joined(separator: "\n\n").trimmed
        guard !content.isEmpty else { throw SourceServiceError.emptyContent }
        return content
    }

    private func cleanIntro(_ intro: String) -> String {
        var text = intro
        if text.contains("<") {
            text = RuleEngine.htmlToText(text)
        }
        return text.trimmed
    }
}
