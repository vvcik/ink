import Combine
import CryptoKit
import Foundation
import Security
import UIKit

// MARK: - Keychain（WebDAV 密码只存这里，不进任何 JSON）

enum KeychainStore {
    private static let service = "com.ink.novelreader.webdav"

    static func save(_ value: String, account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
        guard !value.isEmpty else { return }
        var attributes = query
        attributes[kSecValueData as String] = Data(value.utf8)
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(attributes as CFDictionary, nil)
    }

    static func load(account: String) -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return "" }
        return String(decoding: data, as: UTF8.self)
    }
}

// MARK: - 同步数据模型

/// 删除记录：防止已删的书/书签被另一台设备同步回来复活。
struct SyncTombstone: Codable, Equatable, Sendable {
    var id: UUID
    var deletedAt: Date
}

/// 远程清单里一本书的条目：元数据 + 章节文件信息。
struct SyncBookEntry: Codable, Sendable {
    var book: Book
    /// 远程相对路径，如 books/<bookID>.json（本地导入时不保留源文件，
    /// 同步的是解析后的章节 JSON，另一台设备下载后可直接阅读）
    var fileName: String
    var fileSize: Int64
    /// 章节文件内容的 SHA-256（十六进制），判同/判变更用
    var contentHash: String
    /// 元数据/进度最后更新时间（max(addedAt, lastReadAt, metadataUpdatedAt)）
    var updatedAt: Date

    init(book: Book, fileName: String, fileSize: Int64, contentHash: String, updatedAt: Date) {
        self.book = book
        self.fileName = fileName
        self.fileSize = fileSize
        self.contentHash = contentHash
        self.updatedAt = updatedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        book = try container.decode(Book.self, forKey: .book)
        fileName = try container.decodeIfPresent(String.self, forKey: .fileName)
            ?? "books/\(book.id.uuidString).json"
        fileSize = try container.decodeIfPresent(Int64.self, forKey: .fileSize) ?? 0
        contentHash = try container.decodeIfPresent(String.self, forKey: .contentHash) ?? ""
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? book.addedAt
    }

    private enum CodingKeys: String, CodingKey {
        case book, fileName, fileSize, contentHash, updatedAt
    }
}

/// 远程目录下的 sync.json 清单。
struct SyncManifest: Codable, Sendable {
    var version: Int = 1
    var updatedAt: Date = Date()
    var settings: ReaderSettings? = nil
    var settingsUpdatedAt: Date? = nil
    var books: [SyncBookEntry] = []
    var bookmarks: [Bookmark] = []
    var bookTombstones: [SyncTombstone] = []
    var bookmarkTombstones: [SyncTombstone] = []

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
        settings = try container.decodeIfPresent(ReaderSettings.self, forKey: .settings)
        settingsUpdatedAt = try container.decodeIfPresent(Date.self, forKey: .settingsUpdatedAt)
        books = try container.decodeIfPresent([SyncBookEntry].self, forKey: .books) ?? []
        bookmarks = try container.decodeIfPresent([Bookmark].self, forKey: .bookmarks) ?? []
        bookTombstones = try container.decodeIfPresent([SyncTombstone].self, forKey: .bookTombstones) ?? []
        bookmarkTombstones = try container.decodeIfPresent([SyncTombstone].self, forKey: .bookmarkTombstones) ?? []
    }

    private enum CodingKeys: String, CodingKey {
        case version, updatedAt, settings, settingsUpdatedAt
        case books, bookmarks, bookTombstones, bookmarkTombstones
    }
}

/// 轻量足迹文件 footprint.json：书本无增减时只同步它（几 KB），
/// 不传章节文件、不动全量清单 sync.json。
/// libraryFingerprint 记录生成足迹时的书集指纹（书 id 集合 + 章节哈希），
/// 本机书集与之不一致说明某边增删了书或章节内容变了，需升级全量同步。
struct SyncFootprint: Codable, Sendable {
    struct BookProgress: Codable, Sendable {
        var bookID: UUID
        var chapterIndex: Int
        var pageIndex: Int
        var lastReadAt: Date?
    }

    var version: Int = 1
    var updatedAt: Date = Date()
    var libraryFingerprint: String = ""
    var books: [BookProgress] = []
    var bookmarks: [Bookmark] = []
    var bookmarkTombstones: [SyncTombstone] = []
    var settings: ReaderSettings? = nil
    var settingsUpdatedAt: Date? = nil

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
        libraryFingerprint = try container.decodeIfPresent(String.self, forKey: .libraryFingerprint) ?? ""
        books = try container.decodeIfPresent([BookProgress].self, forKey: .books) ?? []
        bookmarks = try container.decodeIfPresent([Bookmark].self, forKey: .bookmarks) ?? []
        bookmarkTombstones = try container.decodeIfPresent([SyncTombstone].self, forKey: .bookmarkTombstones) ?? []
        settings = try container.decodeIfPresent(ReaderSettings.self, forKey: .settings)
        settingsUpdatedAt = try container.decodeIfPresent(Date.self, forKey: .settingsUpdatedAt)
    }

    private enum CodingKeys: String, CodingKey {
        case version, updatedAt, libraryFingerprint, books
        case bookmarks, bookmarkTombstones, settings, settingsUpdatedAt
    }
}

/// 本机同步状态（Documents/webdav-sync.json，不含密码）。
struct WebDAVLocalState: Codable {
    var serverURL: String = ""
    var username: String = ""
    var remoteDirectory: String = "book"
    var autoSyncEnabled: Bool = true
    var lastSyncAt: Date? = nil
    var lastStatus: String = ""
    var lastSyncSucceeded: Bool? = nil
    /// 本机阅读设置最后修改时间（与远程比大小决定谁覆盖谁）
    var settingsUpdatedAt: Date? = nil
    var bookTombstones: [SyncTombstone] = []
    var bookmarkTombstones: [SyncTombstone] = []
    /// 上次同步完成时每本书章节文件的哈希，用于判断哪边改过内容
    var syncedContentHashes: [String: String] = [:]
    /// 上次同步完成时的书集指纹（书 id 集合 + 章节哈希）。
    /// 与当前书集指纹一致 = 书本无增减、章节内容没变，只需同步足迹。
    var syncedLibraryFingerprint: String? = nil
    /// 上次同步完成时的足迹指纹（进度/书签/设置内容哈希）。
    /// 与当前足迹指纹一致 = 本机足迹没变，自动同步可直接跳过不发请求。
    var syncedFootprintFingerprint: String? = nil
    /// footprint.json 的条件请求校验值（ETag / Last-Modified），304 时跳过下载
    var footprintETag: String? = nil
    var footprintLastModified: String? = nil
    /// sync.json 的条件请求校验值：启动时轻量探活，
    /// 旧版设备只写 sync.json 时靠它发现并合并，不丢进度。
    var manifestETag: String? = nil
    var manifestLastModified: String? = nil
    var manifestUpdatedAt: Date? = nil
    /// 已确认存在的远程目录标识（服务器+账号+目录），确认过后不再每次 MKCOL
    var confirmedDirectoryKey: String? = nil
    /// 本机有未全量同步的书集变更（增删书/章节内容改动）。
    /// 章节内容改动不改变已存哈希，靠这个标记兜底不漏同步。
    var libraryChangePending: Bool = false

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        serverURL = try container.decodeIfPresent(String.self, forKey: .serverURL) ?? ""
        username = try container.decodeIfPresent(String.self, forKey: .username) ?? ""
        remoteDirectory = try container.decodeIfPresent(String.self, forKey: .remoteDirectory) ?? "book"
        autoSyncEnabled = try container.decodeIfPresent(Bool.self, forKey: .autoSyncEnabled) ?? true
        lastSyncAt = try container.decodeIfPresent(Date.self, forKey: .lastSyncAt)
        lastStatus = try container.decodeIfPresent(String.self, forKey: .lastStatus) ?? ""
        lastSyncSucceeded = try container.decodeIfPresent(Bool.self, forKey: .lastSyncSucceeded)
        settingsUpdatedAt = try container.decodeIfPresent(Date.self, forKey: .settingsUpdatedAt)
        bookTombstones = try container.decodeIfPresent([SyncTombstone].self, forKey: .bookTombstones) ?? []
        bookmarkTombstones = try container.decodeIfPresent([SyncTombstone].self, forKey: .bookmarkTombstones) ?? []
        syncedContentHashes = try container.decodeIfPresent([String: String].self, forKey: .syncedContentHashes) ?? [:]
        syncedLibraryFingerprint = try container.decodeIfPresent(String.self, forKey: .syncedLibraryFingerprint)
        syncedFootprintFingerprint = try container.decodeIfPresent(String.self, forKey: .syncedFootprintFingerprint)
        footprintETag = try container.decodeIfPresent(String.self, forKey: .footprintETag)
        footprintLastModified = try container.decodeIfPresent(String.self, forKey: .footprintLastModified)
        manifestETag = try container.decodeIfPresent(String.self, forKey: .manifestETag)
        manifestLastModified = try container.decodeIfPresent(String.self, forKey: .manifestLastModified)
        manifestUpdatedAt = try container.decodeIfPresent(Date.self, forKey: .manifestUpdatedAt)
        confirmedDirectoryKey = try container.decodeIfPresent(String.self, forKey: .confirmedDirectoryKey)
        libraryChangePending = try container.decodeIfPresent(Bool.self, forKey: .libraryChangePending) ?? false
    }

    private enum CodingKeys: String, CodingKey {
        case serverURL, username, remoteDirectory, autoSyncEnabled
        case lastSyncAt, lastStatus, lastSyncSucceeded, settingsUpdatedAt
        case bookTombstones, bookmarkTombstones, syncedContentHashes
        case syncedLibraryFingerprint, syncedFootprintFingerprint
        case footprintETag, footprintLastModified
        case manifestETag, manifestLastModified, manifestUpdatedAt
        case confirmedDirectoryKey, libraryChangePending
    }
}

// MARK: - 错误

enum WebDAVSyncError: LocalizedError {
    case notConfigured
    case invalidServerURL
    case alreadySyncing
    case remoteEmpty
    case http(status: Int, action: String)
    case network(String)
    case invalidRemoteData(String)

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "请先填写 WebDAV 服务器地址和账号"
        case .invalidServerURL:
            return "服务器地址无效，请检查格式（如 https://dav.jianguoyun.com/dav/）"
        case .alreadySyncing:
            return "正在同步中，请稍候"
        case .remoteEmpty:
            return "云端没有同步数据（无清单或清单为空），未做任何覆盖，本地数据保持不变"
        case .http(let status, let action):
            switch status {
            case 401, 403:
                return "\(action)失败（\(status)）：账号或密码错误。坚果云需使用「应用密码」，不是登录密码"
            case 404:
                return "\(action)失败（404）：路径不存在，请检查服务器地址和远程目录"
            case 405:
                return "\(action)失败（405）：服务器不支持此操作，请确认地址是 WebDAV 地址"
            case 409:
                return "\(action)失败（409）：远程目录的父目录不存在，请检查远程目录"
            case 507:
                return "\(action)失败（507）：远程存储空间不足"
            default:
                return "\(action)失败（HTTP \(status)）"
            }
        case .network(let message):
            return "网络错误：\(message)"
        case .invalidRemoteData(let message):
            return "远程数据异常：\(message)"
        }
    }
}

