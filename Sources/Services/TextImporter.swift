import Foundation

/// 本地 TXT 导入：UTF-8 / GBK 解码 + 按章节标题自动切章。
enum TextImporter {

    struct ImportedBook {
        var title: String
        var chapters: [Chapter]
    }

    static func importTXT(url: URL) throws -> ImportedBook {
        let accessing = url.startAccessingSecurityScopedResource()
        defer {
            if accessing { url.stopAccessingSecurityScopedResource() }
        }
        let data = try Data(contentsOf: url)
        let text = TextDecoding.decode(data: data, charsetHint: nil)
        let title = url.deletingPathExtension().lastPathComponent
        return ImportedBook(title: title, chapters: splitChapters(text: text))
    }

    static func splitChapters(text: String) -> [Chapter] {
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
                title: nsText.substring(with: match.range(at: 1)).trimmed,
                range: match.range
            )
        }
    }

    private static func chaptersFromHeadings(text: String, headings: [Heading]) -> [Chapter] {
        let nsText = text as NSString
        var chapters: [Chapter] = []

        // 第一个标题之前的内容作为「前言」
        if let first = headings.first, first.range.location > 0 {
            let preface = nsText.substring(
                with: NSRange(location: 0, length: first.range.location)
            ).trimmed
            if preface.count >= 50 {
                chapters.append(Chapter(
                    index: chapters.count,
                    title: "前言",
                    inlineContent: preface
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
            ).trimmed
            chapters.append(Chapter(
                index: chapters.count,
                title: heading.title,
                inlineContent: content
            ))
        }
        return chapters
    }

    /// 无章节标题时按约 6000 字切分（尽量在段落边界断开）
    private static func chaptersByLength(text: String) -> [Chapter] {
        let trimmedText = text.trimmed
        guard !trimmedText.isEmpty else { return [] }
        let targetLength = 6000
        var chapters: [Chapter] = []
        var remaining = Substring(trimmedText)
        while !remaining.isEmpty {
            if remaining.count <= targetLength {
                chapters.append(Chapter(
                    index: chapters.count,
                    title: "第\(chapters.count + 1)部分",
                    inlineContent: String(remaining).trimmed
                ))
                break
            }
            let cutIndex = remaining.index(remaining.startIndex, offsetBy: targetLength)
            var slice = remaining[..<cutIndex]
            if let paragraphBreak = slice.range(of: "\n\n", options: .backwards) {
                slice = remaining[..<paragraphBreak.lowerBound]
            }
            chapters.append(Chapter(
                index: chapters.count,
                title: "第\(chapters.count + 1)部分",
                inlineContent: String(slice).trimmed
            ))
            remaining = remaining[slice.endIndex...]
            while remaining.first == "\n" || remaining.first == " " {
                remaining = remaining.dropFirst()
            }
        }
        return chapters
    }
}
