import Foundation
import Compression

// MARK: - 导入分发

/// 统一导入入口：按文件头 / 扩展名判断格式，TXT 与 EPUB 分别解析，
/// 不支持的格式给出明确报错，绝不静默失败。
enum BookImporter {

    enum ImportError: LocalizedError {
        case unsupportedFormat(String)
        case notEPUB
        case emptyFile

        var errorDescription: String? {
            switch self {
            case .unsupportedFormat(let ext):
                return "暂不支持 \(ext) 格式，请先转成 TXT 或 EPUB 再导入"
            case .notEPUB:
                return "这个文件是压缩包，但不是 EPUB 电子书"
            case .emptyFile:
                return "文件是空的"
            }
        }
    }

    /// 已知不支持的电子书 / 文档格式，选到时直接说明原因
    private static let unsupportedExtensions: Set<String> = [
        "mobi", "azw", "azw3", "azw4", "kfx", "pdf", "doc", "docx",
        "rtf", "fb2", "djvu", "chm", "umd", "pdb", "lit", "opf",
    ]

    static func importBook(url: URL) throws -> TextImporter.ImportedBook {
        let accessing = url.startAccessingSecurityScopedResource()
        defer {
            if accessing { url.stopAccessingSecurityScopedResource() }
        }
        let data = try TextImporter.readDataCoordinated(url: url)
        guard !data.isEmpty else { throw ImportError.emptyFile }

        let ext = url.pathExtension.lowercased()
        let fileName = url.deletingPathExtension().lastPathComponent

        // PDF 文件头（扩展名可能被改掉，一并识别）
        if data.starts(with: [0x25, 0x50, 0x44, 0x46]) { // %PDF
            throw ImportError.unsupportedFormat("pdf")
        }
        if unsupportedExtensions.contains(ext) {
            throw ImportError.unsupportedFormat(ext)
        }

        let isZip = data.starts(with: [0x50, 0x4B, 0x03, 0x04]) // PK\x03\x04
        if isZip || ext == "epub" {
            guard isZip else {
                throw EPUBImporter.EPUBError.invalidEPUB("文件头不是 ZIP，EPUB 文件可能已损坏")
            }
            let zip = try ZipArchive(data: data)
            // EPUB 特征：含 mimetype 条目或 META-INF/container.xml
            let looksLikeEPUB = zip.entry(named: "mimetype") != nil
                || zip.entry(named: "META-INF/container.xml") != nil
            guard looksLikeEPUB else { throw ImportError.notEPUB }
            return try EPUBImporter.importEPUB(zip: zip, fallbackTitle: fileName)
        }

        return try TextImporter.importTXT(data: data, title: fileName)
    }
}

// MARK: - 最小 ZIP 读取器

/// 只读 ZIP：解析中央目录，支持 stored / deflate、ZIP64 尺寸与偏移。
/// 加密条目与其它压缩方法明确报错，不崩溃。
struct ZipArchive {

    struct Entry {
        var name: String
        var method: UInt16
        var flags: UInt16
        var compressedSize: UInt64
        var uncompressedSize: UInt64
        var localHeaderOffset: UInt64
    }

    enum ZipError: LocalizedError {
        case invalid(String)
        case encrypted(String)
        case unsupportedMethod(UInt16, String)
        case decompressFailed(String)
        case tooLarge(String)

        var errorDescription: String? {
            switch self {
            case .invalid(let detail):
                return "EPUB 文件损坏（\(detail)）"
            case .encrypted(let name):
                return "EPUB 内文件已加密，无法导入（\(name)）"
            case .unsupportedMethod(let method, let name):
                return "EPUB 使用了不支持的压缩方式（方法 \(method)：\(name)）"
            case .decompressFailed(let name):
                return "EPUB 解压失败（\(name)），文件可能已损坏"
            case .tooLarge(let detail):
                return "EPUB 过大，已停止导入（\(detail)）"
            }
        }
    }