// MARK: - WebDAV 客户端（URLSession + Basic Auth）

struct WebDAVClient {
    /// 服务器根地址（路径以 / 结尾）
    let serverURL: URL
    let username: String
    let password: String

    /// 轻量请求（足迹/清单/探活）用短超时，失败早退省电；
    /// 章节文件传输才放宽（见 request 的 timeout 参数）。
    private var session: URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 120
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }

    func request(method: String, url: URL, body: Data? = nil,
                 headers: [String: String] = [:]) async throws -> (Data, Int) {
        let (data, status, _) = try await requestWithHeaders(
            method: method, url: url, body: body, headers: headers)
        return (data, status)
    }

    /// 带响应头的版本：条件请求要读 ETag / Last-Modified。
    /// timeout 为单请求超时（秒），大文件传输时传大值。
    func requestWithHeaders(method: String, url: URL, body: Data? = nil,
                            headers: [String: String] = [:],
                            timeout: TimeInterval = 20) async throws -> (Data, Int, [String: String]) {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        request.timeoutInterval = timeout
        if !username.isEmpty {
            let credential = Data("\(username):\(password)".utf8).base64EncodedString()
            request.setValue("Basic \(credential)", forHTTPHeaderField: "Authorization")
        }
        for (field, value) in headers {
            request.setValue(value, forHTTPHeaderField: field)
        }
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw WebDAVSyncError.network("服务器响应异常")
            }
            var responseHeaders: [String: String] = [:]
            for (key, value) in http.allHeaderFields {
                if let key = key as? String, let value = value as? String {
                    responseHeaders[key.lowercased()] = value
                }
            }
            return (data, http.statusCode, responseHeaders)
        } catch let error as WebDAVSyncError {
            throw error
        } catch let error as URLError {
            throw WebDAVSyncError.network(Self.describe(error))
        }
    }

    private static func describe(_ error: URLError) -> String {
        switch error.code {
        case .notConnectedToInternet, .networkConnectionLost:
            return "无网络连接"
        case .timedOut:
            return "连接超时"
        case .cannotFindHost, .dnsLookupFailed:
            return "找不到服务器，请检查地址"
        case .cannotConnectToHost:
            return "无法连接服务器"
        case .secureConnectionFailed, .serverCertificateUntrusted,
             .serverCertificateHasBadDate, .serverCertificateHasUnknownRoot:
            return "SSL 证书验证失败"
        case .userAuthenticationRequired:
            return "服务器要求认证，请检查账号密码"
        default:
            return error.localizedDescription
        }
    }
}

/// 强制覆盖方向（不做合并，整份替换）。
enum ForceOverwriteDirection {
    /// 以云端为准完全替换本地，本地独有的书删除
    case cloudToLocal
    /// 以本地为准完全覆盖云端，云端独有的书删除
    case localToCloud
}

// MARK: - 同步管理器

/// WebDAV 同步：书架/进度/书签/设置 + 章节文件。
/// 冲突规则：进度、书签、设置按各自时间戳后写胜出；
/// 删书/删书签记 tombstone 同步删除，避免复活；
/// 章节内容按哈希判同，两边都改过时以更新时间新的一边为准。
@MainActor
final class WebDAVSyncManager: ObservableObject {
    static let shared = WebDAVSyncManager()

    @Published var serverURL: String = "" {
        didSet {
            state.serverURL = serverURL
            if oldValue != serverURL { invalidateSyncBaseline() }
            persistState()
        }
    }
    @Published var username: String = "" {
        didSet {
            state.username = username
            if oldValue != username { invalidateSyncBaseline() }
            persistState()
        }
    }
    /// 密码只存 Keychain
    @Published var password: String = "" {
        didSet { KeychainStore.save(password, account: "password") }
    }
    @Published var remoteDirectory: String = "book" {
        didSet {
            state.remoteDirectory = remoteDirectory
            if oldValue != remoteDirectory { invalidateSyncBaseline() }
            persistState()
        }
    }
    @Published var autoSyncEnabled: Bool = true {
        didSet { state.autoSyncEnabled = autoSyncEnabled; persistState() }
    }
    @Published private(set) var isSyncing = false
    @Published private(set) var isTesting = false
    @Published private(set) var lastSyncAt: Date? = nil
    @Published private(set) var lastStatus: String = ""
    @Published private(set) var lastSyncSucceeded: Bool? = nil

    private var state = WebDAVLocalState()
    private weak var store: LibraryStore?
    private var debounceTask: Task<Void, Never>? = nil
    private var debounceFireAt: Date? = nil
    private var debouncePendingSince: Date? = nil
    private var syncAgainRequested = false
    /// 自动同步失败退避（仅内存：重启后重置）：连续失败次数与下次允许时间
    private var consecutiveAutoFailures = 0
    private var nextAutoSyncAllowedAt: Date? = nil

    /// 换了服务器/账号/目录：旧基线（指纹/校验值/目录确认）全部作废，
    /// 下次同步走全量对齐，避免拿旧服务器的指纹误判「已是最新」。
    private func invalidateSyncBaseline() {
        state.syncedLibraryFingerprint = nil
        state.syncedFootprintFingerprint = nil
        state.footprintETag = nil
        state.footprintLastModified = nil
        state.manifestETag = nil
        state.manifestLastModified = nil
        state.manifestUpdatedAt = nil
        state.confirmedDirectoryKey = nil
    }

    private init() {
        state = FileStore.load(WebDAVLocalState.self, from: "webdav-sync.json") ?? WebDAVLocalState()
        // 远程默认目录改为 book：从未配置过（无服务器地址）且仍是旧默认
        // ink-sync 的，迁到新默认；已配置过的保留原目录，避免找不到同步数据。
        if state.serverURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           state.remoteDirectory == "ink-sync" {
            state.remoteDirectory = "book"
        }
        serverURL = state.serverURL
        username = state.username
        remoteDirectory = state.remoteDirectory
        autoSyncEnabled = state.autoSyncEnabled
        lastSyncAt = state.lastSyncAt
        lastStatus = state.lastStatus
        lastSyncSucceeded = state.lastSyncSucceeded
        password = KeychainStore.load(account: "password")
    }

    func attach(store: LibraryStore) {
        self.store = store
    }

    var isConfigured: Bool {
        !serverURL.trimmingCharacters(in: .whitespaces).isEmpty
            && !username.trimmingCharacters(in: .whitespaces).isEmpty
    }

    // MARK: 复制 / 粘贴同步配置

    /// 复制文本的标识前缀，粘贴时靠它（或 JSON 本身）识别。
    static let configTextPrefix = "ink-webdav-config-v1"

    private struct ConfigPayload: Codable {
        var server: String
        var username: String
        var password: String
        var directory: String
    }

    /// 把当前同步配置打包成可复制文本（含密码，勿外发）。未填地址/账号返回 nil。
    func exportConfigText() -> String? {
        let server = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let user = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !server.isEmpty, !user.isEmpty else { return nil }
        let payload = ConfigPayload(server: server, username: user,
                                    password: password,
                                    directory: remoteDirectory)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(payload),
              let json = String(data: data, encoding: .utf8) else { return nil }
        return Self.configTextPrefix + "\n" + json
    }

    /// 解析粘贴的同步配置并填入落盘（密码进 Keychain）。成功返回提示文案，
    /// 解析失败返回 nil 且不改动现有配置。兼容本 App 复制的格式，
    /// 也兼容多行 key=value（server/username/password/directory）。
    @discardableResult
    func importConfigText(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var payload: ConfigPayload? = nil
        // 优先按 JSON 解析（取文本中第一个 { 到最后一个 }）
        if let start = trimmed.firstIndex(of: "{"),
           let end = trimmed.lastIndex(of: "}"), start < end {
            let json = String(trimmed[start...end])
            if let data = json.data(using: .utf8) {
                payload = try? JSONDecoder().decode(ConfigPayload.self, from: data)
            }
        }
        // 兜底：多行 key=value
        if payload == nil {
            var fields: [String: String] = [:]
            for line in trimmed.split(separator: "\n") {
                let parts = line.split(separator: "=", maxSplits: 1)
                guard parts.count == 2 else { continue }
                let key = parts[0].trimmingCharacters(in: .whitespaces).lowercased()
                fields[key] = String(parts[1]).trimmingCharacters(in: .whitespaces)
            }
            if let server = fields["server"], let user = fields["username"] {
                payload = ConfigPayload(server: server, username: user,
                                        password: fields["password"] ?? "",
                                        directory: fields["directory"] ?? "book")
            }
        }
        guard let payload,
              !payload.server.trimmingCharacters(in: .whitespaces).isEmpty,
              !payload.username.trimmingCharacters(in: .whitespaces).isEmpty else {
            return nil
        }
        // 赋值即经 didSet 落盘（密码进 Keychain）
        serverURL = payload.server
        username = payload.username
        password = payload.password
        let directory = payload.directory.trimmingCharacters(in: .whitespacesAndNewlines)
        remoteDirectory = directory.isEmpty ? "book" : directory
        return "同步配置已粘贴填入，可点「测试连接」验证。"
    }

    // MARK: 本地变更通知（LibraryStore 调用）

    func noteSettingsChanged() {
        state.settingsUpdatedAt = Date()
        persistState()
        scheduleAutoSync(delay: 60)
    }

    /// 阅读足迹变化（进度/书签）：防抖 60 秒合并多次变化，只同步足迹文件。
    func noteProgressChanged() {
        scheduleAutoSync(delay: 60)
    }

    func noteFootprintChanged() {
        scheduleAutoSync(delay: 60)
    }

    /// 书本增减/章节内容变化：需要全量同步，防抖稍短。
    func noteLibraryChanged() {
        state.libraryChangePending = true
        persistState()
        scheduleAutoSync(delay: 20)
    }

    func noteBookDeleted(id: UUID) {
        upsertTombstone(&state.bookTombstones, id: id)
        state.syncedContentHashes[id.uuidString] = nil
        state.libraryChangePending = true
        persistState()
        scheduleAutoSync(delay: 20)
    }

