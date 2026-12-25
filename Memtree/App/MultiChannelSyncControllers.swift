import CryptoKit
import Foundation
import MindAnkiCore
import Network
import Observation
import Security
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// MARK: - Shared Sync Status Display

enum SyncChannelState: Equatable, Sendable {
    case unconfigured
    case idle(Date?)
    case syncing(String)
    case failed(String)

    var label: String {
        switch self {
        case .unconfigured: "未配置"
        case .idle(let date?): "已同步 · \(date.formatted(.relative(presentation: .named)))"
        case .idle(nil): "已就绪"
        case .syncing(let step): step
        case .failed(let message): message
        }
    }

    var isBusy: Bool {
        if case .syncing = self { return true }
        return false
    }

    var isError: Bool {
        if case .failed = self { return true }
        return false
    }
}

// MARK: - 1. WebDAV Universal Sync Controller (Jianguoyun / Nextcloud / NAS / Koofr)

@MainActor
@Observable
final class WebDAVSyncController {
    enum ProviderPreset: String, CaseIterable, Identifiable, Sendable {
        case jianguoyun
        case nextcloud
        case custom

        var id: String { rawValue }

        var title: String {
            switch self {
            case .jianguoyun: "坚果云 (推荐)"
            case .nextcloud: "Nextcloud / 群晖"
            case .custom: "自定义 WebDAV"
            }
        }

        var defaultServerURL: String {
            switch self {
            case .jianguoyun: "https://dav.jianguoyun.com/dav/"
            case .nextcloud: ""
            case .custom: ""
            }
        }
    }

    enum AutoSyncInterval: Int, CaseIterable, Identifiable, Sendable {
        case manual = 0
        case fast15s = 15
        case oneMinute = 60
        case fiveMinutes = 300

        var id: Int { rawValue }

        var title: String {
            switch self {
            case .manual: "仅手动与启动时"
            case .fast15s: "每 15 秒（前台准实时）"
            case .oneMinute: "每 1 分钟"
            case .fiveMinutes: "每 5 分钟"
            }
        }
    }

    private static let presetKey = "webdav.preset"
    private static let serverURLKey = "webdav.serverURL"
    private static let usernameKey = "webdav.username"
    private static let folderNameKey = "webdav.folderName"
    private static let autoSyncLaunchKey = "webdav.autoSyncOnLaunch"
    private static let intervalKey = "webdav.autoSyncInterval"
    private static let lastSyncKey = "webdav.lastSyncTimestamp"
    private static let keychainService = "com.anymoice.memtree.webdav"
    private static let keychainAccount = "appPassword"
    nonisolated static let remoteFilename = "memtree-sync-v1.json"

    private let defaults: UserDefaults
    private var database: AppDatabase?
    private var loopTask: Task<Void, Never>?
    private var debouncePushTask: Task<Void, Never>?
    private var hasPendingLocalChanges = false
    private var lastRemoteETag: String?