    private let bytes: [UInt8]
    private(set) var entries: [Entry] = []
    private var entriesByName: [String: Entry] = [:]

    /// 防 zip 炸弹：解压后总量上限
    private static let maxTotalUncompressed: UInt64 = 512 * 1024 * 1024
    private static let maxEntryUncompressed: UInt64 = 128 * 1024 * 1024

    init(data: Data) throws {
        bytes = [UInt8](data)
        try parseCentralDirectory()
    }

    func entry(named name: String) -> Entry? {
        entriesByName[Self.normalize(name)]
    }

    func data(forEntryNamed name: String) throws -> Data? {
        guard let entry = entry(named: name) else { return nil }
        return try data(for: entry)
    }

    func data(for entry: Entry) throws -> Data {
        if entry.flags & 0x0001 != 0 {
            throw ZipError.encrypted(entry.name)
        }
        guard entry.uncompressedSize <= Self.maxEntryUncompressed else {
            throw ZipError.tooLarge(entry.name)
        }
        let offset = entry.localHeaderOffset
        guard offset + 30 <= UInt64(bytes.count),
              readUInt32(at: Int(offset)) == 0x04034b50 else {
            throw ZipError.invalid("找不到条目数据：\(entry.name)")
        }
        let nameLength = Int(readUInt16(at: Int(offset) + 26))
        let extraLength = Int(readUInt16(at: Int(offset) + 28))
        let dataStart = Int(offset) + 30 + nameLength + extraLength
        let compressedSize = Int(entry.compressedSize)
        guard dataStart >= 0, dataStart + compressedSize <= bytes.count else {
            throw ZipError.invalid("条目数据越界：\(entry.name)")
        }
        let compressed = Array(bytes[dataStart ..< dataStart + compressedSize])

        switch entry.method {
        case 0: // stored
            return Data(compressed)
        case 8: // deflate（ZIP 里是 raw deflate，Compression 框架的 ZLIB 即此格式）
            return try Self.inflate(compressed, expectedSize: Int(entry.uncompressedSize), name: entry.name)
        default:
            throw ZipError.unsupportedMethod(entry.method, entry.name)
        }
    }

    private static func inflate(_ compressed: [UInt8], expectedSize: Int, name: String) throws -> Data {
        if expectedSize == 0 { return Data() }
        var destination = [UInt8](repeating: 0, count: expectedSize)
        let decodedCount = compressed.withUnsafeBufferPointer { srcBuffer -> Int in
            guard let srcBase = srcBuffer.baseAddress else { return 0 }
            return destination.withUnsafeMutableBufferPointer { dstBuffer -> Int in
                guard let dstBase = dstBuffer.baseAddress else { return 0 }
                return compression_decode_buffer(
                    dstBase, expectedSize,
                    srcBase, compressed.count,
                    nil, COMPRESSION_ZLIB
                )
            }
        }
        guard decodedCount == expectedSize else {
            throw ZipError.decompressFailed(name)
        }
        return Data(destination)
    }

    // MARK: 中央目录解析