    func noteBookmarkDeleted(id: UUID) {
        upsertTombstone(&state.bookmarkTombstones, id: id)
        persistState()
        scheduleAutoSync(delay: 60)
    }

    // MARK: 自动同步触发（启动 / 退后台 / 变更防抖）

    enum AutoSyncTrigger {
        /// 冷启动：做一次轻量条件检查，拉其他设备的足迹变化
        case launch
        /// 退后台：本机无未同步变更就直接跳过，不发请求
        case background
        /// 变更防抖到期：同退后台，无变更跳过
        case change
    }

    func autoSyncIfEnabled(trigger: AutoSyncTrigger = .launch) {
        guard autoSyncEnabled, isConfigured, store != nil else { return }
        // 失败退避期内不重试（手动同步不受限）
        if let allowedAt = nextAutoSyncAllowedAt, Date() < allowedAt {
            scheduleAutoSync(delay: max(5, allowedAt.timeIntervalSinceNow))
            return
        }
        Task { _ = try? await runSync(manual: false, trigger: trigger) }
    }

    private func scheduleAutoSync(delay: TimeInterval) {
        guard autoSyncEnabled, isConfigured else { return }
        let now = Date()
        if debounceTask == nil { debouncePendingSince = now }
        // 尾随防抖：每次变化都往后推，持续阅读时不频繁同步；
        // 但最长等 5 倍防抖时长，避免一直读一直不推
        let cap = (debouncePendingSince ?? now).addingTimeInterval(delay * 5)
        var fireAt = min(now.addingTimeInterval(delay), cap)
        if let allowedAt = nextAutoSyncAllowedAt, allowedAt > fireAt {
            fireAt = allowedAt
        }
        if let existing = debounceFireAt, existing == fireAt, debounceTask != nil {
            return
        }
        debounceTask?.cancel()
        debounceFireAt = fireAt
        let sleepSeconds = max(0, fireAt.timeIntervalSinceNow)
        debounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(sleepSeconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.debounceTask = nil
            self?.debounceFireAt = nil
            self?.debouncePendingSince = nil
            self?.autoSyncIfEnabled(trigger: .change)
        }
    }

    // MARK: 测试连接（PROPFIND）

    func testConnection() async throws -> String {
        let client = try makeClient()
        isTesting = true
        defer { isTesting = false }
        let body = Data("""
        <?xml version="1.0" encoding="utf-8"?>
        <propfind xmlns="DAV:"><prop><displayname/></prop></propfind>
        """.utf8)
        let (_, status) = try await client.request(
            method: "PROPFIND", url: client.serverURL, body: body,
            headers: ["Depth": "0", "Content-Type": "application/xml; charset=utf-8"]
        )
        guard status == 207 || status == 200 else {
            throw WebDAVSyncError.http(status: status, action: "连接测试")
        }
        return "连接成功，服务器可正常访问"
    }

    // MARK: 同步

    /// 手动「立即同步」：做完整检查（足迹 + 旧清单探活，
    /// 书集有变化时全量），失败抛错由界面明确提示。
    func syncNow() async throws -> String {
        debounceTask?.cancel()
        debounceTask = nil
        debounceFireAt = nil
        debouncePendingSince = nil
        return try await runSync(manual: true, trigger: .launch)
    }

    /// 强制覆盖（界面已二次确认）：失败抛错由界面明确提示。
    func forceOverwrite(direction: ForceOverwriteDirection) async throws -> String {
        debounceTask?.cancel()
        debounceTask = nil
        debounceFireAt = nil
        debouncePendingSince = nil
        return try await runSync(manual: true, overwrite: direction)
    }

    private func runSync(manual: Bool,
                         overwrite: ForceOverwriteDirection? = nil,
                         trigger: AutoSyncTrigger = .change) async throws -> String {
        if isSyncing || isTesting {
            if manual { throw WebDAVSyncError.alreadySyncing }
            syncAgainRequested = true
            return ""
        }
        isSyncing = true
        defer { isSyncing = false }
        do {
            let summary: String
            if let overwrite {
                // 覆盖期间的自动同步请求直接丢弃：覆盖后基线已对齐，
                // 不再补跑合并，免得把刚覆盖掉的旧数据带回来
                syncAgainRequested = false
                summary = try await performForceOverwrite(direction: overwrite)
            } else {
                summary = try await performSmartSync(manual: manual, trigger: trigger)
                // 同步期间又有变更：再跑一轮把最新状态推上去
                if syncAgainRequested {
                    syncAgainRequested = false
                    _ = try await performSmartSync(manual: manual, trigger: .change)
                }
            }
            consecutiveAutoFailures = 0
            nextAutoSyncAllowedAt = nil
            return summary
        } catch {
            syncAgainRequested = false
            if !manual {
                // 自动同步失败指数退避：2/4/8…分钟，上限 60 分钟，不频繁重试耗电
                consecutiveAutoFailures += 1
                let backoffMinutes = min(60.0, pow(2.0, Double(consecutiveAutoFailures)))
                nextAutoSyncAllowedAt = Date().addingTimeInterval(backoffMinutes * 60)
            }
            // 自动同步失败静默：只记状态，不弹窗
            lastStatus = "\(overwrite == nil ? "同步" : "覆盖")失败：\(error.localizedDescription)"
            lastSyncSucceeded = false
            state.lastStatus = lastStatus
            state.lastSyncSucceeded = false
            persistState()
            throw error
        }
    }

    /// 智能分档：书集没变只同步足迹；书集变了走全量。
    /// 退后台/防抖触发且本机指纹与上次同步一致时直接跳过，不发任何请求；
    /// 启动/手动触发做轻量条件检查，拉其他设备的变化。
    private func performSmartSync(manual: Bool, trigger: AutoSyncTrigger) async throws -> String {
        guard let store else { throw WebDAVSyncError.notConfigured }
        let libraryFingerprint = currentLibraryFingerprint(store: store)
        let footprintFingerprint = currentFootprintFingerprint(store: store)
        let libraryDirty = state.libraryChangePending
            || state.syncedLibraryFingerprint != libraryFingerprint
        let footprintDirty = state.syncedFootprintFingerprint != footprintFingerprint

        if !manual, trigger != .launch, !libraryDirty, !footprintDirty {
            return recordSkippedSync()
        }
        if libraryDirty {
            return try await performSync()
        }
        // 书集没变：只同步足迹（内部发现云端书集变了会升级全量）
        return try await performFootprintSync(
            store: store,
            checkLegacyManifest: manual || trigger == .launch)
    }

    /// 无变更跳过：只更新状态文案，不动上次同步时间、不发请求。
    private func recordSkippedSync() -> String {
        let summary = "已是最新，无需同步"
        lastStatus = summary
        lastSyncSucceeded = true
        state.lastStatus = summary
        state.lastSyncSucceeded = true
        persistState()
        return summary
    }

    private func performSync() async throws -> String {
        guard let store else { throw WebDAVSyncError.notConfigured }
        let syncStartedAt = Date()
        let client = try makeClient()
        let rootURL = remoteRootURL(client: client)
        let booksURL = rootURL.appendingPathComponent("books", isDirectory: true)
        let manifestURL = rootURL.appendingPathComponent("sync.json")

        // 退到后台触发时也尽量跑完
        var backgroundTask: UIBackgroundTaskIdentifier = .invalid
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "WebDAVSync") {
            UIApplication.shared.endBackgroundTask(backgroundTask)
            backgroundTask = .invalid
        }
        defer {
            if backgroundTask != .invalid {
                UIApplication.shared.endBackgroundTask(backgroundTask)
            }
        }

        // 1. 确保远程目录存在（确认过后走缓存，不再每次 MKCOL）
        try await ensureRemoteCollections(client: client, rootURL: rootURL, includeBooks: true)

        // 2. 拉远程清单（404 = 首次同步）
        var remote = SyncManifest()
        let (manifestData, manifestStatus, manifestHeaders) =
            try await client.requestWithHeaders(method: "GET", url: manifestURL)
        if manifestStatus == 200 {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            guard let decoded = try? decoder.decode(SyncManifest.self, from: manifestData) else {
                throw WebDAVSyncError.invalidRemoteData("sync.json 解析失败")
            }
            remote = decoded
            state.manifestETag = manifestHeaders["etag"]
            state.manifestLastModified = manifestHeaders["last-modified"]
            state.manifestUpdatedAt = decoded.updatedAt
        } else if manifestStatus != 404 {
            throw WebDAVSyncError.http(status: manifestStatus, action: "下载同步清单")
        }

        // 2b. 云端足迹可能比清单新（其他设备只同步了足迹），并入清单再合并，
        //     免得全量同步把较新的进度/书签/设置覆盖掉
        let footprintURL = rootURL.appendingPathComponent("footprint.json")
        if let (remoteFootprint, _) = await fetchFootprint(client: client, url: footprintURL) {
            mergeFootprint(remoteFootprint, into: &remote)
        }

        // 3. 合并 tombstone
        var bookTombstones = mergeTombstones(state.bookTombstones, remote.bookTombstones)
        var bookmarkTombstones = mergeTombstones(state.bookmarkTombstones, remote.bookmarkTombstones)

