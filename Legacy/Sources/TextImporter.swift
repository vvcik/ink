import Foundation

extension String {
    var legacyTrimmed: String {
        trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// TXT 解码：UTF-8 / GBK（GB_18030）自动识别。
enum LegacyTextDecoding {
    /// GB_18030 编码（兼容 GBK / GB2312）
    static var gb18030: String.Encoding {
        let cfEncoding = CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
        let nsEncoding = CFStringConvertEncodingToNSStringEncoding(cfEncoding)
        return String.Encoding(rawValue: nsEncoding)
    }

    /// 先试 UTF-8，失败再试 GB_18030。
    static func decode(data: Data) -> String {
        if let text = String(data: data, encoding: .utf8) { return text }
        if let text = String(data: data, encoding: gb18030) { return text }
        return String(decoding: data, as: UTF8.self)
    }
}

/// 本地 TXT 导入：UTF-8 / GBK 解码 + 按章节标题自动切章。
/// 与 SwiftUI 版逻辑一致，但独立实现，避免两个 target 共享源码。
enum LegacyTextImporter {

    struct ImportedBook {
        var title: String
        var chapters: [LegacyChapter]
    }

    static func importTXT(url: URL) throws -> ImportedBook {
        let accessing = url.startAccessingSecurityScopedResource()
        defer {
            if accessing { url.stopAccessingSecurityScopedResource() }
        }
        let data = try Data(contentsOf: url)
        let text = LegacyTextDecoding.decode(data: data)
        let title = url.deletingPathExtension().lastPathComponent
        return ImportedBook(title: title, chapters: splitChapters(text: text))
    }

    static func splitChapters(text: String) -> [LegacyChapter] {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let headings = findHeadings(in: normalized)
        if headings.count >= 2 {
            return chaptersFromHeadings(text: normalized, headings: headings)
        }
        return chaptersByLength(text: normalized)
    }

    private struct Heading {
        var title: String
        var range: NSRange
    }

    private static func findHeadings(in text: String) -> [Heading] {
        // 第X章/节/卷/回/集/部/篇、序章、楔子、番外等独占一行的标题
        let pattern =
            "(?m)^[ \\t　]*(" +
            "第[0-9０-９零〇一二三四五六七八九十百千万两]+[章回节卷集部篇][^\\n]{0,50}" +
            "|序章[^\\n]{0,30}|楔子[^\\n]{0,30}|前言[^\\n]{0,30}|后记[^\\n]{0,30}" +
            "|尾声[^\\n]{0,30}|番外[^\\n]{0,30}" +
            ")[ \\t　]*$"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let nsText = text as NSString
        let matches = regex.matches(
            in: text,
            range: NSRange(location: 0, length: nsText.length)
        )
        return matches.map { match in
            Heading(
                title: nsText.substring(with: match.range(at: 1)).legacyTrimmed,
                range: match.range
            )
        }
    }

    private static func chaptersFromHeadings(
        text: String,
        headings: [Heading]
    ) -> [LegacyChapter] {
        let nsText = text as NSString
        var chapters: [LegacyChapter] = []

        // 第一个标题之前的内容作为「前言」
        if let first = headings.first, first.range.location > 0 {
            let preface = nsText.substring(
                with: NSRange(location: 0, length: first.range.location)
            ).legacyTrimmed
            if preface.count >= 50 {
                chapters.append(LegacyChapter(
                    index: chapters.count,
                    title: "前言",
                    content: preface
                ))
            }
        }

        for (offset, heading) in headings.enumerated() {
            let contentStart = heading.range.location + heading.range.length
            let contentEnd = offset + 1 < headings.count
                ? headings[offset + 1].range.location
                : nsText.length
            guard contentEnd > contentStart else { continue }
            let content = nsText.substring(
                with: NSRange(location: contentStart, length: contentEnd - contentStart)
            ).legacyTrimmed
            chapters.append(LegacyChapter(
                index: chapters.count,
                title: heading.title,
                content: content
            ))
        }
        return chapters
    }

    /// 无章节标题时按约 6000 字切分（尽量在段落边界断开）
    private static func chaptersByLength(text: String) -> [LegacyChapter] {
        let trimmedText = text.legacyTrimmed
        guard !trimmedText.isEmpty else { return [] }
        let targetLength = 6000
        var chapters: [LegacyChapter] = []
        var remaining = Substring(trimmedText)
        while !remaining.isEmpty {
            if remaining.count <= targetLength {
                chapters.append(LegacyChapter(
                    index: chapters.count,
                    title: "第\(chapters.count + 1)部分",
                    content: String(remaining).legacyTrimmed
                ))
                break
            }
            let cutIndex = remaining.index(remaining.startIndex, offsetBy: targetLength)
            var slice = remaining[..<cutIndex]
            if let paragraphBreak = slice.range(of: "\n\n", options: .backwards) {
                slice = remaining[..<paragraphBreak.lowerBound]
            }
            chapters.append(LegacyChapter(
                index: chapters.count,
                title: "第\(chapters.count + 1)部分",
                content: String(slice).legacyTrimmed
            ))
            remaining = remaining[slice.endIndex...]
            while remaining.first == "\n" || remaining.first == " " {
                remaining = remaining.dropFirst()
            }
        }
        return chapters
    }
}