    private mutating func parseCentralDirectory() throws {
        guard bytes.count >= 22 else { throw ZipError.invalid("文件太小") }

        // 从尾部找 EOCD（签名 0x06054b50），注释最长 64KB
        let searchStart = max(0, bytes.count - (22 + 65535))
        var eocdOffset: Int? = nil
        var i = bytes.count - 22
        while i >= searchStart {
            if readUInt32(at: i) == 0x06054b50 {
                eocdOffset = i
                break
            }
            i -= 1
        }
        guard let eocd = eocdOffset else {
            throw ZipError.invalid("找不到 ZIP 目录")
        }

        var entryCount = UInt64(readUInt16(at: eocd + 10))
        var directoryOffset = UInt64(readUInt32(at: eocd + 16))

        // ZIP64：EOCD 里出现 0xFFFF / 0xFFFFFFFF 时去读 ZIP64 记录
        if entryCount == 0xFFFF || directoryOffset == 0xFFFFFFFF {
            let locatorOffset = eocd - 20
            guard locatorOffset >= 0,
                  readUInt32(at: locatorOffset) == 0x07064b50 else {
                throw ZipError.invalid("ZIP64 目录定位失败")
            }
            let zip64Offset = readUInt64(at: locatorOffset + 8)
            guard zip64Offset + 56 <= UInt64(bytes.count),
                  readUInt32(at: Int(zip64Offset)) == 0x06064b50 else {
                throw ZipError.invalid("ZIP64 目录损坏")
            }
            entryCount = readUInt64(at: Int(zip64Offset) + 32)
            directoryOffset = readUInt64(at: Int(zip64Offset) + 48)
        }

        guard entryCount <= 100_000 else {
            throw ZipError.tooLarge("条目数 \(entryCount)")
        }

        var cursor = directoryOffset
        var totalUncompressed: UInt64 = 0
        for _ in 0 ..< entryCount {
            guard cursor + 46 <= UInt64(bytes.count),
                  readUInt32(at: Int(cursor)) == 0x02014b50 else {
                throw ZipError.invalid("中央目录损坏")
            }
            let base = Int(cursor)
            let flags = readUInt16(at: base + 8)
            let method = readUInt16(at: base + 10)
            var compressedSize = UInt64(readUInt32(at: base + 20))
            var uncompressedSize = UInt64(readUInt32(at: base + 24))
            let nameLength = Int(readUInt16(at: base + 28))
            let extraLength = Int(readUInt16(at: base + 30))
            let commentLength = Int(readUInt16(at: base + 32))
            var localHeaderOffset = UInt64(readUInt32(at: base + 42))

            let nameStart = base + 46
            let extraStart = nameStart + nameLength
            let recordEnd = extraStart + extraLength + commentLength
            guard recordEnd <= bytes.count else {
                throw ZipError.invalid("中央目录越界")
            }
            let nameBytes = Array(bytes[nameStart ..< nameStart + nameLength])
            let name = Self.decodeEntryName(nameBytes, flags: flags)

            // ZIP64 扩展字段（0x0001）：按顺序补齐被写成 0xFFFFFFFF 的字段
            if uncompressedSize == 0xFFFFFFFF || compressedSize == 0xFFFFFFFF
                || localHeaderOffset == 0xFFFFFFFF {
                var extraCursor = extraStart
                let extraEnd = extraStart + extraLength
                while extraCursor + 4 <= extraEnd {
                    let fieldID = readUInt16(at: extraCursor)
                    let fieldSize = Int(readUInt16(at: extraCursor + 2))
                    let fieldStart = extraCursor + 4
                    guard fieldStart + fieldSize <= extraEnd else { break }
                    if fieldID == 0x0001 {
                        var p = fieldStart
                        if uncompressedSize == 0xFFFFFFFF, p + 8 <= fieldStart + fieldSize {
                            uncompressedSize = readUInt64(at: p); p += 8
                        }
                        if compressedSize == 0xFFFFFFFF, p + 8 <= fieldStart + fieldSize {
                            compressedSize = readUInt64(at: p); p += 8
                        }
                        if localHeaderOffset == 0xFFFFFFFF, p + 8 <= fieldStart + fieldSize {
                            localHeaderOffset = readUInt64(at: p); p += 8
                        }
                    }
                    extraCursor = fieldStart + fieldSize
                }
            }

            totalUncompressed += uncompressedSize
            guard totalUncompressed <= Self.maxTotalUncompressed else {
                throw ZipError.tooLarge("解压后超过 512MB")
            }

            let entry = Entry(
                name: name,
                method: method,
                flags: flags,
                compressedSize: compressedSize,
                uncompressedSize: uncompressedSize,
                localHeaderOffset: localHeaderOffset
            )
            entries.append(entry)
            entriesByName[Self.normalize(name)] = entry
            cursor = UInt64(recordEnd)
        }
    }