        let localBooks = Dictionary(store.books.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let remoteEntries = Dictionary(remote.books.map { ($0.book.id, $0) }, uniquingKeysWith: { first, _ in first })

        // 4. 判定被删除的书：tombstone 比两边书的更新时间都新才删，
        //    否则说明删除后又被重新导入/阅读过，书保留、tombstone 作废
        var deletedBookIDs: Set<UUID> = []
        bookTombstones = bookTombstones.filter { tombstone in
            let localUpdated = localBooks[tombstone.id].map(Self.bookUpdatedAt)
            let remoteUpdated = remoteEntries[tombstone.id]?.updatedAt
            let newest = [localUpdated, remoteUpdated].compactMap { $0 }.max()
            guard let newest else { return true } // 两边都没有，保留防复活
            if tombstone.deletedAt > newest {
                deletedBookIDs.insert(tombstone.id)
                return true
            }
            return false
        }

        // 5. 合并书籍元数据与进度
        var mergedBooks: [UUID: Book] = [:]
        for id in Set(localBooks.keys).union(remoteEntries.keys) where !deletedBookIDs.contains(id) {
            switch (localBooks[id], remoteEntries[id]) {
            case let (local?, entry?):
                var book = local
                // 书名/作者按手动编辑时间后写胜出（从未编辑以加入时间为准），
                // 与阅读进度分开比，避免另一台读过就把改好的书名冲掉
                let localMetaAt = local.metadataUpdatedAt ?? local.addedAt
                let remoteMetaAt = entry.book.metadataUpdatedAt ?? entry.book.addedAt
                if remoteMetaAt > localMetaAt {
                    book.title = entry.book.title
                    book.author = entry.book.author
                    book.coverColorIndex = entry.book.coverColorIndex
                    book.metadataUpdatedAt = entry.book.metadataUpdatedAt
                }
                // 进度按 lastReadAt 后写胜出
                let localRead = local.lastReadAt ?? .distantPast
                let remoteRead = entry.book.lastReadAt ?? .distantPast
                let progressSource = localRead >= remoteRead ? local : entry.book
                book.lastReadChapterIndex = progressSource.lastReadChapterIndex
                book.lastReadPageIndex = progressSource.lastReadPageIndex
                book.lastReadAt = progressSource.lastReadAt
                book.addedAt = min(local.addedAt, entry.book.addedAt)
                book.totalChapters = max(local.totalChapters, entry.book.totalChapters)
                mergedBooks[id] = book
            case let (local?, nil):
                mergedBooks[id] = local
            case let (nil, entry?):
                mergedBooks[id] = entry.book
            case (nil, nil):
                break
            }
        }

        // 6. 同步章节文件：先下载（远程新增/远程更新），再上传
        var finalEntries: [SyncBookEntry] = []
        var invalidatedChapterIDs: Set<UUID> = []
        var uploadedCount = 0
        var downloadedCount = 0

        for (id, book) in mergedBooks {
            let relativePath = "chapters/\(id.uuidString).json"
            let fileName = "books/\(id.uuidString).json"
            let fileURL = booksURL.appendingPathComponent("\(id.uuidString).json")
            let localData = await Self.readFileData(relativePath: relativePath)
            let localHash = localData.map(Self.sha256Hex)
            let entry = remoteEntries[id]

            var finalHash = localHash ?? entry?.contentHash ?? ""
            var finalSize = Int64(localData?.count ?? 0)

            let needsDownload: Bool
            let needsUpload: Bool
            if entry == nil {
                needsDownload = false
                needsUpload = true
            } else if localData == nil {
                needsDownload = true
                needsUpload = false
            } else if localHash == entry!.contentHash {
                needsDownload = false
                needsUpload = false
                finalSize = entry!.fileSize
            } else {
                // 两边内容不同：看上次同步的哈希判断哪边改过
                let lastSynced = state.syncedContentHashes[id.uuidString]
                if entry!.contentHash == lastSynced {
                    needsDownload = false
                    needsUpload = true
                } else if localHash == lastSynced {
                    needsDownload = true
                    needsUpload = false
                } else {
                    // 首次同步或两边都改过：更新时间新的一边胜出
                    let localNewer = Self.bookUpdatedAt(book) >= entry!.updatedAt
                    needsDownload = !localNewer
                    needsUpload = localNewer
                }
            }

            if needsDownload, let entry {
                let (data, status, _) = try await client.requestWithHeaders(
                    method: "GET", url: fileURL, timeout: 180)
                guard status == 200 else {
                    throw WebDAVSyncError.http(status: status, action: "下载《\(book.title)》")
                }
                // 校验能解码再落盘，避免坏数据覆盖本地正文
                let decoder = JSONDecoder()
                decoder.dateDecodingStrategy = .iso8601
                guard (try? decoder.decode([Chapter].self, from: data)) != nil else {
                    throw WebDAVSyncError.invalidRemoteData("《\(book.title)》章节文件解析失败")
                }
                await Self.writeFileData(data, relativePath: relativePath)
                invalidatedChapterIDs.insert(id)
                finalHash = Self.sha256Hex(data)
                finalSize = Int64(data.count)
                downloadedCount += 1
                _ = entry
            } else if needsUpload {
                var data = localData
                if data == nil {
                    // 本地章节文件丢失：用内存/磁盘能读到的章节重新编码
                    let chapters = store.chapters(for: id)
                    let encoder = JSONEncoder()
                    encoder.dateEncodingStrategy = .iso8601
                    encoder.outputFormatting = [.sortedKeys]
                    data = try? encoder.encode(chapters)
                }
                guard let uploadData = data else {
                    throw WebDAVSyncError.invalidRemoteData("《\(book.title)》本地章节数据读取失败")
                }
                let (_, status, _) = try await client.requestWithHeaders(
                    method: "PUT", url: fileURL, body: uploadData,
                    headers: ["Content-Type": "application/json"], timeout: 180
                )
                guard [200, 201, 204].contains(status) else {
                    throw WebDAVSyncError.http(status: status, action: "上传《\(book.title)》")
                }
                finalHash = Self.sha256Hex(uploadData)
                finalSize = Int64(uploadData.count)
                uploadedCount += 1
            }

            finalEntries.append(SyncBookEntry(
                book: book,
                fileName: fileName,
                fileSize: finalSize,
                contentHash: finalHash,
                updatedAt: Self.bookUpdatedAt(book)
            ))
            state.syncedContentHashes[id.uuidString] = finalHash
        }

        // 7. 删除被删书籍的远程文件与本地文件
        for id in deletedBookIDs {
            let fileURL = booksURL.appendingPathComponent("\(id.uuidString).json")
            _ = try? await client.request(method: "DELETE", url: fileURL)
            FileStore.deleteBookFiles(bookID: id)
            invalidatedChapterIDs.insert(id)
            state.syncedContentHashes[id.uuidString] = nil
        }

        // 8. 合并书签：按 id 并集，tombstone 新于书签创建时间则删除
        var mergedBookmarks = Dictionary(store.bookmarks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for bookmark in remote.bookmarks where mergedBookmarks[bookmark.id] == nil {
            mergedBookmarks[bookmark.id] = bookmark
        }
        bookmarkTombstones = bookmarkTombstones.filter { tombstone in
            guard let bookmark = mergedBookmarks[tombstone.id] else { return true }
            if tombstone.deletedAt > bookmark.createdAt {
                mergedBookmarks[tombstone.id] = nil
                return true
            }
            return false
        }
        let finalBookmarks = mergedBookmarks.values
            .filter { mergedBooks[$0.bookID] != nil }
            .sorted { $0.createdAt < $1.createdAt }

        // 9. 合并设置：时间戳后写胜出（本机从未改过设置时远程直接胜出）
        var settingsToApply: ReaderSettings? = nil
        let localSettingsAt = state.settingsUpdatedAt ?? .distantPast
        let remoteSettingsAt = remote.settingsUpdatedAt ?? .distantPast
        if let remoteSettings = remote.settings, remoteSettingsAt > localSettingsAt {
            settingsToApply = remoteSettings
            state.settingsUpdatedAt = remoteSettingsAt
        } else if state.settingsUpdatedAt == nil {
            state.settingsUpdatedAt = Date()
        }

        // 10. 应用到本地：保持原书架顺序，远程新增的书按加入时间插到最前。
        //     同步期间本机新导入的书、新进度、新书签不能被合并快照覆盖，
        //     保留下来等下一轮同步推上去。
        let survivingLocalOrder = store.books.map(\.id).filter { mergedBooks[$0] != nil }
        let newBookIDs = mergedBooks.keys
            .filter { localBooks[$0] == nil }
            .sorted { (mergedBooks[$0]?.addedAt ?? .distantPast) > (mergedBooks[$1]?.addedAt ?? .distantPast) }
        var finalBooks = (newBookIDs + survivingLocalOrder).compactMap { mergedBooks[$0] }
        let currentLocalBooks = Dictionary(store.books.map { ($0.id, $0) },
                                           uniquingKeysWith: { first, _ in first })
        for index in finalBooks.indices {
            guard let current = currentLocalBooks[finalBooks[index].id] else { continue }
            if (current.lastReadAt ?? .distantPast) > (finalBooks[index].lastReadAt ?? .distantPast) {
                finalBooks[index].lastReadChapterIndex = current.lastReadChapterIndex
                finalBooks[index].lastReadPageIndex = current.lastReadPageIndex
                finalBooks[index].lastReadAt = current.lastReadAt
            }
            // 同步期间本机改了书名/作者：保留最新编辑，下一轮全量推上去
            if (current.metadataUpdatedAt ?? .distantPast)
                > (finalBooks[index].metadataUpdatedAt ?? .distantPast) {
                finalBooks[index].title = current.title
                finalBooks[index].author = current.author
                finalBooks[index].metadataUpdatedAt = current.metadataUpdatedAt
            }
        }
        let addedDuringSync = store.books.filter {
            mergedBooks[$0.id] == nil && !deletedBookIDs.contains($0.id) && $0.addedAt > syncStartedAt
        }
        finalBooks = addedDuringSync + finalBooks
        var bookmarksToApply = finalBookmarks
        let knownBookmarkIDs = Set(finalBookmarks.map(\.id))
        let finalBookIDs = Set(finalBooks.map(\.id))
        bookmarksToApply += store.bookmarks.filter {
            !knownBookmarkIDs.contains($0.id) && $0.createdAt > syncStartedAt
                && finalBookIDs.contains($0.bookID)
        }
        // 同步期间本机又改了设置：以本机最新为准，不被远程覆盖
        if settingsToApply != nil,
           (state.settingsUpdatedAt ?? .distantPast) > remoteSettingsAt {
            settingsToApply = nil
        }
        store.applySyncedState(
            books: finalBooks,
            bookmarks: bookmarksToApply,
            settings: settingsToApply,
            invalidatedChapterBookIDs: invalidatedChapterIDs
        )

        // 11. 上传新清单
        let now = Date()
        var manifest = SyncManifest()
        manifest.updatedAt = now
        manifest.settings = store.settings
        manifest.settingsUpdatedAt = state.settingsUpdatedAt
        manifest.books = finalEntries.sorted { $0.book.addedAt > $1.book.addedAt }
        manifest.bookmarks = finalBookmarks
        manifest.bookTombstones = pruneTombstones(bookTombstones)
        manifest.bookmarkTombstones = pruneTombstones(bookmarkTombstones)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let manifestBody = try encoder.encode(manifest)
        let (_, putStatus, putHeaders) = try await client.requestWithHeaders(
            method: "PUT", url: manifestURL, body: manifestBody,
            headers: ["Content-Type": "application/json"]
        )
        guard [200, 201, 204].contains(putStatus) else {
            throw WebDAVSyncError.http(status: putStatus, action: "上传同步清单")
        }
        state.manifestETag = putHeaders["etag"]
        state.manifestLastModified = putHeaders["last-modified"]
        state.manifestUpdatedAt = now

        // 12. 同步更新足迹文件与指纹基线：之后书集没变就只走轻量足迹同步
        state.bookTombstones = manifest.bookTombstones
        state.bookmarkTombstones = manifest.bookmarkTombstones
        let syncedLibraryFingerprint = Self.libraryFingerprint(entries: finalEntries)
        var footprint = currentFootprint(store: store,
                                         libraryFingerprint: syncedLibraryFingerprint)
        footprint.updatedAt = now
        let footprintHeaders = try await uploadFootprint(footprint, client: client, url: footprintURL)
        state.footprintETag = footprintHeaders["etag"]
        state.footprintLastModified = footprintHeaders["last-modified"]
        state.syncedLibraryFingerprint = syncedLibraryFingerprint
        state.syncedFootprintFingerprint = Self.footprintFingerprint(footprint)
        state.libraryChangePending = false

        // 13. 记录状态
        lastSyncAt = now
        lastSyncSucceeded = true
        var summary = "全量同步成功：共 \(finalBooks.count) 本书"
        if uploadedCount > 0 { summary += "，上传 \(uploadedCount) 本" }
        if downloadedCount > 0 { summary += "，下载 \(downloadedCount) 本" }
        if !deletedBookIDs.isEmpty { summary += "，删除 \(deletedBookIDs.count) 本" }
        lastStatus = summary
        state.lastSyncAt = now
        state.lastStatus = summary
        state.lastSyncSucceeded = true
        persistState()
        return summary
    }

    // MARK: 足迹同步（书集无增减时的轻量路径）

    /// 只同步 footprint.json：进度/书签/设置。云端书集指纹与本机不一致
    /// （其他设备增删了书）或旧清单显示书集变化时，升级全量同步。
    /// checkLegacyManifest 为 true 时（启动/手动）额外条件请求探活 sync.json，
    /// 兼容只写全量清单的旧版设备，不丢其进度。
    private func performFootprintSync(store: LibraryStore,
                                      checkLegacyManifest: Bool) async throws -> String {
        let syncStartedAt = Date()
        let client = try makeClient()
        let rootURL = remoteRootURL(client: client)
        let footprintURL = rootURL.appendingPathComponent("footprint.json")
        let manifestURL = rootURL.appendingPathComponent("sync.json")

        var backgroundTask: UIBackgroundTaskIdentifier = .invalid
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "WebDAVFootprintSync") {
            UIApplication.shared.endBackgroundTask(backgroundTask)
            backgroundTask = .invalid
        }
        defer {
            if backgroundTask != .invalid {
                UIApplication.shared.endBackgroundTask(backgroundTask)
            }
        }

        try await ensureRemoteCollections(client: client, rootURL: rootURL, includeBooks: false)

        let localLibraryFingerprint = currentLibraryFingerprint(store: store)
        let localFootprint = currentFootprint(store: store,
                                              libraryFingerprint: localLibraryFingerprint)
        let localFootprintFingerprint = Self.footprintFingerprint(localFootprint)

        // 1. 条件请求拉足迹：304 = 云端足迹自上次同步后没变，跳过下载
        var remoteFootprint: SyncFootprint? = nil
        var footprintUnchanged = false
        var newFootprintETag = state.footprintETag
        var newFootprintLastModified = state.footprintLastModified
        let (footprintData, footprintStatus, footprintHeaders) = try await client.requestWithHeaders(
            method: "GET", url: footprintURL,
            headers: Self.conditionalHeaders(etag: state.footprintETag,
                                             lastModified: state.footprintLastModified))
        switch footprintStatus {
        case 200:
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            guard let decoded = try? decoder.decode(SyncFootprint.self, from: footprintData) else {
                throw WebDAVSyncError.invalidRemoteData("footprint.json 解析失败")
            }
            remoteFootprint = decoded
            newFootprintETag = footprintHeaders["etag"]
            newFootprintLastModified = footprintHeaders["last-modified"]
        case 304:
            footprintUnchanged = true
        case 404:
            newFootprintETag = nil
            newFootprintLastModified = nil
        default:
            throw WebDAVSyncError.http(status: footprintStatus, action: "下载阅读足迹")
        }

        // 2. 旧清单探活：旧版设备只写 sync.json，其进度/书签/设置也要合并进来
        var legacyManifest: SyncManifest? = nil
        var newManifestETag = state.manifestETag
        var newManifestLastModified = state.manifestLastModified
        var newManifestUpdatedAt = state.manifestUpdatedAt
        if checkLegacyManifest {
            let (manifestData, manifestStatus, manifestHeaders) = try await client.requestWithHeaders(
                method: "GET", url: manifestURL,
                headers: Self.conditionalHeaders(etag: state.manifestETag,
                                                 lastModified: state.manifestLastModified))
            switch manifestStatus {
            case 200:
                let decoder = JSONDecoder()
                decoder.dateDecodingStrategy = .iso8601
                guard let decoded = try? decoder.decode(SyncManifest.self, from: manifestData) else {
                    throw WebDAVSyncError.invalidRemoteData("sync.json 解析失败")
                }
                newManifestETag = manifestHeaders["etag"]
                newManifestLastModified = manifestHeaders["last-modified"]
                if decoded.updatedAt != state.manifestUpdatedAt {
                    legacyManifest = decoded
                }
                newManifestUpdatedAt = decoded.updatedAt
            case 304:
                break
            case 404:
                newManifestETag = nil
                newManifestLastModified = nil
                newManifestUpdatedAt = nil
            default:
                throw WebDAVSyncError.http(status: manifestStatus, action: "下载同步清单")
            }
        }

        // 云端清单不存在但本机有书：云端同步数据被清过，全量重建
        if checkLegacyManifest, newManifestUpdatedAt == nil, !store.books.isEmpty {
            return try await performSync()
        }

        // 3. 书集变化判定：任一边书集与本机不一致就升级全量。
        //    例外：足迹指纹对不上但旧清单书集与本机一致时，
        //    说明足迹是旧的（旧版设备全量同步后没更新足迹），只合并进度不升级。
        let legacyLibraryFingerprint = legacyManifest.map { Self.libraryFingerprint(entries: $0.books) }
        if let legacyLibraryFingerprint, legacyLibraryFingerprint != localLibraryFingerprint {
            return try await performSync()
        }
        if let remoteFootprint,
           remoteFootprint.libraryFingerprint != localLibraryFingerprint,
           legacyLibraryFingerprint != localLibraryFingerprint {
            return try await performSync()
        }

        // 4. 合并云端足迹与旧清单足迹，得到云端有效足迹
        var effectiveRemote = remoteFootprint
        if let legacyManifest {
            let legacyFootprint = Self.footprint(from: legacyManifest,
                                                 libraryFingerprint: localLibraryFingerprint)
            effectiveRemote = effectiveRemote.map { mergeFootprints($0, legacyFootprint) }
                ?? legacyFootprint
        }

        let now = Date()

        // 云端还没有足迹（首次/旧版迁移）：上传本机足迹生成 footprint.json。
        // effectiveRemote 非空时走下面的合并上传，同样会把足迹文件补上。
        guard let effectiveRemote else {
            if footprintUnchanged {
                // 304 却没有云端足迹内容不该发生；保守走全量对齐
                return try await performSync()
            }
            var footprint = localFootprint
            footprint.updatedAt = now
            let headers = try await uploadFootprint(footprint, client: client, url: footprintURL)
            state.footprintETag = headers["etag"]
            state.footprintLastModified = headers["last-modified"]
            state.manifestETag = newManifestETag
            state.manifestLastModified = newManifestLastModified
            state.manifestUpdatedAt = newManifestUpdatedAt
            state.syncedFootprintFingerprint = localFootprintFingerprint
            let summary = "足迹已同步：进度/书签/设置已更新"
            recordSyncSuccess(summary: summary, at: now)
            return summary
        }

        // 云端足迹没变（304）且旧清单也无新内容：本机没变就跳过，
        // 本机变了就只上传本机足迹（云端内容上次已合并进本机，不会丢）
        if footprintUnchanged, legacyManifest == nil {
            if localFootprintFingerprint == state.syncedFootprintFingerprint {
                state.manifestETag = newManifestETag
                state.manifestLastModified = newManifestLastModified
                state.manifestUpdatedAt = newManifestUpdatedAt
                persistState()
                return recordSkippedSync()
            }
            var footprint = localFootprint
            footprint.updatedAt = now
            let headers = try await uploadFootprint(footprint, client: client, url: footprintURL)
            state.footprintETag = headers["etag"]
            state.footprintLastModified = headers["last-modified"]
            state.manifestETag = newManifestETag
            state.manifestLastModified = newManifestLastModified
            state.manifestUpdatedAt = newManifestUpdatedAt
            state.syncedFootprintFingerprint = localFootprintFingerprint
            let summary = "足迹已同步：进度/书签/设置已更新"
            recordSyncSuccess(summary: summary, at: now)
            return summary
        }

        // 5. 合并本机与云端足迹（进度/书签/设置按时间戳后写胜出）
        var merged = mergeFootprints(localFootprint, effectiveRemote)
        let localIDsForMerge = Set(store.books.map(\.id))
        merged.books = merged.books.filter { localIDsForMerge.contains($0.bookID) }
        merged.bookmarks = merged.bookmarks.filter { localIDsForMerge.contains($0.bookID) }
        merged.bookmarkTombstones = pruneTombstones(merged.bookmarkTombstones)
        merged.libraryFingerprint = localLibraryFingerprint
        merged.updatedAt = now
        let mergedFingerprint = Self.footprintFingerprint(merged)
        let pulledChanges = mergedFingerprint != localFootprintFingerprint
        let needsUpload = remoteFootprint == nil
            || mergedFingerprint != Self.footprintFingerprint(effectiveRemote)

        // 6. 应用合并结果：只动进度/书签/设置，书架与章节文件不动。
        //    同步期间本机新进度/新书签保留，不被合并快照覆盖。
        let progressByID = Dictionary(merged.books.map { ($0.bookID, $0) },
                                      uniquingKeysWith: { first, _ in first })
        var updatedBooks = store.books
        for index in updatedBooks.indices {
            guard let progress = progressByID[updatedBooks[index].id] else { continue }
            let currentReadAt = updatedBooks[index].lastReadAt ?? .distantPast
            let mergedReadAt = progress.lastReadAt ?? .distantPast
            guard mergedReadAt >= currentReadAt else { continue }
            updatedBooks[index].lastReadChapterIndex = progress.chapterIndex
            updatedBooks[index].lastReadPageIndex = progress.pageIndex
            updatedBooks[index].lastReadAt = progress.lastReadAt
        }
        let localBookIDs = Set(store.books.map(\.id))
        var bookmarksToApply = merged.bookmarks.filter { localBookIDs.contains($0.bookID) }
        let knownBookmarkIDs = Set(bookmarksToApply.map(\.id))
        bookmarksToApply += store.bookmarks.filter {
            !knownBookmarkIDs.contains($0.id) && $0.createdAt > syncStartedAt
                && localBookIDs.contains($0.bookID)
        }
        var settingsToApply: ReaderSettings? = nil
        if let mergedSettings = merged.settings,
           (merged.settingsUpdatedAt ?? .distantPast) > (state.settingsUpdatedAt ?? .distantPast) {
            settingsToApply = mergedSettings
        }
        store.applySyncedState(
            books: updatedBooks,
            bookmarks: bookmarksToApply,
            settings: settingsToApply,
            invalidatedChapterBookIDs: []
        )
        if settingsToApply != nil {
            state.settingsUpdatedAt = merged.settingsUpdatedAt
        }
        state.bookmarkTombstones = pruneTombstones(merged.bookmarkTombstones)

        // 7. 合并结果与云端不同才上传；基线指纹以应用后的本机足迹为准
        if needsUpload {
            let headers = try await uploadFootprint(merged, client: client, url: footprintURL)
            state.footprintETag = headers["etag"]
            state.footprintLastModified = headers["last-modified"]
        } else {
            state.footprintETag = newFootprintETag
            state.footprintLastModified = newFootprintLastModified
        }
        state.manifestETag = newManifestETag
        state.manifestLastModified = newManifestLastModified
        state.manifestUpdatedAt = newManifestUpdatedAt
        state.syncedFootprintFingerprint = currentFootprintFingerprint(store: store)

        if !pulledChanges, !needsUpload {
            persistState()
            return recordSkippedSync()
        }
        let summary = "足迹已同步：进度/书签/设置已更新"
        recordSyncSuccess(summary: summary, at: now)
        return summary
    }