    var preset: ProviderPreset {
        didSet {
            defaults.set(preset.rawValue, forKey: Self.presetKey)
            if preset == .jianguoyun && serverURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                serverURL = ProviderPreset.jianguoyun.defaultServerURL
            }
        }
    }

    var serverURL: String {
        didSet {
            defaults.set(serverURL.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Self.serverURLKey)
            refreshIdleStatus()
        }
    }

    var username: String {
        didSet {
            defaults.set(username.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Self.usernameKey)
            refreshIdleStatus()
        }
    }

    var password: String {
        didSet {
            Self.savePassword(password)
            refreshIdleStatus()
        }
    }

    var remoteFolder: String {
        didSet { defaults.set(remoteFolder, forKey: Self.folderNameKey) }
    }

    var autoSyncOnLaunch: Bool {
        didSet { defaults.set(autoSyncOnLaunch, forKey: Self.autoSyncLaunchKey) }
    }

    var autoSyncInterval: AutoSyncInterval {
        didSet {
            defaults.set(autoSyncInterval.rawValue, forKey: Self.intervalKey)
            restartPeriodicLoop()
        }
    }

    private(set) var status: SyncChannelState = .unconfigured

    var isConfigured: Bool {
        Self.buildEndpointURLs(serverURL: serverURL, folder: remoteFolder) != nil
            && !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !password.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let rawPreset = defaults.string(forKey: Self.presetKey).flatMap(ProviderPreset.init(rawValue:)) ?? .jianguoyun
        self.preset = rawPreset
        let savedURL = defaults.string(forKey: Self.serverURLKey)
        self.serverURL = (savedURL?.isEmpty == false) ? savedURL! : rawPreset.defaultServerURL
        self.username = defaults.string(forKey: Self.usernameKey) ?? ""
        self.password = Self.loadPassword()
        self.remoteFolder = defaults.string(forKey: Self.folderNameKey) ?? "Memtree"
        if defaults.object(forKey: Self.autoSyncLaunchKey) == nil {
            self.autoSyncOnLaunch = true
        } else {
            self.autoSyncOnLaunch = defaults.bool(forKey: Self.autoSyncLaunchKey)
        }
        if defaults.object(forKey: Self.intervalKey) == nil {
            self.autoSyncInterval = .fast15s
        } else {
            let savedInterval = defaults.integer(forKey: Self.intervalKey)
            self.autoSyncInterval = AutoSyncInterval(rawValue: savedInterval) ?? .fast15s
        }
        refreshIdleStatus()
    }

    func start(database: AppDatabase) {
        self.database = database
        restartPeriodicLoop()
        if isConfigured && autoSyncOnLaunch {
            Task { await syncNow(silentIfUnconfigured: true) }
        }
    }

    /// Triggers an ultra-fast 2.5-second debounced push whenever local data changes.
    func notifyLocalChange() {
        guard isConfigured, database != nil else { return }
        hasPendingLocalChanges = true
        debouncePushTask?.cancel()
        debouncePushTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(2500))
            guard !Task.isCancelled, let self else { return }
            if self.isConfigured && !self.status.isBusy {
                await self.syncNow(silentIfUnconfigured: true)
            }
        }
    }

    func disconnect() {
        loopTask?.cancel()
        loopTask = nil
        debouncePushTask?.cancel()
        debouncePushTask = nil
        hasPendingLocalChanges = false
        lastRemoteETag = nil
        password = ""
        defaults.removeObject(forKey: Self.lastSyncKey)
        status = .unconfigured
    }

    private func refreshIdleStatus() {
        guard !status.isBusy else { return }
        if isConfigured {
            let ts = defaults.double(forKey: Self.lastSyncKey)
            status = .idle(ts > 0 ? Date(timeIntervalSince1970: ts) : nil)
        } else {
            status = .unconfigured
        }
    }

    private func restartPeriodicLoop() {
        loopTask?.cancel()
        loopTask = nil
        let seconds = autoSyncInterval.rawValue
        guard seconds > 0, database != nil else { return }
        loopTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(seconds))
                guard !Task.isCancelled, let self else { break }
                if self.isConfigured && !self.status.isBusy {
                    await self.checkRemoteAndSyncIfChanged()
                }
            }
        }
    }

    /// Lightweight HEAD probe: skips full download/upload if remote ETag/Last-Modified is unchanged and no local edits exist.
    func checkRemoteAndSyncIfChanged() async {
        guard isConfigured, database != nil, !status.isBusy else { return }
        if hasPendingLocalChanges {
            await syncNow(silentIfUnconfigured: true)
            return
        }
        guard let endpoints = Self.buildEndpointURLs(serverURL: serverURL, folder: remoteFolder) else { return }
        let authHeader = Self.basicAuthorizationHeader(username: username, password: password)

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 10
        let session = URLSession(configuration: config)
        var headReq = URLRequest(url: endpoints.fileURL)
        headReq.httpMethod = "HEAD"
        headReq.setValue(authHeader, forHTTPHeaderField: "Authorization")
        headReq.setValue("no-cache", forHTTPHeaderField: "Cache-Control")

        if let (_, resp) = try? await session.data(for: headReq),
           let http = resp as? HTTPURLResponse,
           (200...299).contains(http.statusCode) {
            let tag = http.value(forHTTPHeaderField: "ETag")
                ?? http.value(forHTTPHeaderField: "Last-Modified")
                ?? http.value(forHTTPHeaderField: "Content-Length")
            if let tag, !tag.isEmpty, tag == lastRemoteETag {
                return
            }
        }
        await syncNow(silentIfUnconfigured: true)
    }

    // MARK: Pure Endpoint & Auth Helpers (Unit-Testable)

    nonisolated static func sanitizeFolderName(_ folder: String) -> String {
        let trimmed = folder
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/\\"))
        return trimmed.isEmpty ? "Memtree" : trimmed
    }

    nonisolated static func buildEndpointURLs(serverURL: String, folder: String) -> (directoryURL: URL, fileURL: URL)? {
        var raw = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        if !raw.lowercased().hasPrefix("http://") && !raw.lowercased().hasPrefix("https://") {
            raw = "https://" + raw
        }
        if !raw.hasSuffix("/") { raw += "/" }
        guard let base = URL(string: raw),
              let scheme = base.scheme?.lowercased(),
              (scheme == "https" || scheme == "http"),
              base.host?.isEmpty == false else {
            return nil
        }
        let cleanFolder = sanitizeFolderName(folder)
        let dirURL = base.appendingPathComponent(cleanFolder, isDirectory: true)
        let fileURL = dirURL.appendingPathComponent(remoteFilename, isDirectory: false)
        return (dirURL, fileURL)
    }

    nonisolated static func basicAuthorizationHeader(username: String, password: String) -> String {
        let raw = "\(username.trimmingCharacters(in: .whitespacesAndNewlines)):\(password)"
        return "Basic " + Data(raw.utf8).base64EncodedString()
    }

    // MARK: Bidirectional WebDAV Sync

    func syncNow(silentIfUnconfigured: Bool = false) async {
        guard let db = database else { return }
        guard let endpoints = Self.buildEndpointURLs(serverURL: serverURL, folder: remoteFolder),
              isConfigured else {
            if !silentIfUnconfigured {
                status = .failed("请先填写完整的 WebDAV 地址、账号与应用密码")
            }
            return
        }
        guard !status.isBusy else { return }

        let authHeader = Self.basicAuthorizationHeader(username: username, password: password)
        status = .syncing("正在连接 WebDAV…")

        do {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 25
            config.timeoutIntervalForResource = 60
            let session = URLSession(configuration: config)

            // 1. Ensure remote directory exists via MKCOL (201 created, 405/301/200 already exists).
            var mkcol = URLRequest(url: endpoints.directoryURL)
            mkcol.httpMethod = "MKCOL"
            mkcol.setValue(authHeader, forHTTPHeaderField: "Authorization")
            let (_, mkResp) = try await session.data(for: mkcol)
            if let http = mkResp as? HTTPURLResponse {
                if http.statusCode == 401 || http.statusCode == 403 {
                    throw WebDAVError.unauthorized
                }
            }

            // 2. Fetch existing remote snapshot if present.
            status = .syncing("正在拉取远端变更…")
            var getReq = URLRequest(url: endpoints.fileURL)
            getReq.httpMethod = "GET"
            getReq.setValue(authHeader, forHTTPHeaderField: "Authorization")
            getReq.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
            let (remoteData, getResp) = try await session.data(for: getReq)
            guard let getHTTP = getResp as? HTTPURLResponse else {
                throw WebDAVError.invalidResponse
            }
            let remoteSnapshot: SyncSnapshot?
            if getHTTP.statusCode == 404 {
                remoteSnapshot = nil
            } else if getHTTP.statusCode == 401 || getHTTP.statusCode == 403 {
                throw WebDAVError.unauthorized
            } else if (200...299).contains(getHTTP.statusCode) {
                if remoteData.isEmpty {
                    remoteSnapshot = nil
                } else {
                    let decoder = JSONDecoder()
                    decoder.dateDecodingStrategy = .secondsSince1970
                    remoteSnapshot = try decoder.decode(SyncSnapshot.self, from: remoteData)
                }
            } else {
                throw WebDAVError.httpStatus(getHTTP.statusCode)
            }

            // 3. Merge locally with LWW conflict resolution + attach local media manifest.
            status = .syncing("正在合并多端数据…")
            let mediaDir = try AppPaths.mediaDirectory()
            let (merged, localManifest) = try await Task.detached(priority: .userInitiated) {
                let repo = SyncRepository(db)
                if let remoteSnapshot {
                    PreSyncConflictBackup.saveBeforeMerge(repo: repo, remote: remoteSnapshot, channel: "webdav")
                }
                var (unified, _) = try repo.mergeSnapshot(remoteSnapshot)
                let manifest = (try? SyncRepository.buildMediaManifest(mediaDirectory: mediaDir)) ?? []
                unified.mediaManifest = manifest
                let encoder = JSONEncoder()
                encoder.dateEncodingStrategy = .secondsSince1970
                return (try encoder.encode(unified), manifest)
            }.value

            // 4. Incremental media delta sync (only missing/changed files by SHA-1).
            let remoteManifest = remoteSnapshot?.mediaManifest ?? []
            let (toUpload, toDownload) = SyncRepository.diffMediaManifests(local: localManifest, remote: remoteManifest)
            if !toUpload.isEmpty || !toDownload.isEmpty {
                let mediaFolderURL = endpoints.directoryURL.appendingPathComponent("media", isDirectory: true)
                if !toUpload.isEmpty {
                    status = .syncing("正在增量上传 \(toUpload.count) 个媒体文件…")
                    var mkMedia = URLRequest(url: mediaFolderURL)
                    mkMedia.httpMethod = "MKCOL"
                    mkMedia.setValue(authHeader, forHTTPHeaderField: "Authorization")
                    _ = try? await session.data(for: mkMedia)
                    for item in toUpload {
                        let localFile = mediaDir.appendingPathComponent(item.filename)
                        guard let data = try? Data(contentsOf: localFile) else { continue }
                        var putMedia = URLRequest(url: mediaFolderURL.appendingPathComponent(item.filename))
                        putMedia.httpMethod = "PUT"
                        putMedia.setValue(authHeader, forHTTPHeaderField: "Authorization")
                        putMedia.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
                        _ = try? await session.upload(for: putMedia, from: data)
                    }
                }
                if !toDownload.isEmpty {
                    status = .syncing("正在增量下载 \(toDownload.count) 个媒体文件…")
                    for item in toDownload {
                        var getMedia = URLRequest(url: mediaFolderURL.appendingPathComponent(item.filename))
                        getMedia.httpMethod = "GET"
                        getMedia.setValue(authHeader, forHTTPHeaderField: "Authorization")
                        if let (data, resp) = try? await session.data(for: getMedia),
                           let http = resp as? HTTPURLResponse,
                           (200...299).contains(http.statusCode),
                           !data.isEmpty {
                            let dest = mediaDir.appendingPathComponent(item.filename)
                            try? data.write(to: dest, options: .atomic)
                            MediaImageCache.shared.invalidate(filename: item.filename)
                        }
                    }
                }
            }

            // 5. Upload unified snapshot via PUT.
            status = .syncing("正在上传同步快照…")
            var putReq = URLRequest(url: endpoints.fileURL)
            putReq.httpMethod = "PUT"
            putReq.setValue(authHeader, forHTTPHeaderField: "Authorization")
            putReq.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            let (_, putResp) = try await session.upload(for: putReq, from: merged)
            guard let putHTTP = putResp as? HTTPURLResponse else {
                throw WebDAVError.invalidResponse
            }
            guard (200...299).contains(putHTTP.statusCode) else {
                if putHTTP.statusCode == 401 || putHTTP.statusCode == 403 {
                    throw WebDAVError.unauthorized
                }
                throw WebDAVError.httpStatus(putHTTP.statusCode)
            }

            let now = Date.now
            hasPendingLocalChanges = false
            if let etag = putHTTP.value(forHTTPHeaderField: "ETag")
                ?? putHTTP.value(forHTTPHeaderField: "Last-Modified") {
                lastRemoteETag = etag
            } else {
                var headReq = URLRequest(url: endpoints.fileURL)
                headReq.httpMethod = "HEAD"
                headReq.setValue(authHeader, forHTTPHeaderField: "Authorization")
                if let (_, headResp) = try? await session.data(for: headReq),
                   let headHTTP = headResp as? HTTPURLResponse {
                    lastRemoteETag = headHTTP.value(forHTTPHeaderField: "ETag")
                        ?? headHTTP.value(forHTTPHeaderField: "Last-Modified")
                        ?? headHTTP.value(forHTTPHeaderField: "Content-Length")
                }
            }
            defaults.set(now.timeIntervalSince1970, forKey: Self.lastSyncKey)
            status = .idle(now)
        } catch {
            status = .failed((error as? WebDAVError)?.message ?? "WebDAV 同步失败：\(error.localizedDescription)")
        }
    }

    enum WebDAVError: Error {
        case unauthorized
        case invalidResponse
        case httpStatus(Int)

        var message: String {
            switch self {
            case .unauthorized:
                "账号或应用密码错误（401/403），坚果云请使用「第三方应用密码」而非登录密码"
            case .invalidResponse:
                "服务器响应异常，请检查 WebDAV 地址"
            case .httpStatus(let code):
                "WebDAV 服务器返回错误状态码 (\(code))"
            }
        }
    }

    // MARK: Keychain Storage

    private static func loadPassword() -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let str = String(data: data, encoding: .utf8) else {
            return ""
        }
        return str
    }

    private static func savePassword(_ value: String) {
        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
        ]
        SecItemDelete(baseQuery as CFDictionary)
        guard !value.isEmpty else { return }
        var insert = baseQuery
        insert[kSecValueData as String] = Data(value.utf8)
        insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(insert as CFDictionary, nil)
    }
}