    private static func normalize(_ name: String) -> String {
        var result = name.replacingOccurrences(of: "\\", with: "/")
        while result.hasPrefix("./") { result = String(result.dropFirst(2)) }
        while result.hasPrefix("/") { result = String(result.dropFirst()) }
        return result
    }

    private static func decodeEntryName(_ nameBytes: [UInt8], flags: UInt16) -> String {
        let data = Data(nameBytes)
        if flags & 0x0800 != 0, let utf8 = String(data: data, encoding: .utf8) {
            return utf8
        }
        return TextDecoding.decode(data: data)
    }

    private func readUInt16(at offset: Int) -> UInt16 {
        UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
    }

    private func readUInt32(at offset: Int) -> UInt32 {
        UInt32(bytes[offset])
            | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 3]) << 24)
    }

    private func readUInt64(at offset: Int) -> UInt64 {
        UInt64(readUInt32(at: offset)) | (UInt64(readUInt32(at: offset + 4)) << 32)
    }
}

// MARK: - EPUB 解析

enum EPUBImporter {

    enum EPUBError: LocalizedError {
        case invalidEPUB(String)
        case drmProtected
        case noReadableContent

        var errorDescription: String? {
            switch self {
            case .invalidEPUB(let detail):
                return "EPUB 解析失败：\(detail)"
            case .drmProtected:
                return "这本 EPUB 带 DRM 加密，无法导入"
            case .noReadableContent:
                return "EPUB 里没有可读正文"
            }
        }
    }

    struct ManifestItem {
        var href: String
        var mediaType: String
        var properties: String
    }

    static func importEPUB(zip: ZipArchive, fallbackTitle: String) throws -> TextImporter.ImportedBook {
        try checkDRM(zip: zip)

        let opfPath = try findOPFPath(zip: zip)
        guard let opfData = try zip.data(forEntryNamed: opfPath) else {
            throw EPUBError.invalidEPUB("找不到 OPF 文件")
        }
        let opf = OPFParser.parse(data: opfData)
        let opfDirectory = (opfPath as NSString).deletingLastPathComponent

        func resolve(_ href: String) -> String {
            resolvePath(href: href, relativeTo: opfDirectory)
        }

        // 目录标题：优先 EPUB3 nav，其次 EPUB2 toc.ncx
        var tocTitles: [String: String] = [:]
        if let navItem = opf.manifest.values.first(where: {
            $0.properties.split(separator: " ").contains("nav")
        }), let navData = try? zip.data(forEntryNamed: resolve(navItem.href)) {
            tocTitles = parseNavTitles(data: navData, navDirectory: (resolve(navItem.href) as NSString).deletingLastPathComponent)
        }
        if tocTitles.isEmpty {
            let ncxItem = opf.spineTocID.flatMap { opf.manifest[$0] }
                ?? opf.manifest.values.first(where: { $0.mediaType == "application/x-dtbncx+xml" })
            if let ncxItem,
               let ncxData = try? zip.data(forEntryNamed: resolve(ncxItem.href)) {
                tocTitles = parseNCXTitles(
                    data: ncxData,
                    ncxDirectory: (resolve(ncxItem.href) as NSString).deletingLastPathComponent
                )
            }
        }

        var chapters: [Chapter] = []
        for spineItem in opf.spine {
            guard let item = opf.manifest[spineItem.idref] else { continue }
            if spineItem.linear == "no" { continue }
            if item.properties.split(separator: " ").contains("nav") { continue }
            let isDocument = item.mediaType == "application/xhtml+xml"
                || item.mediaType == "text/html"
                || item.href.lowercased().hasSuffix(".xhtml")
                || item.href.lowercased().hasSuffix(".html")
                || item.href.lowercased().hasSuffix(".htm")
            guard isDocument else { continue }

            let path = resolve(item.href)
            guard let data = try zip.data(forEntryNamed: path) else { continue }
            let html = TextDecoding.decode(data: data)
            var text = extractText(fromHTML: html)

            var title = tocTitles[path]
                ?? extractHeadingTitle(fromHTML: html)
                ?? "第\(chapters.count + 1)章"
            title = title.trimmed
            if title.isEmpty { title = "第\(chapters.count + 1)章" }

            // 正文首行与标题重复时去掉，避免阅读页标题出现两次
            if let firstNewline = text.firstIndex(of: "\n") {
                let firstLine = String(text[..<firstNewline]).trimmed
                if firstLine == title {
                    text = String(text[text.index(after: firstNewline)...]).trimmed
                }
            } else if text.trimmed == title {
                text = ""
            }

            // 封面页等无正文页面跳过
            if text.trimmed.isEmpty { continue }
            let lowerPath = path.lowercased()
            if (lowerPath.contains("cover") || title == "封面") && text.count < 30 {
                continue
            }

            chapters.append(Chapter(index: chapters.count, title: title, content: text))
        }

        guard !chapters.isEmpty else { throw EPUBError.noReadableContent }

        let title = opf.title?.trimmed
        return TextImporter.ImportedBook(
            title: (title?.isEmpty == false) ? title! : fallbackTitle,
            author: opf.creators.joined(separator: "、"),
            chapters: chapters
        )
    }