    /// 上传足迹文件；目录缓存失效（404/409）时清缓存建目录重试一次。
    private func uploadFootprint(_ footprint: SyncFootprint,
                                 client: WebDAVClient, url: URL) async throws -> [String: String] {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        let body = try encoder.encode(footprint)
        let (_, status, headers) = try await client.requestWithHeaders(
            method: "PUT", url: url, body: body,
            headers: ["Content-Type": "application/json"])
        if [200, 201, 204].contains(status) { return headers }
        if status == 404 || status == 409 {
            state.confirmedDirectoryKey = nil
            let rootURL = url.deletingLastPathComponent()
            try await ensureRemoteCollections(client: client, rootURL: rootURL, includeBooks: false)
            let (_, retryStatus, retryHeaders) = try await client.requestWithHeaders(
                method: "PUT", url: url, body: body,
                headers: ["Content-Type": "application/json"])
            guard [200, 201, 204].contains(retryStatus) else {
                throw WebDAVSyncError.http(status: retryStatus, action: "上传阅读足迹")
            }
            return retryHeaders
        }
        throw WebDAVSyncError.http(status: status, action: "上传阅读足迹")
    }

    /// 拉云端足迹（全量同步/强制覆盖合并用）：404 返回 nil，损坏也返回 nil
    /// 不阻断全量（清单才是书集权威，足迹只是进度补充）。
    private func fetchFootprint(client: WebDAVClient, url: URL) async -> (SyncFootprint, [String: String])? {
        guard let (data, status, headers) = try? await client.requestWithHeaders(
            method: "GET", url: url), status == 200 else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let footprint = try? decoder.decode(SyncFootprint.self, from: data) else { return nil }
        return (footprint, headers)
    }