// MARK: - 2. Security-Scoped Folder Sync (iCloud Drive / Files App — No Paid Dev Account Required)

@MainActor
@Observable
final class FolderSyncController {
    private static let bookmarkKey = "foldersync.bookmarkData"
    private static let directPathKey = "foldersync.directFolderPath"
    private static let autoSubfolderKey = "foldersync.useMemtreeSubfolder"
    private static let singleFileModeKey = "foldersync.isSingleFile"
    private static let folderDisplayKey = "foldersync.folderDisplayName"
    private static let autoSyncKey = "foldersync.autoSync"
    private static let lastSyncKey = "foldersync.lastSyncTimestamp"
    static let defaultFolderName = "Memtree"
    static let snapshotFilename = "memtree-sync-v1.json"

    enum AutoConnectResult: Equatable {
        case connected(displayName: String)
        case needsSystemGrant
        case failed(String)
    }

    private let defaults: UserDefaults
    private var database: AppDatabase?
    /// Retained security-scoped URL for the current session so iOS single-file access stays live without re-resolving.
    private var activeSecurityScopedURL: URL?

    private(set) var folderDisplayName: String
    private(set) var status: SyncChannelState = .unconfigured
    private(set) var hasBookmark: Bool = false
    private(set) var isSingleFileMode: Bool = false

    var autoSyncEnabled: Bool {
        didSet { defaults.set(autoSyncEnabled, forKey: Self.autoSyncKey) }
    }

    var isConfigured: Bool {
        hasBookmark
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.folderDisplayName = defaults.string(forKey: Self.folderDisplayKey) ?? ""
        self.isSingleFileMode = defaults.bool(forKey: Self.singleFileModeKey)
        if defaults.object(forKey: Self.autoSyncKey) == nil {
            self.autoSyncEnabled = true
        } else {
            self.autoSyncEnabled = defaults.bool(forKey: Self.autoSyncKey)
        }
        let hasData = defaults.data(forKey: Self.bookmarkKey) != nil
            || !(defaults.string(forKey: Self.directPathKey) ?? "").isEmpty
        self.hasBookmark = hasData
        if hasData {
            let ts = defaults.double(forKey: Self.lastSyncKey)
            self.status = .idle(ts > 0 ? Date(timeIntervalSince1970: ts) : nil)
        } else {
            self.status = .unconfigured
        }
    }

