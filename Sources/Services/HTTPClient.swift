import Foundation

enum TextDecoding {
    /// GB_18030 编码（兼容 GBK / GB2312）
    static var gb18030: String.Encoding {
        let cfEncoding = CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
        let nsEncoding = CFStringConvertEncodingToNSStringEncoding(cfEncoding)
        return String.Encoding(rawValue: nsEncoding)
    }

    /// 按 charset 提示解码；无提示时先试 UTF-8，失败再试 GB_18030。
    static func decode(data: Data, charsetHint: String?) -> String {
        if let hint = charsetHint?.lowercased() {
            if hint.contains("gb") {
                if let text = String(data: data, encoding: gb18030) { return text }
            } else if hint.contains("utf") {
                if let text = String(data: data, encoding: .utf8) { return text }
            }
        }
        if let text = String(data: data, encoding: .utf8) { return text }
        if let text = String(data: data, encoding: gb18030) { return text }
        return String(decoding: data, as: UTF8.self)
    }

    /// 从 HTML 头部 meta 里猜 charset
    static func metaCharset(in data: Data) -> String? {
        let head = data.prefix(4096)
        guard let text = String(data: head, encoding: .ascii)?.lowercased()
                ?? String(data: head, encoding: .isoLatin1)?.lowercased() else {
            return nil
        }
        guard let range = text.range(of: "charset") else { return nil }
        let tail = text[range.upperBound...].prefix(40)
        if tail.contains("gb") { return "gb18030" }
        if tail.contains("utf") { return "utf-8" }
        return nil
    }
}

enum HTTPClientError: LocalizedError {
    case invalidURL(String)
    case badStatus(Int)
    case emptyResponse

    var errorDescription: String? {
        switch self {
        case .invalidURL(let url): return "地址无效：\(url)"
        case .badStatus(let code): return "请求失败（HTTP \(code)）"
        case .emptyResponse: return "服务器返回为空"
        }
    }
}

/// URLSession 抓取网页并解码为字符串，返回最终 URL（处理重定向后的相对链接补全）。
struct HTTPClient: Sendable {
    static let userAgent =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) " +
        "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"

    func fetchString(
        urlString: String,
        method: String = "GET",
        body: String? = nil,
        extraHeaders: [String: String] = [:]
    ) async throws -> (html: String, finalURL: URL) {
        guard let url = URL(string: urlString) else {
            throw HTTPClientError.invalidURL(urlString)
        }
        var request = URLRequest(url: url, timeoutInterval: 25)
        request.httpMethod = method
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(
            "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
            forHTTPHeaderField: "Accept"
        )
        request.setValue("zh-CN,zh;q=0.9", forHTTPHeaderField: "Accept-Language")
        for (key, value) in extraHeaders {
            request.setValue(value, forHTTPHeaderField: key)
        }
        if let body {
            request.httpBody = body.data(using: .utf8)
            if request.value(forHTTPHeaderField: "Content-Type") == nil {
                request.setValue(
                    "application/x-www-form-urlencoded",
                    forHTTPHeaderField: "Content-Type"
                )
            }
        }

        let (data, response) = try await URLSession.shared.data(for: request)
        guard !data.isEmpty else { throw HTTPClientError.emptyResponse }
        var charsetHint: String? = nil
        var finalURL = url
        if let http = response as? HTTPURLResponse {
            guard (200..<400).contains(http.statusCode) else {
                throw HTTPClientError.badStatus(http.statusCode)
            }
            if let responseURL = http.url { finalURL = responseURL }
            if let contentType = http.value(forHTTPHeaderField: "Content-Type"),
               let range = contentType.lowercased().range(of: "charset=") {
                charsetHint = String(contentType[range.upperBound...])
                    .trimmingCharacters(in: CharacterSet(charactersIn: "\"' ;"))
            }
        }
        if charsetHint == nil {
            charsetHint = TextDecoding.metaCharset(in: data)
        }
        let html = TextDecoding.decode(data: data, charsetHint: charsetHint)
        return (html, finalURL)
    }
}