    // MARK: DRM 检查

    private static func checkDRM(zip: ZipArchive) throws {
        guard let data = try zip.data(forEntryNamed: "META-INF/encryption.xml") else {
            return
        }
        let xml = TextDecoding.decode(data: data)
        // 字体混淆也写 encryption.xml，只加密字体时不算 DRM
        let uris = matches(in: xml, pattern: "URI\\s*=\\s*\"([^\"]+)\"")
            .compactMap { $0.first }
        let fontExtensions = [".ttf", ".otf", ".woff", ".woff2", ".eot"]
        let hasContentEncryption = uris.contains { uri in
            !fontExtensions.contains(where: { uri.lowercased().hasSuffix($0) })
        }
        if hasContentEncryption {
            throw EPUBError.drmProtected
        }
    }

    // MARK: container.xml

    private static func findOPFPath(zip: ZipArchive) throws -> String {
        if let data = try zip.data(forEntryNamed: "META-INF/container.xml") {
            let xml = TextDecoding.decode(data: data)
            if let path = matches(in: xml, pattern: "full-path\\s*=\\s*\"([^\"]+)\"")
                .first?.first, !path.isEmpty {
                return resolvePath(href: path, relativeTo: "")
            }
        }
        // 兜底：找任意 .opf 条目
        if let opfEntry = zip.entries.first(where: {
            $0.name.lowercased().hasSuffix(".opf")
        }) {
            return opfEntry.name
        }
        throw EPUBError.invalidEPUB("找不到 container.xml / OPF")
    }

    // MARK: 路径处理

    /// href 相对目录解析：去 fragment、百分号解码、处理 . 与 ..
    static func resolvePath(href: String, relativeTo directory: String) -> String {
        var path = href
        if let hashIndex = path.firstIndex(of: "#") {
            path = String(path[..<hashIndex])
        }
        path = path.removingPercentEncoding ?? path
        let combined = directory.isEmpty ? path : directory + "/" + path
        var components: [String] = []
        for part in combined.split(separator: "/") {
            switch part {
            case ".":
                continue
            case "..":
                if !components.isEmpty { components.removeLast() }
            default:
                components.append(String(part))
            }
        }
        return components.joined(separator: "/")
    }

    // MARK: 目录（nav / ncx）标题