    func start(database: AppDatabase) {
        self.database = database
        if isConfigured && autoSyncEnabled {
            Task { await syncNow() }
        }
    }

    /// One-click automated iCloud Drive `Memtree` folder discovery & creation.
    func autoConnectICloudMemtreeFolder() -> AutoConnectResult {
        let fm = FileManager.default

        if let containerRoot = fm.url(forUbiquityContainerIdentifier: nil) {
            let target = containerRoot
                .appendingPathComponent("Documents", isDirectory: true)
                .appendingPathComponent(Self.defaultFolderName, isDirectory: true)
            do {
                try fm.createDirectory(at: target, withIntermediateDirectories: true)
                return bindDirectFolder(target, displayName: "iCloud 云盘 / \(Self.defaultFolderName)")
            } catch {
                // Fall through
            }
        }

        #if os(macOS)
        let cloudDocs = fm.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        if fm.fileExists(atPath: cloudDocs.path) {
            let target = cloudDocs.appendingPathComponent(Self.defaultFolderName, isDirectory: true)
            do {
                try fm.createDirectory(at: target, withIntermediateDirectories: true)
                return bindDirectFolder(target, displayName: "iCloud 云盘 / \(Self.defaultFolderName)")
            } catch {
                return .needsSystemGrant
            }
        }
        #endif

        return .needsSystemGrant
    }

    private func bindDirectFolder(_ folderURL: URL, displayName: String) -> AutoConnectResult {
        releaseActiveScopedURL()
        defaults.removeObject(forKey: Self.bookmarkKey)
        defaults.set(folderURL.path, forKey: Self.directPathKey)
        defaults.set(false, forKey: Self.autoSubfolderKey)
        defaults.set(false, forKey: Self.singleFileModeKey)
        defaults.set(displayName, forKey: Self.folderDisplayKey)
        hasBookmark = true
        isSingleFileMode = false
        folderDisplayName = displayName
        status = .idle(nil)
        Task { await syncNow() }
        return .connected(displayName: displayName)
    }

    private func releaseActiveScopedURL() {
        if let prev = activeSecurityScopedURL {
            prev.stopAccessingSecurityScopedResource()
            activeSecurityScopedURL = nil
        }
    }

    /// Binds a single `memtree-sync-v1.json` file picked via `forOpeningContentTypes(..., asCopy: false)`.
    /// Keeps the security-scoped resource active in memory AND stores a full (non-minimal) bookmark.
    @discardableResult
    func bindSyncFile(url: URL) -> Bool {
        releaseActiveScopedURL()
        let accessed = url.startAccessingSecurityScopedResource()

        do {
            #if os(macOS)
            let bookmark = try url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
            #else
            var bookmarkData: Data?
            var coordError: NSError?
            let coordinator = NSFileCoordinator()
            coordinator.coordinate(readingItemAt: url, options: .withoutChanges, error: &coordError) { coordinatedURL in
                bookmarkData = try? coordinatedURL.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
            }
            let bookmark = try bookmarkData ?? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
            #endif
            if accessed {
                activeSecurityScopedURL = url
            }
            defaults.set(bookmark, forKey: Self.bookmarkKey)
            defaults.set(url.path, forKey: Self.directPathKey)
            defaults.set(false, forKey: Self.autoSubfolderKey)
            defaults.set(true, forKey: Self.singleFileModeKey)
            hasBookmark = true
            isSingleFileMode = true
            let display = "iCloud / \(url.lastPathComponent)"
            folderDisplayName = display
            defaults.set(display, forKey: Self.folderDisplayKey)
            status = .idle(nil)
            Task { await syncNow() }
            return true
        } catch {
            if accessed { url.stopAccessingSecurityScopedResource() }
            status = .failed("无法保存 iCloud 同步文件权限：\(error.localizedDescription)")
            return false
        }
    }

    /// Creates a temporary `memtree-sync-v1.json` snapshot file ready to be exported into
    /// `iCloud Drive/Memtree` via `UIDocumentPickerViewController(forExporting:asCopy:false)`.
    func prepareExportableSyncFile() throws -> URL {
        guard let db = database else {
            throw NSError(domain: "MemtreeSync", code: 1, userInfo: [NSLocalizedDescriptionKey: "数据库尚未就绪"])
        }
        let repo = SyncRepository(db)
        var snapshot = try repo.exportSnapshot()
        if let mediaDir = try? AppPaths.mediaDirectory() {
            snapshot.mediaManifest = (try? SyncRepository.buildMediaManifest(mediaDirectory: mediaDir)) ?? []
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        let data = try encoder.encode(snapshot)
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(Self.snapshotFilename, isDirectory: false)
        try data.write(to: tempURL, options: .atomic)
        return tempURL
    }

    @discardableResult
    func bindFolder(url rawURL: URL) -> Bool {
        var url = rawURL
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
        }
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue {
            #if os(iOS)
            return bindSyncFile(url: url)
            #else
            url = url.deletingLastPathComponent()
            #endif
        }

        let alreadyNamedMemtree = url.lastPathComponent.caseInsensitiveCompare(Self.defaultFolderName) == .orderedSame
        let useSubfolder = !alreadyNamedMemtree
        let effectiveDir = useSubfolder
            ? url.appendingPathComponent(Self.defaultFolderName, isDirectory: true)
            : url
        if useSubfolder {
            try? FileManager.default.createDirectory(at: effectiveDir, withIntermediateDirectories: true)
        }

        do {
            #if os(macOS)
            let bookmark = try url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
            #else
            var bookmarkData: Data?
            var coordError: NSError?
            let coordinator = NSFileCoordinator()
            coordinator.coordinate(readingItemAt: url, options: .withoutChanges, error: &coordError) { coordinatedURL in
                bookmarkData = try? coordinatedURL.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
            }
            let bookmark = try bookmarkData ?? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
            #endif
            releaseActiveScopedURL()
            defaults.set(bookmark, forKey: Self.bookmarkKey)
            defaults.set(url.path, forKey: Self.directPathKey)
            defaults.set(useSubfolder, forKey: Self.autoSubfolderKey)
            defaults.set(false, forKey: Self.singleFileModeKey)
            hasBookmark = true
            isSingleFileMode = false
            let baseName = url.lastPathComponent.isEmpty ? "iCloud 云盘" : url.lastPathComponent
            let display = useSubfolder ? "\(baseName) / \(Self.defaultFolderName)" : baseName
            folderDisplayName = display
            defaults.set(display, forKey: Self.folderDisplayKey)
            status = .idle(nil)
            Task { await syncNow() }
            return true
        } catch {
            releaseActiveScopedURL()
            defaults.removeObject(forKey: Self.bookmarkKey)
            defaults.set(effectiveDir.path, forKey: Self.directPathKey)
            defaults.set(false, forKey: Self.autoSubfolderKey)
            defaults.set(false, forKey: Self.singleFileModeKey)
            hasBookmark = true
            isSingleFileMode = false
            let display = "iCloud 云盘 / \(Self.defaultFolderName)"
            folderDisplayName = display
            defaults.set(display, forKey: Self.folderDisplayKey)
            status = .idle(nil)
            Task { await syncNow() }
            return true
        }
    }