    /// 把足迹里的进度/书签/设置并入全量清单（足迹可能比清单新：
    /// 其他设备书集没变时只写了足迹）。按各自时间戳后写胜出。
    private func mergeFootprint(_ footprint: SyncFootprint, into manifest: inout SyncManifest) {
        let progressByID = Dictionary(footprint.books.map { ($0.bookID, $0) },
                                      uniquingKeysWith: { first, _ in first })
        for index in manifest.books.indices {
            guard let progress = progressByID[manifest.books[index].book.id] else { continue }
            let entryReadAt = manifest.books[index].book.lastReadAt ?? .distantPast
            let footprintReadAt = progress.lastReadAt ?? .distantPast
            guard footprintReadAt > entryReadAt else { continue }
            manifest.books[index].book.lastReadChapterIndex = progress.chapterIndex
            manifest.books[index].book.lastReadPageIndex = progress.pageIndex
            manifest.books[index].book.lastReadAt = progress.lastReadAt
            manifest.books[index].updatedAt = max(manifest.books[index].updatedAt, footprintReadAt)
        }
        var bookmarks = Dictionary(manifest.bookmarks.map { ($0.id, $0) },
                                   uniquingKeysWith: { first, _ in first })
        for bookmark in footprint.bookmarks where bookmarks[bookmark.id] == nil {
            bookmarks[bookmark.id] = bookmark
        }
        manifest.bookmarks = Array(bookmarks.values)
        manifest.bookmarkTombstones = mergeTombstones(manifest.bookmarkTombstones,
                                                      footprint.bookmarkTombstones)
        if let settings = footprint.settings,
           (footprint.settingsUpdatedAt ?? .distantPast)
               > (manifest.settingsUpdatedAt ?? .distantPast) {
            manifest.settings = settings
            manifest.settingsUpdatedAt = footprint.settingsUpdatedAt
        }
    }

    /// 两份足迹合并：进度按 lastReadAt、书签并集+tombstone、设置按时间戳，
    /// 均后写胜出；平局保留第一份（本机）避免无谓翻转。
    private func mergeFootprints(_ first: SyncFootprint,
                                 _ second: SyncFootprint) -> SyncFootprint {
        var progressByID = Dictionary(first.books.map { ($0.bookID, $0) },
                                      uniquingKeysWith: { a, _ in a })
        for progress in second.books {
            if let existing = progressByID[progress.bookID],
               (existing.lastReadAt ?? .distantPast) >= (progress.lastReadAt ?? .distantPast) {
                continue
            }
            progressByID[progress.bookID] = progress
        }
        var bookmarks = Dictionary(first.bookmarks.map { ($0.id, $0) },
                                   uniquingKeysWith: { a, _ in a })
        for bookmark in second.bookmarks where bookmarks[bookmark.id] == nil {
            bookmarks[bookmark.id] = bookmark
        }
        var tombstones = mergeTombstones(first.bookmarkTombstones, second.bookmarkTombstones)
        tombstones = tombstones.filter { tombstone in
            guard let bookmark = bookmarks[tombstone.id] else { return true }
            if tombstone.deletedAt > bookmark.createdAt {
                bookmarks[tombstone.id] = nil
                return true
            }
            return false
        }
        var merged = SyncFootprint()
        merged.updatedAt = max(first.updatedAt, second.updatedAt)
        merged.libraryFingerprint = first.libraryFingerprint
        merged.books = progressByID.values.sorted { $0.bookID.uuidString < $1.bookID.uuidString }
        merged.bookmarks = bookmarks.values.sorted { $0.createdAt < $1.createdAt }
        merged.bookmarkTombstones = tombstones
        if (second.settingsUpdatedAt ?? .distantPast) > (first.settingsUpdatedAt ?? .distantPast),
           let settings = second.settings {
            merged.settings = settings
            merged.settingsUpdatedAt = second.settingsUpdatedAt
        } else {
            merged.settings = first.settings
            merged.settingsUpdatedAt = first.settingsUpdatedAt
        }
        return merged
    }

    // MARK: 指纹与足迹构建

    /// 书集指纹：书 id 集合 + 每本章节哈希。任一变化都需全量同步。
    /// 书集指纹：书 id + 章节哈希 + 书名/作者/元数据编辑时间。
    /// 改书名/作者也会让指纹变化，另一台设备据此升级全量同步拉到新元数据，
    /// 不会只走足迹把改名漏掉。
    private func currentLibraryFingerprint(store: LibraryStore) -> String {
        let lines = store.books
            .map { Self.libraryFingerprintLine(book: $0,
                                               contentHash: state.syncedContentHashes[$0.id.uuidString] ?? "") }
            .sorted()
        return Self.sha256Hex(Data(lines.joined(separator: "\n").utf8))
    }

    private static func libraryFingerprint(entries: [SyncBookEntry]) -> String {
        let lines = entries
            .map { libraryFingerprintLine(book: $0.book, contentHash: $0.contentHash) }
            .sorted()
        return sha256Hex(Data(lines.joined(separator: "\n").utf8))
    }

    private static func libraryFingerprintLine(book: Book, contentHash: String) -> String {
        let metaAt = book.metadataUpdatedAt.map { String(Int($0.timeIntervalSince1970)) } ?? ""
        return "\(book.id.uuidString):\(contentHash):\(book.title):\(book.author):\(metaAt)"
    }

    private func currentFootprint(store: LibraryStore,
                                  libraryFingerprint: String) -> SyncFootprint {
        var footprint = SyncFootprint()
        footprint.libraryFingerprint = libraryFingerprint
        footprint.books = store.books
            .map {
                SyncFootprint.BookProgress(
                    bookID: $0.id,
                    chapterIndex: $0.lastReadChapterIndex,
                    pageIndex: $0.lastReadPageIndex,
                    lastReadAt: $0.lastReadAt)
            }
            .sorted { $0.bookID.uuidString < $1.bookID.uuidString }
        footprint.bookmarks = store.bookmarks.sorted { $0.createdAt < $1.createdAt }
        footprint.bookmarkTombstones = state.bookmarkTombstones
        footprint.settings = store.settings
        footprint.settingsUpdatedAt = state.settingsUpdatedAt
        return footprint
    }

    private func currentFootprintFingerprint(store: LibraryStore) -> String {
        Self.footprintFingerprint(currentFootprint(
            store: store,
            libraryFingerprint: currentLibraryFingerprint(store: store)))
    }

    /// 足迹内容指纹：updatedAt 不参与，其余内容规范编码后哈希。
    private static func footprintFingerprint(_ footprint: SyncFootprint) -> String {
        var copy = footprint
        copy.updatedAt = Date(timeIntervalSince1970: 0)
        copy.books.sort { $0.bookID.uuidString < $1.bookID.uuidString }
        copy.bookmarks.sort { $0.id.uuidString < $1.id.uuidString }
        copy.bookmarkTombstones.sort { $0.id.uuidString < $1.id.uuidString }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(copy) else { return "" }
        return sha256Hex(data)
    }

    private static func footprint(from manifest: SyncManifest,
                                  libraryFingerprint: String) -> SyncFootprint {
        var footprint = SyncFootprint()
        footprint.updatedAt = manifest.updatedAt
        footprint.libraryFingerprint = libraryFingerprint
        footprint.books = manifest.books
            .map {
                SyncFootprint.BookProgress(
                    bookID: $0.book.id,
                    chapterIndex: $0.book.lastReadChapterIndex,
                    pageIndex: $0.book.lastReadPageIndex,
                    lastReadAt: $0.book.lastReadAt)
            }
            .sorted { $0.bookID.uuidString < $1.bookID.uuidString }
        footprint.bookmarks = manifest.bookmarks.sorted { $0.createdAt < $1.createdAt }
        footprint.bookmarkTombstones = manifest.bookmarkTombstones
        footprint.settings = manifest.settings
        footprint.settingsUpdatedAt = manifest.settingsUpdatedAt
        return footprint
    }