    private static func parseNavTitles(data: Data, navDirectory: String) -> [String: String] {
        var html = TextDecoding.decode(data: data)
        // 优先只取 toc 导航段，避免把 landmarks 等链接混进来
        if let tocRange = html.range(
            of: "<nav[^>]*(epub:type|type)\\s*=\\s*\"[^\"]*toc[^\"]*\"[^>]*>",
            options: [.regularExpression, .caseInsensitive]
        ) {
            let rest = html[tocRange.lowerBound...]
            if let endRange = rest.range(of: "</nav>", options: .caseInsensitive) {
                html = String(rest[..<endRange.upperBound])
            }
        }
        var titles: [String: String] = [:]
        for groups in matches(
            in: html,
            pattern: "<a[^>]*href\\s*=\\s*\"([^\"]+)\"[^>]*>(.*?)</a>",
            options: [.caseInsensitive, .dotMatchesLineSeparators]
        ) {
            guard groups.count >= 2 else { continue }
            let title = extractText(fromHTML: groups[1])
                .components(separatedBy: "\n")
                .joined(separator: " ")
                .trimmed
            guard !title.isEmpty else { continue }
            let path = resolvePath(href: groups[0], relativeTo: navDirectory)
            if titles[path] == nil { titles[path] = title }
        }
        return titles
    }

    private static func parseNCXTitles(data: Data, ncxDirectory: String) -> [String: String] {
        let xml = TextDecoding.decode(data: data)
        var titles: [String: String] = [:]
        // NCX 结构：<navLabel><text>标题</text></navLabel><content src="路径"/>
        for groups in matches(
            in: xml,
            pattern: "<text>(.*?)</text>\\s*</navLabel>\\s*<content[^>]*src\\s*=\\s*\"([^\"]+)\"",
            options: [.caseInsensitive, .dotMatchesLineSeparators]
        ) {
            guard groups.count >= 2 else { continue }
            let title = decodeEntities(groups[0]).trimmed
            guard !title.isEmpty else { continue }
            let path = resolvePath(href: groups[1], relativeTo: ncxDirectory)
            if titles[path] == nil { titles[path] = title }
        }
        return titles
    }

    // MARK: XHTML 正文提取

    static func extractText(fromHTML html: String) -> String {
        var text = html
        // 去掉 head / script / style 整块
        for tag in ["head", "script", "style"] {
            text = replacing(
                in: text,
                pattern: "<\(tag)\\b[^>]*>.*?</\(tag)>",
                with: "\n",
                options: [.caseInsensitive, .dotMatchesLineSeparators]
            )
        }
        // 块级标签转换行（阅读器按行加段首缩进，段落一行）
        text = replacing(
            in: text,
            pattern: "<br\\b[^>]*>",
            with: "\n",
            options: .caseInsensitive
        )
        text = replacing(
            in: text,
            pattern: "</(p|div|h[1-6]|li|tr|blockquote|section|article|header|footer|figure|figcaption|table|ul|ol)>",
            with: "\n",
            options: .caseInsensitive
        )
        text = replacing(
            in: text,
            pattern: "<hr\\b[^>]*>",
            with: "\n",
            options: .caseInsensitive
        )
        // 去掉剩余标签
        text = replacing(in: text, pattern: "<[^>]+>", with: "")
        text = decodeEntities(text)

        let lines = text
            .components(separatedBy: "\n")
            .map { line in
                line.replacingOccurrences(
                    of: "[ \\t　]+",
                    with: " ",
                    options: .regularExpression
                ).trimmed
            }
            .filter { !$0.isEmpty }
        return lines.joined(separator: "\n")
    }

    private static func extractHeadingTitle(fromHTML html: String) -> String? {
        for tag in ["h1", "h2", "h3", "title"] {
            if let inner = matches(
                in: html,
                pattern: "<\(tag)\\b[^>]*>(.*?)</\(tag)>",
                options: [.caseInsensitive, .dotMatchesLineSeparators]
            ).first?.first {
                let title = extractText(fromHTML: inner)
                    .components(separatedBy: "\n")
                    .joined(separator: " ")
                    .trimmed
                if !title.isEmpty { return title }
            }
        }
        return nil
    }

