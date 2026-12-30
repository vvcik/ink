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
    /// 元数据/进度最后更新时间（max(addedAt, lastReadAt)）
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
    }

    private enum CodingKeys: String, CodingKey {
        case serverURL, username, remoteDirectory, autoSyncEnabled
        case lastSyncAt, lastStatus, lastSyncSucceeded, settingsUpdatedAt
        case bookTombstones, bookmarkTombstones, syncedContentHashes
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

    private var session: URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 600
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }

    func request(method: String, url: URL, body: Data? = nil,
                 headers: [String: String] = [:]) async throws -> (Data, Int) {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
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
            return (data, http.statusCode)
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
        didSet { state.serverURL = serverURL; persistState() }
    }
    @Published var username: String = "" {
        didSet { state.username = username; persistState() }
    }
    /// 密码只存 Keychain
    @Published var password: String = "" {
        didSet { KeychainStore.save(password, account: "password") }
    }
    @Published var remoteDirectory: String = "book" {
        didSet { state.remoteDirectory = remoteDirectory; persistState() }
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
    private var syncAgainRequested = false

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
        scheduleAutoSync()
    }

    func noteProgressChanged() {
        scheduleAutoSync()
    }

    func noteLibraryChanged() {
        scheduleAutoSync()
    }

    func noteBookDeleted(id: UUID) {
        upsertTombstone(&state.bookTombstones, id: id)
        state.syncedContentHashes[id.uuidString] = nil
        persistState()
        scheduleAutoSync()
    }

    func noteBookmarkDeleted(id: UUID) {
        upsertTombstone(&state.bookmarkTombstones, id: id)
        persistState()
        scheduleAutoSync()
    }

    // MARK: 自动同步触发（启动 / 退后台 / 变更防抖 30 秒）

    func autoSyncIfEnabled() {
        guard autoSyncEnabled, isConfigured, store != nil else { return }
        Task { _ = try? await runSync(manual: false) }
    }

    private func scheduleAutoSync() {
        guard autoSyncEnabled, isConfigured else { return }
        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 30_000_000_000)
            guard !Task.isCancelled else { return }
            self?.autoSyncIfEnabled()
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

    /// 手动同步：失败抛错由界面明确提示。
    func syncNow() async throws -> String {
        debounceTask?.cancel()
        return try await runSync(manual: true)
    }

    /// 强制覆盖（界面已二次确认）：失败抛错由界面明确提示。
    func forceOverwrite(direction: ForceOverwriteDirection) async throws -> String {
        debounceTask?.cancel()
        return try await runSync(manual: true, overwrite: direction)
    }

    private func runSync(manual: Bool,
                         overwrite: ForceOverwriteDirection? = nil) async throws -> String {
        if isSyncing || isTesting {
            if manual { throw WebDAVSyncError.alreadySyncing }
            syncAgainRequested = true
            return ""
        }
        isSyncing = true
        defer { isSyncing = false }
        do {
            if let overwrite {
                // 覆盖期间的自动同步请求直接丢弃：覆盖后基线已对齐，
                // 不再补跑合并，免得把刚覆盖掉的旧数据带回来
                syncAgainRequested = false
                return try await performForceOverwrite(direction: overwrite)
            }
            var summary = try await performSync()
            // 同步期间又有变更：再跑一轮把最新状态推上去
            if syncAgainRequested {
                syncAgainRequested = false
                summary = try await performSync()
            }
            return summary
        } catch {
            syncAgainRequested = false
            // 自动同步失败静默：只记状态，不弹窗
            lastStatus = "\(overwrite == nil ? "同步" : "覆盖")失败：\(error.localizedDescription)"
            lastSyncSucceeded = false
            state.lastStatus = lastStatus
            state.lastSyncSucceeded = false
            persistState()
            throw error
        }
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

        // 1. 确保远程目录存在（已存在返回 405，属正常）
        try await ensureCollection(client: client, url: rootURL)
        try await ensureCollection(client: client, url: booksURL)

        // 2. 拉远程清单（404 = 首次同步）
        var remote = SyncManifest()
        let (manifestData, manifestStatus) = try await client.request(method: "GET", url: manifestURL)
        if manifestStatus == 200 {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            guard let decoded = try? decoder.decode(SyncManifest.self, from: manifestData) else {
                throw WebDAVSyncError.invalidRemoteData("sync.json 解析失败")
            }
            remote = decoded
        } else if manifestStatus != 404 {
            throw WebDAVSyncError.http(status: manifestStatus, action: "下载同步清单")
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
                var book = Self.bookUpdatedAt(local) >= entry.updatedAt ? local : entry.book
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
                let (data, status) = try await client.request(method: "GET", url: fileURL)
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
                let (_, status) = try await client.request(
                    method: "PUT", url: fileURL, body: uploadData,
                    headers: ["Content-Type": "application/json"]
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
            guard let current = currentLocalBooks[finalBooks[index].id],
                  (current.lastReadAt ?? .distantPast) > (finalBooks[index].lastReadAt ?? .distantPast)
            else { continue }
            finalBooks[index].lastReadChapterIndex = current.lastReadChapterIndex
            finalBooks[index].lastReadPageIndex = current.lastReadPageIndex
            finalBooks[index].lastReadAt = current.lastReadAt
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
        let (_, putStatus) = try await client.request(
            method: "PUT", url: manifestURL, body: manifestBody,
            headers: ["Content-Type": "application/json"]
        )
        guard [200, 201, 204].contains(putStatus) else {
            throw WebDAVSyncError.http(status: putStatus, action: "上传同步清单")
        }

        // 12. 记录状态
        state.bookTombstones = manifest.bookTombstones
        state.bookmarkTombstones = manifest.bookmarkTombstones
        lastSyncAt = now
        lastSyncSucceeded = true
        var summary = "同步成功：共 \(finalBooks.count) 本书"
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
        guard let remote = try await fetchManifest(client: client, url: manifestURL),
              !remote.books.isEmpty else {
            throw WebDAVSyncError.remoteEmpty
        }

        // 清单内按 id 去重，保持云端书架顺序
        var seenIDs: Set<UUID> = []
        let entries = remote.books.filter { seenIDs.insert($0.book.id).inserted }
        let remoteIDs = Set(entries.map { $0.book.id })

        // 全部下载并校验（可解码 + 哈希对得上）后才写本地
        var downloaded: [(entry: SyncBookEntry, data: Data, hash: String)] = []
        for entry in entries {
            let fileURL = booksURL.appendingPathComponent("\(entry.book.id.uuidString).json")
            let (data, status) = try await client.request(method: "GET", url: fileURL)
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
        try await ensureCollection(client: client, url: rootURL)
        try await ensureCollection(client: client, url: booksURL)

        // 云端现状（清单读不到也继续：靠文件列表清理孤儿）
        let existing = try? await fetchManifest(client: client, url: manifestURL)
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
            let (_, status) = try await client.request(
                method: "PUT", url: fileURL, body: uploadData,
                headers: ["Content-Type": "application/json"]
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
        try await uploadManifest(manifest, client: client, url: manifestURL)

        // 清单已是本地版，先落基线，再删云端独有的旧文件
        state.bookTombstones = manifest.bookTombstones
        state.bookmarkTombstones = manifest.bookmarkTombstones
        state.syncedContentHashes = hashes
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
    private func fetchManifest(client: WebDAVClient, url: URL) async throws -> SyncManifest? {
        let (data, status) = try await client.request(method: "GET", url: url)
        if status == 404 { return nil }
        guard status == 200 else {
            throw WebDAVSyncError.http(status: status, action: "下载同步清单")
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let manifest = try? decoder.decode(SyncManifest.self, from: data) else {
            throw WebDAVSyncError.invalidRemoteData("sync.json 解析失败")
        }
        return manifest
    }

    private func uploadManifest(_ manifest: SyncManifest,
                                client: WebDAVClient, url: URL) async throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let body = try encoder.encode(manifest)
        let (_, status) = try await client.request(
            method: "PUT", url: url, body: body,
            headers: ["Content-Type": "application/json"]
        )
        guard [200, 201, 204].contains(status) else {
            throw WebDAVSyncError.http(status: status, action: "上传同步清单")
        }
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
        max(book.addedAt, book.lastReadAt ?? book.addedAt)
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