    private static func conditionalHeaders(etag: String?,
                                           lastModified: String?) -> [String: String] {
        var headers: [String: String] = [:]
        if let etag, !etag.isEmpty { headers["If-None-Match"] = etag }
        if let lastModified, !lastModified.isEmpty {
            headers["If-Modified-Since"] = lastModified
        }
        return headers
    }

    /// 远程目录确认缓存：同一服务器+账号+目录确认过后不再 MKCOL 探活。
    private func ensureRemoteCollections(client: WebDAVClient, rootURL: URL,
                                         includeBooks: Bool) async throws {
        let key = [serverURL.trimmingCharacters(in: .whitespacesAndNewlines),
                   username.trimmingCharacters(in: .whitespaces),
                   remoteDirectory].joined(separator: "|")
        let confirmed = state.confirmedDirectoryKey
        if confirmed == key + "|books" { return }
        if confirmed == key, !includeBooks { return }
        if confirmed != key {
            try await ensureCollection(client: client, url: rootURL)
        }
        if includeBooks {
            try await ensureCollection(
                client: client,
                url: rootURL.appendingPathComponent("books", isDirectory: true))
            state.confirmedDirectoryKey = key + "|books"
        } else {
            state.confirmedDirectoryKey = key
        }
        persistState()
    }

    // MARK: 强制覆盖（不合并，整份替换）

    private func performForceOverwrite(direction: ForceOverwriteDirection) async throws -> String {
        guard let store else { throw WebDAVSyncError.notConfigured }
        let client = try makeClient()
        let rootURL = remoteRootURL(client: client)
        let booksURL = rootURL.appendingPathComponent("books", isDirectory: true)
        let manifestURL = rootURL.appendingPathComponent("sync.json")

        // 退到后台也尽量跑完
        var backgroundTask: UIBackgroundTaskIdentifier = .invalid
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "WebDAVOverwrite") {
            UIApplication.shared.endBackgroundTask(backgroundTask)
            backgroundTask = .invalid
        }
        defer {
            if backgroundTask != .invalid {
                UIApplication.shared.endBackgroundTask(backgroundTask)
            }
        }

