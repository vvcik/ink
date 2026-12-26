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
        // 无 BOM 的 UTF-16：靠 NUL 交替规律识别（中文 UTF-16 每字一字节常为 0）
        if let encoding = utf16EncodingWithoutBOM(data: data),
           let text = String(data: data, encoding: encoding) {
            return text
        }
        if let text = String(data: data, encoding: .utf8) { return text }
        if let text = String(data: data, encoding: gb18030) { return text }
        return String(decoding: data, as: UTF8.self)
    }

    /// 抽样判断无 BOM UTF-16：奇数位（LE）或偶数位（BE）大量为 0。
    static func utf16EncodingWithoutBOM(data: Data) -> String.Encoding? {
        let sample = [UInt8](data.prefix(4096))
        guard sample.count >= 100 else { return nil }
        var evenZeros = 0
        var oddZeros = 0
        var pairs = 0
        var i = 0
        while i + 1 < sample.count {
            if sample[i] == 0 { evenZeros += 1 }
            if sample[i + 1] == 0 { oddZeros += 1 }
            pairs += 1
            i += 2
        }
        guard pairs > 0 else { return nil }
        // UTF-16LE：高字节（奇数位）多为 0；UTF-16BE 反之。
        // 阈值取 30%：纯中文 UTF-16 高字节不全为 0（如 0x4E2D 高字节 0x4E），
        // 但标点/数字/换行等会拉高比例；同时要求另一侧明显更低，避免误判二进制。
        let evenRatio = Double(evenZeros) / Double(pairs)
        let oddRatio = Double(oddZeros) / Double(pairs)
        if oddRatio > 0.30 && evenRatio < 0.05 { return .utf16LittleEndian }
        if evenRatio > 0.30 && oddRatio < 0.05 { return .utf16BigEndian }
        return nil
    }
}

/// 本地 TXT 导入：UTF-8 / GBK 解码 + 按章节标题自动切章。
enum TextImporter {

    struct ImportedBook: Sendable {
        var title: String
        var author: String = ""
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
                return "不是文本文件（只支持 TXT / EPUB 小说）"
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
        let title = url.deletingPathExtension().lastPathComponent
        return try importTXT(data: data, title: title)
    }

    /// 已读入内存的 TXT 数据解析（BookImporter 分发时用，避免重复读文件）
    static func importTXT(data: Data, title: String) throws -> ImportedBook {
        guard !data.isEmpty else { throw ImportError.emptyFile }
        guard looksLikeText(data) else { throw ImportError.notTextFile }
        let text = TextDecoding.decode(data: data)
        guard !text.trimmed.isEmpty else { throw ImportError.emptyFile }
        return ImportedBook(title: title, chapters: splitChapters(text: text))
    }

    /// 用 NSFileCoordinator 读取：文件在 iCloud 还没下载时，
    /// 协调读取会先把它下载下来，直接 Data(contentsOf:) 会失败。
    static func readDataCoordinated(url: URL) throws -> Data {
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

    /// 粗略判断是不是文本：只拒明显二进制，正常 TXT（UTF-8/GBK/UTF-16）一律放行。
    /// （放宽选择器类型后，用户可能误选图片/压缩包等文件。）
    private static func looksLikeText(_ data: Data) -> Bool {
        let sample = data.prefix(65536)
        guard !sample.isEmpty else { return false }
        // UTF-16（带 BOM 或无 BOM）每字带 NUL 字节，先放行
        if sample.starts(with: [0xFF, 0xFE]) || sample.starts(with: [0xFE, 0xFF]) {
            return true
        }
        if TextDecoding.utf16EncodingWithoutBOM(data: data) != nil {
            return true
        }
        // 统计 NUL 与其它控制字符（\t \n \r 除外）占比
        var suspicious = 0
        for byte in sample {
            if byte == 0 || (byte < 0x09) || (byte > 0x0D && byte < 0x20) {
                suspicious += 1
            }
        }
        return Double(suspicious) / Double(sample.count) < 0.02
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

    /// 无章节标题时按约 6000 字切分（尽量在段落边界断开）。
    /// 用 NSString 下标推进，整体 O(n)；旧实现对 Substring 反复 .count
    /// 在几 MB 无标题文本上是 O(n²)，会像卡死一样长时间无反应。
    private static func chaptersByLength(text: String) -> [Chapter] {
        let nsText = text.trimmed as NSString
        guard nsText.length > 0 else { return [] }
        let targetLength = 6000
        var chapters: [Chapter] = []
        var start = 0
        while start < nsText.length {
            let remaining = nsText.length - start
            var end = min(start + targetLength, nsText.length)
            if remaining > targetLength {
                // 在窗口后半段找段落边界，避免切得太碎
                let searchRange = NSRange(
                    location: start + targetLength / 2,
                    length: targetLength / 2
                )
                let breakRange = nsText.range(
                    of: "\n\n",
                    options: .backwards,
                    range: searchRange
                )
                if breakRange.location != NSNotFound {
                    end = breakRange.location
                }
            }
            let content = nsText
                .substring(with: NSRange(location: start, length: end - start))
                .trimmed
            if !content.isEmpty {
                chapters.append(Chapter(
                    index: chapters.count,
                    title: "第\(chapters.count + 1)部分",
                    content: content
                ))
            }
            start = end
            // 跳过段间空白，避免空章与死循环
            while start < nsText.length {
                let scalar = nsText.character(at: start)
                if scalar == 0x0A || scalar == 0x20 || scalar == 0x09 {
                    start += 1
                } else {
                    break
                }
            }
        }
        return chapters
    }
}