    func unbindFolder() {
        releaseActiveScopedURL()
        defaults.removeObject(forKey: Self.bookmarkKey)
        defaults.removeObject(forKey: Self.directPathKey)
        defaults.removeObject(forKey: Self.autoSubfolderKey)
        defaults.removeObject(forKey: Self.singleFileModeKey)
        defaults.removeObject(forKey: Self.folderDisplayKey)
        defaults.removeObject(forKey: Self.lastSyncKey)
        hasBookmark = false
        isSingleFileMode = false
        folderDisplayName = ""
        status = .unconfigured
    }

    func syncNow() async {
        guard let db = database, isConfigured, !status.isBusy else { return }

        status = .syncing(isSingleFileMode ? "正在同步 iCloud 单文件…" : "正在同步 iCloud「Memtree」…")
        do {
            let rootURL: URL
            var needsStopScope = false

            if let liveURL = activeSecurityScopedURL {
                rootURL = liveURL
            } else if let bookmark = defaults.data(forKey: Self.bookmarkKey) {
                var isStale = false
                #if os(macOS)
                let resolved = try URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &isStale)
                #else
                let resolved = try URL(resolvingBookmarkData: bookmark, options: [], relativeTo: nil, bookmarkDataIsStale: &isStale)
                #endif
                needsStopScope = resolved.startAccessingSecurityScopedResource()
                if isStale {
                    #if os(macOS)
                    if let refreshed = try? resolved.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil) {
                        defaults.set(refreshed, forKey: Self.bookmarkKey)
                    }
                    #else
                    if let refreshed = try? resolved.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
                        defaults.set(refreshed, forKey: Self.bookmarkKey)
                    }
                    #endif
                }
                rootURL = resolved
            } else if let directPath = defaults.string(forKey: Self.directPathKey), !directPath.isEmpty {
                rootURL = URL(fileURLWithPath: directPath, isDirectory: !isSingleFileMode)
            } else {
                status = .unconfigured
                return
            }

            defer {
                if needsStopScope { rootURL.stopAccessingSecurityScopedResource() }
            }

            let singleFile = isSingleFileMode
            let folderURL: URL
            let fileURL: URL
            if singleFile {
                fileURL = rootURL
                folderURL = rootURL.deletingLastPathComponent()
            } else {
                let useSubfolder = defaults.bool(forKey: Self.autoSubfolderKey)
                folderURL = useSubfolder
                    ? rootURL.appendingPathComponent(Self.defaultFolderName, isDirectory: true)
                    : rootURL
                try? FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
                fileURL = folderURL.appendingPathComponent(Self.snapshotFilename, isDirectory: false)
            }

            #if os(macOS) || os(iOS)
            try? FileManager.default.startDownloadingUbiquitousItem(at: fileURL)
            #endif

            var remoteData: Data?
            var readCoordError: NSError?
            var readThrowError: Error?
            let readCoordinator = NSFileCoordinator()
            readCoordinator.coordinate(readingItemAt: fileURL, options: [], error: &readCoordError) { coordURL in
                do {
                    remoteData = try Data(contentsOf: coordURL)
                } catch let nsErr as NSError where nsErr.domain == NSCocoaErrorDomain && nsErr.code == NSFileReadNoSuchFileError {
                    remoteData = nil
                } catch {
                    readThrowError = error
                }
            }
            if let readCoordError { throw readCoordError }
            if let readThrowError { throw readThrowError }

            let mediaDir = try AppPaths.mediaDirectory()
            let remoteMediaDir = folderURL.appendingPathComponent("media", isDirectory: true)
            let existingRemoteBytes = remoteData
            let mergedData = try await Task.detached(priority: .userInitiated) {
                let remoteSnapshot: SyncSnapshot?
                if let existingRemoteBytes, !existingRemoteBytes.isEmpty {
                    let decoder = JSONDecoder()
                    decoder.dateDecodingStrategy = .secondsSince1970
                    remoteSnapshot = try decoder.decode(SyncSnapshot.self, from: existingRemoteBytes)
                } else {
                    remoteSnapshot = nil
                }
                let repo = SyncRepository(db)
                if let remoteSnapshot {
                    PreSyncConflictBackup.saveBeforeMerge(repo: repo, remote: remoteSnapshot, channel: singleFile ? "icloud-file" : "folder")
                }
                var (unified, _) = try repo.mergeSnapshot(remoteSnapshot)
                let localManifest = (try? SyncRepository.buildMediaManifest(mediaDirectory: mediaDir)) ?? []
                if !singleFile {
                    let remoteManifest = (try? SyncRepository.buildMediaManifest(mediaDirectory: remoteMediaDir)) ?? []
                    let (toUpload, toDownload) = SyncRepository.diffMediaManifests(local: localManifest, remote: remoteManifest)
                    let fm = FileManager.default
                    if !toUpload.isEmpty {
                        try? fm.createDirectory(at: remoteMediaDir, withIntermediateDirectories: true)
                        for item in toUpload {
                            let src = mediaDir.appendingPathComponent(item.filename)
                            let dst = remoteMediaDir.appendingPathComponent(item.filename)
                            if let data = try? Data(contentsOf: src) {
                                try? data.write(to: dst, options: .atomic)
                            }
                        }
                    }
                    if !toDownload.isEmpty {
                        for item in toDownload {
                            let src = remoteMediaDir.appendingPathComponent(item.filename)
                            #if os(macOS) || os(iOS)
                            try? fm.startDownloadingUbiquitousItem(at: src)
                            #endif
                            let dst = mediaDir.appendingPathComponent(item.filename)
                            if let data = try? Data(contentsOf: src), !data.isEmpty {
                                try? data.write(to: dst, options: .atomic)
                            }
                        }
                    }
                }
                unified.mediaManifest = (try? SyncRepository.buildMediaManifest(mediaDirectory: mediaDir)) ?? localManifest
                let encoder = JSONEncoder()
                encoder.dateEncodingStrategy = .secondsSince1970
                return try encoder.encode(unified)
            }.value

            // Fingerprint skip: if the merged snapshot is byte-identical to what iCloud already holds,
            // skip the coordinated disk write to avoid unnecessary iCloud Drive re-upload churn.
            let shouldWriteToCloud: Bool = {
                guard let existingRemoteBytes else { return true }
                guard existingRemoteBytes.count == mergedData.count else { return true }
                return SHA256.hash(data: existingRemoteBytes) != SHA256.hash(data: mergedData)
            }()

            if shouldWriteToCloud {
                var writeCoordError: NSError?
                var writeThrowError: Error?
                let writeCoordinator = NSFileCoordinator()
                // CRITICAL for iOS single-file security-scoped URLs:
                // Do NOT use `.forReplacing` or `.atomic` because both require parent-directory write
                // permission to create a temporary sibling file. In-place coordinated write succeeds!
                writeCoordinator.coordinate(
                    writingItemAt: fileURL,
                    options: singleFile ? [] : .forReplacing,
                    error: &writeCoordError
                ) { coordURL in
                    do {
                        try mergedData.write(to: coordURL, options: singleFile ? [] : .atomic)
                    } catch {
                        writeThrowError = error
                    }
                }
                if let writeCoordError { throw writeCoordError }
                if let writeThrowError { throw writeThrowError }
            }

            let now = Date.now
            defaults.set(now.timeIntervalSince1970, forKey: Self.lastSyncKey)
            status = .idle(now)
        } catch {
            status = .failed("iCloud 同步失败：\(error.localizedDescription)")
        }
    }
}