        switch direction {
        case .cloudToLocal:
            return try await overwriteLocalWithCloud(
                store: store, client: client, booksURL: booksURL, manifestURL: manifestURL)
        case .localToCloud:
            return try await overwriteCloudWithLocal(
                store: store, client: client, rootURL: rootURL,
                booksURL: booksURL, manifestURL: manifestURL)
        }
    }

    /// 云端覆盖本地：先把云端清单与全部章节文件下载校验完，
    /// 才动本地；任一步失败本地保持原样。云端无清单/清单为空直接报错，
    /// 绝不清空本地。
    private func overwriteLocalWithCloud(store: LibraryStore, client: WebDAVClient,
                                         booksURL: URL, manifestURL: URL) async throws -> String {
        guard let fetched = try await fetchManifest(client: client, url: manifestURL),
              !fetched.manifest.books.isEmpty else {
            throw WebDAVSyncError.remoteEmpty
        }
        var remote = fetched.manifest
        // 云端足迹可能比清单新（其他设备只同步了足迹），一并覆盖下来
        let footprintURL = manifestURL.deletingLastPathComponent()
            .appendingPathComponent("footprint.json")
        if let (remoteFootprint, _) = await fetchFootprint(client: client, url: footprintURL) {
            mergeFootprint(remoteFootprint, into: &remote)
        }

        // 清单内按 id 去重，保持云端书架顺序
        var seenIDs: Set<UUID> = []
        let entries = remote.books.filter { seenIDs.insert($0.book.id).inserted }
        let remoteIDs = Set(entries.map { $0.book.id })

        // 全部下载并校验（可解码 + 哈希对得上）后才写本地
        var downloaded: [(entry: SyncBookEntry, data: Data, hash: String)] = []
        for entry in entries {
            let fileURL = booksURL.appendingPathComponent("\(entry.book.id.uuidString).json")
            let (data, status, _) = try await client.requestWithHeaders(
                method: "GET", url: fileURL, timeout: 180)
            guard status == 200 else {
                throw WebDAVSyncError.http(status: status, action: "下载《\(entry.book.title)》")
            }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            guard (try? decoder.decode([Chapter].self, from: data)) != nil else {
                throw WebDAVSyncError.invalidRemoteData("《\(entry.book.title)》章节文件解析失败，未做覆盖")
            }
            let hash = Self.sha256Hex(data)
            if !entry.contentHash.isEmpty, hash != entry.contentHash {
                throw WebDAVSyncError.invalidRemoteData("《\(entry.book.title)》章节文件校验不一致，未做覆盖")
            }
            downloaded.append((entry, data, hash))
        }

        let now = Date()
        let localOnlyBooks = store.books.filter { !remoteIDs.contains($0.id) }
        let remoteBookmarks = Dictionary(remote.bookmarks.map { ($0.id, $0) },
                                         uniquingKeysWith: { first, _ in first })
            .values
            .filter { remoteIDs.contains($0.bookID) }
            .sorted { $0.createdAt < $1.createdAt }
        let remoteBookmarkIDs = Set(remoteBookmarks.map(\.id))
        let localOnlyBookmarks = store.bookmarks.filter { !remoteBookmarkIDs.contains($0.id) }

        // 写章节文件、删本地独有书的文件
        for item in downloaded {
            await Self.writeFileData(item.data,
                                     relativePath: "chapters/\(item.entry.book.id.uuidString).json")
        }
        for book in localOnlyBooks {
            FileStore.deleteBookFiles(bookID: book.id)
        }

        // 更新基线：本地独有的书/书签记 tombstone，
        // 之后自动同步（或其他设备同步回来）不会把它们带回来；
        // 云端现有的书/书签不留 tombstone，免得下轮合并误删。
        var bookTombstones = remote.bookTombstones.filter { !remoteIDs.contains($0.id) }
        for book in localOnlyBooks {
            let deletedAt = max(now, Self.bookUpdatedAt(book).addingTimeInterval(1))
            bookTombstones.removeAll { $0.id == book.id }
            bookTombstones.append(SyncTombstone(id: book.id, deletedAt: deletedAt))
        }
        var bookmarkTombstones = remote.bookmarkTombstones.filter { !remoteBookmarkIDs.contains($0.id) }
        for bookmark in localOnlyBookmarks {
            let deletedAt = max(now, bookmark.createdAt.addingTimeInterval(1))
            bookmarkTombstones.removeAll { $0.id == bookmark.id }
            bookmarkTombstones.append(SyncTombstone(id: bookmark.id, deletedAt: deletedAt))
        }
        state.bookTombstones = pruneTombstones(bookTombstones)
        state.bookmarkTombstones = pruneTombstones(bookmarkTombstones)
        state.syncedContentHashes = Dictionary(
            uniqueKeysWithValues: downloaded.map { ($0.entry.book.id.uuidString, $0.hash) })
        if remote.settings != nil {
            state.settingsUpdatedAt = remote.settingsUpdatedAt ?? now
        }

        store.applySyncedState(
            books: entries.map(\.book),
            bookmarks: remoteBookmarks,
            settings: remote.settings,
            invalidatedChapterBookIDs: remoteIDs.union(localOnlyBooks.map(\.id))
        )

        // 指纹基线对齐覆盖结果，并把足迹文件更新为覆盖后的状态，
        // 之后书集没变只走轻量足迹同步，旧数据不会被带回来。
        // 足迹上传失败不推翻已完成的覆盖：清基线，下次自动全量对齐。
        state.manifestETag = fetched.headers["etag"]
        state.manifestLastModified = fetched.headers["last-modified"]
        state.manifestUpdatedAt = remote.updatedAt
        let syncedLibraryFingerprint = Self.libraryFingerprint(entries: entries)
        state.syncedLibraryFingerprint = syncedLibraryFingerprint
        state.libraryChangePending = false
        var footprint = currentFootprint(store: store,
                                         libraryFingerprint: syncedLibraryFingerprint)
        footprint.updatedAt = now
        if let headers = try? await uploadFootprint(footprint, client: client, url: footprintURL) {
            state.footprintETag = headers["etag"]
            state.footprintLastModified = headers["last-modified"]
            state.syncedFootprintFingerprint = Self.footprintFingerprint(footprint)
        } else {
            state.syncedLibraryFingerprint = nil
            state.syncedFootprintFingerprint = nil
            state.footprintETag = nil
            state.footprintLastModified = nil
        }

        var summary = "已用云端覆盖本地：共 \(entries.count) 本书"
        if !localOnlyBooks.isEmpty {
            summary += "，删除本地独有 \(localOnlyBooks.count) 本"
        }
        recordSyncSuccess(summary: summary, at: now)
        return summary
    }

    /// 本地覆盖云端：先上传全部本地章节文件，再上传新清单，
    /// 最后删云端独有的旧文件（删失败只留孤儿文件、清单已是新的，
    /// 再次覆盖可清理）。云端独有的书/书签在清单里记 tombstone，
    /// 其他设备下次同步会把它们删掉，不会带回来。
    private func overwriteCloudWithLocal(store: LibraryStore, client: WebDAVClient,
                                         rootURL: URL, booksURL: URL,
                                         manifestURL: URL) async throws -> String {
        try await ensureRemoteCollections(client: client, rootURL: rootURL, includeBooks: true)

        // 云端现状（清单读不到也继续：靠文件列表清理孤儿）
        var existing: SyncManifest? = nil
        do {
            existing = try await fetchManifest(client: client, url: manifestURL)?.manifest
        } catch {
            existing = nil
        }
        let existingEntries = existing?.books ?? []
        let existingIDs = Set(existingEntries.map { $0.book.id })
        let remoteFileIDs = (try? await listRemoteBookFileIDs(client: client, booksURL: booksURL))
            ?? existingIDs

        let localBooks = store.books
        let localIDs = Set(localBooks.map(\.id))
        let localBookmarkIDs = Set(store.bookmarks.map(\.id))

        // 准备并上传全部本地章节文件（任一失败即停，云端清单还没动）
        var entries: [SyncBookEntry] = []
        var hashes: [String: String] = [:]
        for book in localBooks {
            var data = await Self.readFileData(relativePath: "chapters/\(book.id.uuidString).json")
            if data == nil {
                let encoder = JSONEncoder()
                encoder.dateEncodingStrategy = .iso8601
                encoder.outputFormatting = [.sortedKeys]
                data = try? encoder.encode(store.chapters(for: book.id))
            }
            guard let uploadData = data else {
                throw WebDAVSyncError.invalidRemoteData("《\(book.title)》本地章节数据读取失败，未做覆盖")
            }
            let fileURL = booksURL.appendingPathComponent("\(book.id.uuidString).json")
            let (_, status, _) = try await client.requestWithHeaders(
                method: "PUT", url: fileURL, body: uploadData,
                headers: ["Content-Type": "application/json"], timeout: 180
            )
            guard [200, 201, 204].contains(status) else {
                throw WebDAVSyncError.http(status: status, action: "上传《\(book.title)》")
            }
            let hash = Self.sha256Hex(uploadData)
            hashes[book.id.uuidString] = hash
            entries.append(SyncBookEntry(
                book: book,
                fileName: "books/\(book.id.uuidString).json",
                fileSize: Int64(uploadData.count),
                contentHash: hash,
                updatedAt: Self.bookUpdatedAt(book)
            ))
        }

        // tombstone 基线：本地现有的书/书签不留删除记录；
        // 云端独有的记删除（时间压过其更新时间，其他设备同步后会删）
        let now = Date()
        var bookTombstones = state.bookTombstones.filter { !localIDs.contains($0.id) }
        let existingUpdatedAt = Dictionary(
            existingEntries.map { ($0.book.id, $0.updatedAt) },
            uniquingKeysWith: { first, _ in first })
        for id in existingIDs.union(remoteFileIDs).subtracting(localIDs) {
            let deletedAt = max(now, (existingUpdatedAt[id] ?? now).addingTimeInterval(1))
            bookTombstones.removeAll { $0.id == id }
            bookTombstones.append(SyncTombstone(id: id, deletedAt: deletedAt))
        }
        var bookmarkTombstones = state.bookmarkTombstones.filter { !localBookmarkIDs.contains($0.id) }
        for bookmark in existing?.bookmarks ?? [] where !localBookmarkIDs.contains(bookmark.id) {
            let deletedAt = max(now, bookmark.createdAt.addingTimeInterval(1))
            bookmarkTombstones.removeAll { $0.id == bookmark.id }
            bookmarkTombstones.append(SyncTombstone(id: bookmark.id, deletedAt: deletedAt))
        }

        let settingsAt = state.settingsUpdatedAt ?? now
        state.settingsUpdatedAt = settingsAt
        var manifest = SyncManifest()
        manifest.updatedAt = now
        manifest.settings = store.settings
        manifest.settingsUpdatedAt = settingsAt
        manifest.books = entries
        manifest.bookmarks = store.bookmarks
        manifest.bookTombstones = pruneTombstones(bookTombstones)
        manifest.bookmarkTombstones = pruneTombstones(bookmarkTombstones)
        let manifestHeaders = try await uploadManifest(manifest, client: client, url: manifestURL)

        // 清单已是本地版，先落基线（含足迹文件与指纹），再删云端独有的旧文件。
        // 足迹上传失败不推翻已完成的覆盖：清基线，下次自动全量对齐。
        state.bookTombstones = manifest.bookTombstones
        state.bookmarkTombstones = manifest.bookmarkTombstones
        state.syncedContentHashes = hashes
        state.manifestETag = manifestHeaders["etag"]
        state.manifestLastModified = manifestHeaders["last-modified"]
        state.manifestUpdatedAt = now
        let syncedLibraryFingerprint = Self.libraryFingerprint(entries: entries)
        state.syncedLibraryFingerprint = syncedLibraryFingerprint
        state.libraryChangePending = false
        var footprint = currentFootprint(store: store,
                                         libraryFingerprint: syncedLibraryFingerprint)
        footprint.updatedAt = now
        let footprintURL = rootURL.appendingPathComponent("footprint.json")
        if let headers = try? await uploadFootprint(footprint, client: client, url: footprintURL) {
            state.footprintETag = headers["etag"]
            state.footprintLastModified = headers["last-modified"]
            state.syncedFootprintFingerprint = Self.footprintFingerprint(footprint)
        } else {
            state.syncedLibraryFingerprint = nil
            state.syncedFootprintFingerprint = nil
            state.footprintETag = nil
            state.footprintLastModified = nil
        }
        persistState()

        let orphanIDs = remoteFileIDs.subtracting(localIDs)
        var deleteFailures = 0
        for id in orphanIDs {
            let fileURL = booksURL.appendingPathComponent("\(id.uuidString).json")
            if let (_, status) = try? await client.request(method: "DELETE", url: fileURL),
               [200, 204, 404].contains(status) {
                continue
            }
            deleteFailures += 1
        }

        var summary = "已用本地覆盖云端：共 \(localBooks.count) 本书"
        if !orphanIDs.isEmpty {
            summary += "，删除云端独有 \(orphanIDs.count - deleteFailures) 本"
        }
        recordSyncSuccess(summary: summary, at: now)
        if deleteFailures > 0 {
            throw WebDAVSyncError.invalidRemoteData(
                "云端清单已更新，但 \(deleteFailures) 个旧书籍文件删除失败，可再次点「本地覆盖云端」清理")
        }
        return summary
    }

    /// 拉远程清单：404 返回 nil（云端还没有同步数据），其余错误抛错。
    /// 附带响应头供条件请求校验值更新。
    private func fetchManifest(client: WebDAVClient, url: URL)
        async throws -> (manifest: SyncManifest, headers: [String: String])? {
        let (data, status, headers) = try await client.requestWithHeaders(method: "GET", url: url)
        if status == 404 { return nil }
        guard status == 200 else {
            throw WebDAVSyncError.http(status: status, action: "下载同步清单")
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let manifest = try? decoder.decode(SyncManifest.self, from: data) else {
            throw WebDAVSyncError.invalidRemoteData("sync.json 解析失败")
        }
        return (manifest, headers)
    }

    @discardableResult
    private func uploadManifest(_ manifest: SyncManifest,
                                client: WebDAVClient, url: URL) async throws -> [String: String] {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let body = try encoder.encode(manifest)
        let (_, status, headers) = try await client.requestWithHeaders(
            method: "PUT", url: url, body: body,
            headers: ["Content-Type": "application/json"]
        )
        guard [200, 201, 204].contains(status) else {
            throw WebDAVSyncError.http(status: status, action: "上传同步清单")
        }
        return headers
    }

    /// 列云端 books/ 下的章节文件 id（PROPFIND Depth 1 解析 href）。
    private func listRemoteBookFileIDs(client: WebDAVClient, booksURL: URL) async throws -> Set<UUID> {
        let body = Data("""
        <?xml version="1.0" encoding="utf-8"?>
        <propfind xmlns="DAV:"><prop><displayname/></prop></propfind>
        """.utf8)
        let (data, status) = try await client.request(
            method: "PROPFIND", url: booksURL, body: body,
            headers: ["Depth": "1", "Content-Type": "application/xml; charset=utf-8"]
        )
        guard status == 207 || status == 200 else {
            throw WebDAVSyncError.http(status: status, action: "列出云端书籍文件")
        }
        let text = String(decoding: data, as: UTF8.self)
        let pattern = "([0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12})\\.json"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        var ids: Set<UUID> = []
        let range = NSRange(text.startIndex..., in: text)
        for match in regex.matches(in: text, range: range) {
            if let matchRange = Range(match.range(at: 1), in: text),
               let id = UUID(uuidString: String(text[matchRange])) {
                ids.insert(id)
            }
        }
        return ids
    }

    private func recordSyncSuccess(summary: String, at date: Date) {
        lastSyncAt = date
        lastSyncSucceeded = true
        lastStatus = summary
        state.lastSyncAt = date
        state.lastStatus = summary
        state.lastSyncSucceeded = true
        persistState()
    }

    // MARK: 工具

    private func makeClient() throws -> WebDAVClient {
        guard isConfigured else { throw WebDAVSyncError.notConfigured }
        var raw = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !raw.contains("://") { raw = "https://" + raw }
        guard var components = URLComponents(string: raw),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              components.host != nil else {
            throw WebDAVSyncError.invalidServerURL
        }
        if !components.path.hasSuffix("/") {
            components.path += "/"
        }
        guard let url = components.url else { throw WebDAVSyncError.invalidServerURL }
        return WebDAVClient(
            serverURL: url,
            username: username.trimmingCharacters(in: .whitespaces),
            password: password
        )
    }

    private func remoteRootURL(client: WebDAVClient) -> URL {
        var url = client.serverURL
        let parts = remoteDirectory
            .split(separator: "/")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        for part in parts {
            url = url.appendingPathComponent(part, isDirectory: true)
        }
        return url
    }

    private func ensureCollection(client: WebDAVClient, url: URL) async throws {
        let (_, status) = try await client.request(method: "MKCOL", url: url)
        // 201 新建成功；405 已存在；301 部分服务器对已存在目录的响应
        guard [201, 405, 301].contains(status) else {
            throw WebDAVSyncError.http(status: status, action: "创建远程目录")
        }
    }

    private func upsertTombstone(_ tombstones: inout [SyncTombstone], id: UUID) {
        tombstones.removeAll { $0.id == id }
        tombstones.append(SyncTombstone(id: id, deletedAt: Date()))
    }

    private func mergeTombstones(_ local: [SyncTombstone],
                                 _ remote: [SyncTombstone]) -> [SyncTombstone] {
        var merged: [UUID: SyncTombstone] = [:]
        for tombstone in local + remote {
            if let existing = merged[tombstone.id], existing.deletedAt >= tombstone.deletedAt {
                continue
            }
            merged[tombstone.id] = tombstone
        }
        return Array(merged.values)
    }

    /// tombstone 保留 180 天足够防复活，避免清单无限增长
    private func pruneTombstones(_ tombstones: [SyncTombstone]) -> [SyncTombstone] {
        let cutoff = Date().addingTimeInterval(-180 * 24 * 3600)
        return tombstones.filter { $0.deletedAt > cutoff }
    }

    private func persistState() {
        FileStore.save(state, to: "webdav-sync.json")
    }

    private static func bookUpdatedAt(_ book: Book) -> Date {
        max(book.addedAt, book.lastReadAt ?? book.addedAt,
            book.metadataUpdatedAt ?? book.addedAt)
    }

    private static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// 章节文件几 MB 起，读写放后台线程免卡界面
    private static func readFileData(relativePath: String) async -> Data? {
        await Task.detached(priority: .utility) {
            FileStore.loadData(from: relativePath)
        }.value
    }

    private static func writeFileData(_ data: Data, relativePath: String) async {
        await Task.detached(priority: .utility) {
            FileStore.saveData(data, to: relativePath)
        }.value
    }
}