    static func decodeEntities(_ text: String) -> String {
        var result = text
        let named: [(String, String)] = [
            ("&nbsp;", " "), ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"),
            ("&quot;", "\""), ("&apos;", "'"), ("&#39;", "'"),
            ("&mdash;", "—"), ("&ndash;", "–"), ("&hellip;", "…"),
            ("&ldquo;", "“"), ("&rdquo;", "”"),
            ("&lsquo;", "‘"), ("&rsquo;", "’"),
            ("&middot;", "·"), ("&copy;", "©"), ("&reg;", "®"),
            ("&trade;", "™"), ("&deg;", "°"), ("&bull;", "•"),
            ("&laquo;", "«"), ("&raquo;", "»"), ("&times;", "×"),
            ("&divide;", "÷"), ("&plusmn;", "±"), ("&sect;", "§"),
            ("&para;", "¶"), ("&emsp;", "　"), ("&ensp;", " "),
            ("&thinsp;", " "), ("&zwnj;", ""), ("&zwj;", ""),
        ]
        for (entity, replacement) in named {
            result = result.replacingOccurrences(of: entity, with: replacement)
        }
        // 数字实体 &#123; / &#x1F600;
        for groups in matches(in: result, pattern: "&#(x[0-9a-fA-F]+|[0-9]+);") {
            guard let code = groups.first else { continue }
            let value: UInt32?
            if code.hasPrefix("x") || code.hasPrefix("X") {
                value = UInt32(code.dropFirst(), radix: 16)
            } else {
                value = UInt32(code)
            }
            if let value, let scalar = Unicode.Scalar(value) {
                result = result.replacingOccurrences(
                    of: "&#\(code);",
                    with: String(scalar)
                )
            }
        }
        return result
    }

    // MARK: 正则小工具

    /// 返回每个匹配的捕获组（不含整段匹配）
    static func matches(
        in text: String,
        pattern: String,
        options: NSRegularExpression.Options = []
    ) -> [[String]] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else {
            return []
        }
        let nsText = text as NSString
        return regex.matches(
            in: text,
            range: NSRange(location: 0, length: nsText.length)
        ).map { match in
            (1 ..< match.numberOfRanges).map { group in
                let range = match.range(at: group)
                return range.location == NSNotFound ? "" : nsText.substring(with: range)
            }
        }
    }

    private static func replacing(
        in text: String,
        pattern: String,
        with template: String,
        options: NSRegularExpression.Options = []
    ) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else {
            return text
        }
        return regex.stringByReplacingMatches(
            in: text,
            range: NSRange(location: 0, length: (text as NSString).length),
            withTemplate: template
        )
    }
}

// MARK: - OPF 解析（XMLParser）

private final class OPFParser: NSObject, XMLParserDelegate {
    var title: String?
    var creators: [String] = []
    var manifest: [String: EPUBImporter.ManifestItemAlias] = [:]
    var spine: [(idref: String, linear: String?)] = []
    var spineTocID: String?

    private var currentElement = ""
    private var currentText = ""

    static func parse(data: Data) -> OPFParser {
        let parser = OPFParser()
        let xmlParser = XMLParser(data: data)
        xmlParser.delegate = parser
        xmlParser.shouldProcessNamespaces = false
        _ = xmlParser.parse()
        return parser
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        currentElement = elementName
        currentText = ""
        switch elementName {
        case "item":
            if let id = attributeDict["id"], let href = attributeDict["href"] {
                manifest[id] = EPUBImporter.ManifestItemAlias(
                    href: href,
                    mediaType: attributeDict["media-type"] ?? "",
                    properties: attributeDict["properties"] ?? ""
                )
            }
        case "spine":
            spineTocID = attributeDict["toc"]
        case "itemref":
            if let idref = attributeDict["idref"] {
                spine.append((idref: idref, linear: attributeDict["linear"]))
            }
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        currentText += string
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let text = currentText.trimmed
        switch elementName {
        case "dc:title":
            if title == nil, !text.isEmpty { title = text }
        case "dc:creator":
            if !text.isEmpty { creators.append(text) }
        default:
            break
        }
        currentText = ""
    }
}

extension EPUBImporter {
    /// OPFParser 在文件作用域外需要访问 manifest 条目类型
    typealias ManifestItemAlias = ManifestItem
}