// MARK: - 3. Real-Time LAN Peer-to-Peer Sync Controller (Bonjour + Network.framework)

struct LanSyncEnvelope: Codable, Sendable {
    var protocolVersion: Int = 2
    var senderID: String
    var senderName: String
    var passcodeDigest: String?
    var snapshot: SyncSnapshot
    /// Incremental media payload containing only files missing on the peer (capped per sync batch).
    var mediaBlobs: [String: Data]? = nil
}

@MainActor
@Observable
final class LanPeerSyncController {
    struct DiscoveredPeer: Identifiable, Hashable {
        var id: String
        var name: String
        var endpoint: NWEndpoint
    }

    nonisolated static let bonjourServiceType = "_memtree-sync._tcp"
    private static let enabledKey = "lansync.isEnabled"
    private static let autoRealtimeKey = "lansync.autoRealtime"
    private static let passcodeKey = "lansync.passcode"
    private static let peerIDKey = "lansync.localPeerID"
    private static let lastSyncKey = "lansync.lastSyncTimestamp"
    nonisolated private static let maxFrameBytes = 64 * 1024 * 1024

    private let defaults: UserDefaults
    private var database: AppDatabase?
    private var listener: NWListener?
    private var browser: NWBrowser?
    private var pathMonitor: NWPathMonitor?
    private var lastPathSatisfied: Bool?
    private var realtimeDebounceTask: Task<Void, Never>?

    let localPeerID: String
    let localDeviceName: String

    var isEnabled: Bool {
        didSet {
            defaults.set(isEnabled, forKey: Self.enabledKey)
            if isEnabled {
                startNetworking()
            } else {
                stopNetworking()
            }
        }
    }

    var autoRealtimePush: Bool {
        didSet { defaults.set(autoRealtimePush, forKey: Self.autoRealtimeKey) }
    }

    var pairingPasscode: String {
        didSet { defaults.set(pairingPasscode.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Self.passcodeKey) }
    }

