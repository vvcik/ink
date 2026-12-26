import Foundation

extension String {
    var trimmed: String {
        trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// TXT 解码：UTF-8 / GBK（GB_18030）自动识别。
enum TextDecoding {
    /// GB_18030 编码（兼容 GBK / GB2312）
    static var gb18030: String.Encoding {
        let cfEncoding = CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
        let nsEncoding = CFStringConvertEncodingToNSStringEncoding(cfEncoding)
        return String.Encoding(rawValue: nsEncoding)
    }

    /// 先试 UTF-8，失败再试 GB_18030。
    static func decode(data: Data) -> String {
        // 带 BOM 的 UTF-16 先处理
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]),
           let text = String(data: data, encoding: .utf16) {
            return text
        }
        if let text = String(data: data, encoding: .utf8) { return text }
        if let text = String(data: data, encoding: gb18030) { return text }
        return String(decoding: data, as: UTF8.self)
    }
}

/// 本地 TXT 导入：UTF-8 / GBK 解码 + 按章节标题自动切章。
enum TextImporter {

    struct ImportedBook: Sendable {
        var title: String
        var chapters: [Chapter]
    }

    enum ImportError: LocalizedError {
        case emptyFile
        case notTextFile

        var errorDescription: String? {
            switch self {
            case .emptyFile:
                return "文件是空的"
            case .notTextFile:
                return "不是文本文件（只支持 TXT 小说）"
            }
        }
    }

    static func importTXT(url: URL) throws -> ImportedBook {
        // fileImporter / 「用 ink 打开」给的都是安全作用域 URL，
        // 必须先 startAccessing 才能读，读完再 stop。
        let accessing = url.startAccessingSecurityScopedResource()
        defer {
            if accessing { url.stopAccessingSecurityScopedResource() }
        }
        let data = try readDataCoordinated(url: url)
        guard !data.isEmpty else { throw ImportError.emptyFile }
        guard looksLikeText(data) else { throw ImportError.notTextFile }
        let text = TextDecoding.decode(data: data)
        let title = url.deletingPathExtension().lastPathComponent
        return ImportedBook(title: title, chapters: splitChapters(text: text))
    }

    /// 用 NSFileCoordinator 读取：文件在 iCloud 还没下载时，
    /// 协调读取会先把它下载下来，直接 Data(contentsOf:) 会失败。
    private static func readDataCoordinated(url: URL) throws -> Data {
        var readData: Data?
        var readError: Error?
        var coordinatorError: NSError?
        NSFileCoordinator().coordinate(
            readingItemAt: url,
            options: [],
            error: &coordinatorError
        ) { coordinatedURL in
            do {
                readData = try Data(contentsOf: coordinatedURL)
            } catch {
                readError = error
            }
        }
        if let readData { return readData }
        if let readError { throw readError }
        if let coordinatorError { throw coordinatorError }
        throw ImportError.emptyFile
    }

    /// 粗略判断是不是文本：抽样前 8KB，NUL 字节占比过高视为二进制文件。
    /// （放宽 fileImporter 类型后，用户可能误选图片/压缩包等文件。）
    private static func looksLikeText(_ data: Data) -> Bool {
        let sample = data.prefix(8192)
        guard !sample.isEmpty else { return false }
        // UTF-16 文本每个 ASCII 字符都带一个 NUL，先按 BOM 放行
        if sample.starts(with: [0xFF, 0xFE]) || sample.starts(with: [0xFE, 0xFF]) {
            return true
        }
        let nulCount = sample.filter { $0 == 0 }.count
        return Double(nulCount) / Double(sample.count) < 0.02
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
            ).trimmed
            chapters.append(Chapter(
                index: chapters.count,
                title: heading.title,
                content: content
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
                    content: String(remaining).trimmed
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
                content: String(slice).trimmed
            ))
            remaining = remaining[slice.endIndex...]
            while remaining.first == "\n" || remaining.first == " " {
                remaining = remaining.dropFirst()
            }
        }
        return chapters
    }
}