    private(set) var peers: [DiscoveredPeer] = []
    private(set) var status: SyncChannelState = .unconfigured

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let savedID = defaults.string(forKey: Self.peerIDKey), !savedID.isEmpty {
            self.localPeerID = savedID
        } else {
            let fresh = String(UUID().uuidString.prefix(8)).lowercased()
            defaults.set(fresh, forKey: Self.peerIDKey)
            self.localPeerID = fresh
        }
        #if os(macOS)
        self.localDeviceName = Host.current().localizedName ?? "Mac"
        #else
        self.localDeviceName = UIDevice.current.name
        #endif
        self.isEnabled = defaults.bool(forKey: Self.enabledKey)
        if defaults.object(forKey: Self.autoRealtimeKey) == nil {
            self.autoRealtimePush = true
        } else {
            self.autoRealtimePush = defaults.bool(forKey: Self.autoRealtimeKey)
        }
        self.pairingPasscode = defaults.string(forKey: Self.passcodeKey) ?? ""
        if defaults.bool(forKey: Self.enabledKey) {
            let ts = defaults.double(forKey: Self.lastSyncKey)
            self.status = .idle(ts > 0 ? Date(timeIntervalSince1970: ts) : nil)
        } else {
            self.status = .unconfigured
        }
    }

    func start(database: AppDatabase) {
        self.database = database
        if isEnabled {
            startNetworking()
        }
    }

    /// Triggered automatically when local library rows change while LAN real-time sync is active.
    func notifyLocalChange() {
        guard isEnabled, autoRealtimePush, !peers.isEmpty, !status.isBusy else { return }
        realtimeDebounceTask?.cancel()
        realtimeDebounceTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(750))
            guard !Task.isCancelled, let self else { return }
            await self.syncWithAllPeers()
        }
    }

    func syncWithAllPeers() async {
        for peer in peers {
            await sync(with: peer)
        }
    }

    // MARK: Pure Framing & Passcode Digest Helpers (Unit-Testable)

    nonisolated static func passcodeDigest(for raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let digest = SHA256.hash(data: Data(("memtree-lan:" + trimmed).utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    nonisolated static func encodeLengthPrefixedFrame(_ payload: Data) -> Data {
        var len = UInt32(payload.count).bigEndian
        var frame = Data(bytes: &len, count: 4)
        frame.append(payload)
        return frame
    }

    nonisolated static func decodeFrameLength(from header: Data) -> Int? {
        guard header.count == 4 else { return nil }
        let raw = header.withUnsafeBytes { ptr -> UInt32 in
            var v: UInt32 = 0
            memcpy(&v, ptr.baseAddress!, 4)
            return UInt32(bigEndian: v)
        }
        let length = Int(raw)
        guard length > 0 && length <= maxFrameBytes else { return nil }
        return length
    }

    /// Called when the app returns to foreground after sleep/background so Bonjour discovery recovers seamlessly.
    func handleAppDidBecomeActive() {
        guard isEnabled, database != nil, !status.isBusy else { return }
        if listener == nil || browser == nil || status.isError {
            startNetworking()
        }
    }

    // MARK: Bonjour Listener & Browser

    private func startNetworking() {
        stopNetworking(keepStatus: true)
        guard database != nil else { return }

        do {
            let tcpParams = NWParameters.tcp
            tcpParams.includePeerToPeer = true
            let newListener = try NWListener(using: tcpParams)
            let serviceName = "\(localDeviceName) [\(localPeerID)]"
            newListener.service = NWListener.Service(name: serviceName, type: Self.bonjourServiceType)
            newListener.newConnectionHandler = { [weak self] connection in
                Task { @MainActor [weak self] in
                    self?.handleIncoming(connection)
                }
            }
            newListener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if case .failed(let err) = state {
                        self.status = .failed("局域网监听异常：\(err.localizedDescription)")
                    } else if case .ready = state, !self.status.isBusy {
                        let ts = self.defaults.double(forKey: Self.lastSyncKey)
                        self.status = .idle(ts > 0 ? Date(timeIntervalSince1970: ts) : nil)
                    }
                }
            }
            newListener.start(queue: .main)
            self.listener = newListener

            let browseParams = NWParameters()
            browseParams.includePeerToPeer = true
            let newBrowser = NWBrowser(for: .bonjour(type: Self.bonjourServiceType, domain: nil), using: browseParams)
            newBrowser.browseResultsChangedHandler = { [weak self] results, _ in
                Task { @MainActor [weak self] in
                    self?.updateBrowseResults(results)
                }
            }
            newBrowser.start(queue: .main)
            self.browser = newBrowser

            let monitor = NWPathMonitor()
            monitor.pathUpdateHandler = { [weak self] path in
                let isSatisfied = (path.status == .satisfied)
                Task { @MainActor [weak self] in
                    guard let self, self.isEnabled else { return }
                    let prev = self.lastPathSatisfied
                    self.lastPathSatisfied = isSatisfied
                    if let prev, !prev && isSatisfied && !self.status.isBusy {
                        self.startNetworking()
                    }
                }
            }
            monitor.start(queue: .global(qos: .utility))
            self.pathMonitor = monitor
        } catch {
            status = .failed("无法启动局域网发现：\(error.localizedDescription)")
        }
    }

    private func stopNetworking(keepStatus: Bool = false) {
        realtimeDebounceTask?.cancel()
        realtimeDebounceTask = nil
        pathMonitor?.cancel()
        pathMonitor = nil
        lastPathSatisfied = nil
        listener?.cancel()
        listener = nil
        browser?.cancel()
        browser = nil
        peers.removeAll()
        if !keepStatus {
            status = .unconfigured
        }
    }

    private func updateBrowseResults(_ results: Set<NWBrowser.Result>) {
        var found: [DiscoveredPeer] = []
        let selfSuffix = "[\(localPeerID)]"
        for res in results {
            if case let .service(name, _, _, _) = res.endpoint {
                if name.contains(selfSuffix) { continue }
                let cleanName = name.replacingOccurrences(of: #" \[[0-9a-f]{8}\]$"#, with: "", options: .regularExpression)
                found.append(DiscoveredPeer(id: name, name: cleanName, endpoint: res.endpoint))
            }
        }
        found.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        peers = found
    }

    // MARK: Peer Connection Handshake

    func sync(with peer: DiscoveredPeer) async {
        guard let db = database, !status.isBusy else { return }
        status = .syncing("正在与 \(peer.name) 实时同步…")

        let expectedDigest = Self.passcodeDigest(for: pairingPasscode)
        let myID = localPeerID
        let myName = localDeviceName

        do {
            let mediaDir = try AppPaths.mediaDirectory()
            let outgoingPayload = try await Task.detached(priority: .userInitiated) {
                var snap = try SyncRepository(db).exportSnapshot()
                snap.mediaManifest = (try? SyncRepository.buildMediaManifest(mediaDirectory: mediaDir)) ?? []
                let env = LanSyncEnvelope(
                    senderID: myID,
                    senderName: myName,
                    passcodeDigest: expectedDigest,
                    snapshot: snap
                )
                let encoder = JSONEncoder()
                encoder.dateEncodingStrategy = .secondsSince1970
                return Self.encodeLengthPrefixedFrame(try encoder.encode(env))
            }.value

            let params = NWParameters.tcp
            params.includePeerToPeer = true
            let conn = NWConnection(to: peer.endpoint, using: params)
            defer { conn.cancel() }

            try await Self.waitForReady(conn)
            try await Self.sendAll(conn, data: outgoingPayload)
            let replyData = try await Self.receiveFrame(conn)

            let arrivedMedia = try await Task.detached(priority: .userInitiated) {
                let decoder = JSONDecoder()
                decoder.dateDecodingStrategy = .secondsSince1970
                let reply = try decoder.decode(LanSyncEnvelope.self, from: replyData)
                if expectedDigest != reply.passcodeDigest {
                    throw LanSyncError.passcodeMismatch
                }
                _ = try SyncRepository(db).mergeSnapshot(reply.snapshot)
                var written: [String] = []
                if let blobs = reply.mediaBlobs {
                    for (name, data) in blobs where !name.isEmpty && !name.contains("/") && !name.contains("..") {
                        let dest = mediaDir.appendingPathComponent(name)
                        if (try? data.write(to: dest, options: .atomic)) != nil {
                            written.append(name)
                        }
                    }
                }
                return written
            }.value
            for name in arrivedMedia {
                MediaImageCache.shared.invalidate(filename: name)
            }

            let now = Date.now
            defaults.set(now.timeIntervalSince1970, forKey: Self.lastSyncKey)
            status = .idle(now)
        } catch {
            status = .failed((error as? LanSyncError)?.message ?? "局域网同步失败：\(error.localizedDescription)")
        }
    }

    private func handleIncoming(_ connection: NWConnection) {
        guard let db = database else {
            connection.cancel()
            return
        }
        let expectedDigest = Self.passcodeDigest(for: pairingPasscode)
        let myID = localPeerID
        let myName = localDeviceName
        connection.start(queue: .main)

        Task { @MainActor [weak self] in
            defer { connection.cancel() }
            do {
                let mediaDir = try AppPaths.mediaDirectory()
                let incomingData = try await Self.receiveFrame(connection)
                let (responseFrame, arrivedMedia) = try await Task.detached(priority: .userInitiated) {
                    let decoder = JSONDecoder()
                    decoder.dateDecodingStrategy = .secondsSince1970
                    let incoming = try decoder.decode(LanSyncEnvelope.self, from: incomingData)
                    if expectedDigest != incoming.passcodeDigest {
                        throw LanSyncError.passcodeMismatch
                    }
                    var written: [String] = []
                    if let blobs = incoming.mediaBlobs {
                        for (name, data) in blobs where !name.isEmpty && !name.contains("/") && !name.contains("..") {
                            let dest = mediaDir.appendingPathComponent(name)
                            if (try? data.write(to: dest, options: .atomic)) != nil {
                                written.append(name)
                            }
                        }
                    }
                    var (unified, _) = try SyncRepository(db).mergeSnapshot(incoming.snapshot)
                    let localManifest = (try? SyncRepository.buildMediaManifest(mediaDirectory: mediaDir)) ?? []
                    unified.mediaManifest = localManifest
                    let peerManifest = incoming.snapshot.mediaManifest ?? []
                    let (peerMissing, _) = SyncRepository.diffMediaManifests(local: localManifest, remote: peerManifest)
                    var outgoingBlobs: [String: Data] = [:]
                    var budgetBytes = 16 * 1024 * 1024
                    for item in peerMissing {
                        guard item.byteSize <= Int64(budgetBytes) else { continue }
                        let src = mediaDir.appendingPathComponent(item.filename)
                        if let data = try? Data(contentsOf: src), data.count <= budgetBytes {
                            outgoingBlobs[item.filename] = data
                            budgetBytes -= data.count
                        }
                    }
                    let reply = LanSyncEnvelope(
                        senderID: myID,
                        senderName: myName,
                        passcodeDigest: expectedDigest,
                        snapshot: unified,
                        mediaBlobs: outgoingBlobs.isEmpty ? nil : outgoingBlobs
                    )
                    let encoder = JSONEncoder()
                    encoder.dateEncodingStrategy = .secondsSince1970
                    return (Self.encodeLengthPrefixedFrame(try encoder.encode(reply)), written)
                }.value
                for name in arrivedMedia {
                    MediaImageCache.shared.invalidate(filename: name)
                }

                try await Self.sendAll(connection, data: responseFrame)
                let now = Date.now
                self?.defaults.set(now.timeIntervalSince1970, forKey: Self.lastSyncKey)
                self?.status = .idle(now)
            } catch {
                if let lanErr = error as? LanSyncError {
                    self?.status = .failed(lanErr.message)
                }
            }
        }
    }

    enum LanSyncError: Error {
        case passcodeMismatch
        case connectionClosed
        case invalidFrame
        case timedOut

        var message: String {
            switch self {
            case .passcodeMismatch: "两台设备的局域网配对口令不一致，请保持相同口令或同时留空"
            case .connectionClosed: "对端设备连接已断开"
            case .invalidFrame: "接收到无效的局域网同步数据包"
            case .timedOut: "连接对端设备超时，请确认两台设备处于同一局域网并保持屏幕常亮"
            }
        }
    }

    // MARK: Async NWConnection Primitives

    nonisolated private static func waitForReady(_ conn: NWConnection, timeoutSeconds: TimeInterval = 15) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, any Error>) in
            final class Gate: @unchecked Sendable {
                private let lock = NSLock()
                private var resumed = false
                func claim() -> Bool {
                    lock.lock()
                    defer { lock.unlock() }
                    guard !resumed else { return false }
                    resumed = true
                    return true
                }
            }
            let gate = Gate()
            let queue = DispatchQueue.global(qos: .userInitiated)
            conn.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if gate.claim() { cont.resume() }
                case .failed(let err):
                    if gate.claim() { cont.resume(throwing: err) }
                case .cancelled:
                    if gate.claim() { cont.resume(throwing: LanSyncError.connectionClosed) }
                default:
                    break
                }
            }
            conn.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeoutSeconds) {
                if gate.claim() {
                    conn.cancel()
                    cont.resume(throwing: LanSyncError.timedOut)
                }
            }
        }
    }

    nonisolated private static func sendAll(_ conn: NWConnection, data: Data) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, any Error>) in
            conn.send(content: data, completion: .contentProcessed { error in
                if let error {
                    cont.resume(throwing: error)
                } else {
                    cont.resume()
                }
            })
        }
    }

    nonisolated private static func receiveExact(_ conn: NWConnection, length: Int) async throws -> Data {
        var accumulated = Data()
        accumulated.reserveCapacity(length)
        while accumulated.count < length {
            let remaining = length - accumulated.count
            let chunk: Data = try await withCheckedThrowingContinuation { cont in
                conn.receive(minimumIncompleteLength: 1, maximumLength: min(remaining, 256 * 1024)) { content, _, isComplete, error in
                    if let error {
                        cont.resume(throwing: error)
                    } else if let content, !content.isEmpty {
                        cont.resume(returning: content)
                    } else if isComplete {
                        cont.resume(throwing: LanSyncError.connectionClosed)
                    } else {
                        cont.resume(throwing: LanSyncError.connectionClosed)
                    }
                }
            }
            accumulated.append(chunk)
        }
        return accumulated
    }

    nonisolated private static func receiveFrame(_ conn: NWConnection) async throws -> Data {
        let header = try await receiveExact(conn, length: 4)
        guard let length = decodeFrameLength(from: header) else {
            throw LanSyncError.invalidFrame
        }
        return try await receiveExact(conn, length: length)
    }
}

// MARK: - Pre-Merge Conflict Safety Backup (`v0.18.0`)

enum PreSyncConflictBackup {
    private static let lastBackupKey = "memtree.sync.lastPreMergeBackupTs"
    private static let minInterval: TimeInterval = 15 * 60
    private static let maxArchivedBackups = 8

    /// Archives a local snapshot before merging remote changes (throttled to once per 15 min),
    /// keeping the latest 8 backups under `<AppSupport>/ConflictBackups` so concurrent edits can always be recovered.
    nonisolated static func saveBeforeMerge(repo: SyncRepository, remote: SyncSnapshot, channel: String) {
        guard !remote.records.isEmpty else { return }
        let now = Date().timeIntervalSince1970
        let last = UserDefaults.standard.double(forKey: lastBackupKey)
        guard now - last >= minInterval else { return }
        do {
            let local = try repo.exportSnapshot()
            guard !local.records.isEmpty else { return }
            let appSupport = try AppPaths.applicationSupport()
            let dir = appSupport.appendingPathComponent("ConflictBackups", isDirectory: true)
            let fm = FileManager.default
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)

            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .secondsSince1970
            let data = try encoder.encode(local)
            let stamp = Int(now)
            let fileURL = dir.appendingPathComponent("pre-merge-\(channel)-\(stamp).memtree-snapshot.json")
            try data.write(to: fileURL, options: .atomic)
            UserDefaults.standard.set(now, forKey: lastBackupKey)

            // Prune oldest backups beyond cap
            let existing = ((try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.creationDateKey],
                options: [.skipsHiddenFiles]
            )) ?? []).sorted { a, b in
                let da = (try? a.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
                let db = (try? b.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
                return da > db
            }
            if existing.count > maxArchivedBackups {
                for old in existing.dropFirst(maxArchivedBackups) {
                    try? fm.removeItem(at: old)
                }
            }
        } catch {
            // Best-effort safety backup; never block sync.
        }
    }
}

