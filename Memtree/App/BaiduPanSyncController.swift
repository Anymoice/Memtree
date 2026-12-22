import CryptoKit
import Foundation
import MindAnkiCore
import Observation
import Security

/// Baidu Netdisk (`百度网盘`) serverless bidirectional sync controller built on
/// Baidu Open Platform `xpan` REST API (`pan.baidu.com/rest/2.0/xpan`) and `SyncRepository`
/// Last-Writer-Wins (`SyncSnapshot`) conflict resolution.
@MainActor
@Observable
final class BaiduPanSyncController {
    enum Status: Equatable {
        case unconfigured
        case idle(Date?)
        case authorizing
        case syncing(String)
        case failed(String)

        var label: String {
            switch self {
            case .unconfigured: "未绑定账号"
            case .idle(let date?): "已同步 · \(date.formatted(.relative(presentation: .named)))"
            case .idle(nil): "已就绪"
            case .authorizing: "正在验证授权…"
            case .syncing(let step): step
            case .failed(let msg): msg
            }
        }

        var isBusy: Bool {
            switch self {
            case .authorizing, .syncing: true
            default: false
            }
        }

        var isError: Bool {
            if case .failed = self { return true }
            return false
        }
    }

    struct StoredCredentials: Codable, Sendable {
        var accessToken: String = ""
        var refreshToken: String = ""
        var secretKey: String = ""
        var expiresAt: Date?
    }

    private static let appKeyDefaultsKey = "baidupan.appKey"
    private static let appDirDefaultsKey = "baidupan.appDirName"
    private static let accountNameDefaultsKey = "baidupan.accountName"
    private static let autoSyncDefaultsKey = "baidupan.autoSyncOnLaunch"
    private static let lastSyncDefaultsKey = "baidupan.lastSyncTimestamp"
    private static let remoteFilename = "memtree-sync-v1.json"
    /// Baidu PCS superfile2 block size (4 MB).
    nonisolated private static let chunkSize = 4 * 1024 * 1024

    private let defaults: UserDefaults

    var appKey: String {
        didSet { defaults.set(appKey.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Self.appKeyDefaultsKey) }
    }

    /// Editable SecretKey persisted directly inside secure credentials so switching to Safari never loses input.
    var secretKey: String {
        didSet {
            let trimmed = secretKey.trimmingCharacters(in: .whitespacesAndNewlines)
            if credentials.secretKey != trimmed {
                var updated = credentials
                updated.secretKey = trimmed
                saveCredentials(updated)
            }
        }
    }

    /// Directory name under `/apps/<appDirName>/` matching the user's Baidu Open Platform app name.
    var appDirName: String {
        didSet { defaults.set(appDirName, forKey: Self.appDirDefaultsKey) }
    }

    var autoSyncOnLaunch: Bool {
        didSet { defaults.set(autoSyncOnLaunch, forKey: Self.autoSyncDefaultsKey) }
    }

    private(set) var accountName: String {
        didSet { defaults.set(accountName, forKey: Self.accountNameDefaultsKey) }
    }

    private(set) var status: Status = .unconfigured
    private(set) var credentials: StoredCredentials
    private var database: AppDatabase?

    var sanitizedAppDirName: String {
        let trimmed = appDirName
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/\\"))
        return trimmed.isEmpty ? "Memtree" : trimmed
    }

    var remoteFilePath: String {
        "/apps/\(sanitizedAppDirName)/\(Self.remoteFilename)"
    }

    var isConnected: Bool {
        !credentials.accessToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let loadedCreds = Self.loadCredentials()
        self.credentials = loadedCreds
        self.appKey = defaults.string(forKey: Self.appKeyDefaultsKey) ?? ""
        self.secretKey = loadedCreds.secretKey
        self.appDirName = defaults.string(forKey: Self.appDirDefaultsKey) ?? "Memtree"
        self.accountName = defaults.string(forKey: Self.accountNameDefaultsKey) ?? ""
        self.autoSyncOnLaunch = defaults.bool(forKey: Self.autoSyncDefaultsKey)

        let lastTs = defaults.double(forKey: Self.lastSyncDefaultsKey)
        let lastDate = lastTs > 0 ? Date(timeIntervalSince1970: lastTs) : nil
        self.status = !loadedCreds.accessToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? .idle(lastDate)
            : .unconfigured
    }

    func start(database: AppDatabase) {
        self.database = database
        if isConnected && autoSyncOnLaunch {
            Task { await syncNow() }
        }
    }

    // MARK: - OAuth 2.0 URL Generation & Credential Exchange

    /// Generates the official Baidu OAuth 2.0 `oob` authorization URL:
    /// - Uses `response_type=code` when `secretKey` is provided (enables 10-year `refresh_token` auto-renewal).
    /// - Uses `response_type=token` (Implicit Grant, serverless) when `secretKey` is omitted.
    func authorizationURL(secretKey overrideSecret: String? = nil) -> URL? {
        let cleanKey = appKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanKey.isEmpty else { return nil }
        let effectiveSecret = (overrideSecret ?? secretKey).trimmingCharacters(in: .whitespacesAndNewlines)
        var comps = URLComponents(string: "https://openapi.baidu.com/oauth/2.0/authorize")
        comps?.queryItems = [
            URLQueryItem(name: "response_type", value: effectiveSecret.isEmpty ? "token" : "code"),
            URLQueryItem(name: "client_id", value: cleanKey),
            URLQueryItem(name: "redirect_uri", value: "oob"),
            URLQueryItem(name: "scope", value: "basic,netdisk"),
            URLQueryItem(name: "display", value: "page"),
            URLQueryItem(name: "force_login", value: "1"),
        ]
        return comps?.url
    }

    /// Accepts:
    /// 1. Full `oob` redirect URL (or surrounding copied page text) containing `#access_token=...` or `?code=...`
    /// 2. One-time authorization `code` (when `secretKey` is supplied)
    /// 3. Raw `access_token` (e.g. `121.xxxx...`)
    func connect(pastedInput: String, secretKey overrideSecret: String? = nil) async {
        let raw = pastedInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanSecret = (overrideSecret ?? secretKey).trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanSecret.isEmpty && secretKey != cleanSecret {
            secretKey = cleanSecret
        }
        guard !raw.isEmpty else {
            status = .failed("请输入授权码、回调链接或 Access Token")
            return
        }

        status = .authorizing
        do {
            let parsed = Self.parseInput(raw)
            if let token = parsed.accessToken {
                var next = StoredCredentials(
                    accessToken: token,
                    refreshToken: parsed.refreshToken ?? "",
                    secretKey: cleanSecret,
                    expiresAt: parsed.expiresIn.map { Date().addingTimeInterval(TimeInterval($0)) }
                )
                let user = try await Self.fetchUserInfo(accessToken: next.accessToken)
                if next.secretKey.isEmpty { next.secretKey = credentials.secretKey }
                saveCredentials(next)
                accountName = user
                status = .idle(lastSyncDate)
            } else if let code = parsed.code {
                let cleanAppKey = appKey.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cleanAppKey.isEmpty, !cleanSecret.isEmpty else {
                    status = .failed("使用授权码 (Code) 换取令牌需同时填写 AppKey 与 SecretKey；若不填 SecretKey，请清空 SecretKey 后重新打开授权页复制回调链接。")
                    return
                }
                let exchanged = try await Self.exchangeAuthorizationCode(
                    code: code,
                    appKey: cleanAppKey,
                    secretKey: cleanSecret
                )
                let user = try await Self.fetchUserInfo(accessToken: exchanged.accessToken)
                saveCredentials(exchanged)
                accountName = user
                status = .idle(lastSyncDate)
            } else {
                let candidate = Self.extractBareCredentialToken(from: raw)
                let cleanAppKey = appKey.trimmingCharacters(in: .whitespacesAndNewlines)
                if !candidate.contains(".") && !cleanAppKey.isEmpty && !cleanSecret.isEmpty {
                    let exchanged = try await Self.exchangeAuthorizationCode(
                        code: candidate,
                        appKey: cleanAppKey,
                        secretKey: cleanSecret
                    )
                    let user = try await Self.fetchUserInfo(accessToken: exchanged.accessToken)
                    saveCredentials(exchanged)
                    accountName = user
                    status = .idle(lastSyncDate)
                } else {
                    let user = try await Self.fetchUserInfo(accessToken: candidate)
                    let next = StoredCredentials(
                        accessToken: candidate,
                        refreshToken: "",
                        secretKey: cleanSecret,
                        expiresAt: nil
                    )
                    saveCredentials(next)
                    accountName = user
                    status = .idle(lastSyncDate)
                }
            }
        } catch {
            status = .failed(Self.describe(error))
        }
    }

    func disconnect() {
        let keptSecret = credentials.secretKey
        credentials = StoredCredentials(secretKey: keptSecret)
        saveCredentials(credentials)
        accountName = ""
        defaults.removeObject(forKey: Self.lastSyncDefaultsKey)
        status = .unconfigured
    }

    // MARK: - Sync Operations

    /// Full bidirectional LWW merge sync:
    /// 1. Refreshes OAuth token if needed
    /// 2. Downloads remote `/apps/<dir>/memtree-sync-v1.json` (if present)
    /// 3. Merges remote & local records/tombstones via `SyncRepository.mergeSnapshot`
    /// 4. Uploads unified snapshot atomically (`rtype=3`) back to Baidu Netdisk.
    func syncNow() async {
        guard let database else {
            status = .failed("本地数据库尚未就绪")
            return
        }
        guard isConnected else {
            status = .failed("请先绑定百度网盘授权")
            return
        }
        do {
            let token = try await validAccessToken()
            let targetPath = remoteFilePath
            let dirPath = "/apps/\(sanitizedAppDirName)"

            status = .syncing("正在检查网盘远端数据…")
            let remoteSnapshot = try await Self.downloadRemoteSnapshotIfPresent(
                accessToken: token,
                dirPath: dirPath,
                filename: Self.remoteFilename
            )

            status = .syncing("正在合并双端变更…")
            let merged = try await Task.detached(priority: .userInitiated) {
                let (unified, _) = try SyncRepository(database).mergeSnapshot(remoteSnapshot)
                let encoder = JSONEncoder()
                return try encoder.encode(unified)
            }.value

            status = .syncing("正在上传同步快照至百度网盘…")
            try await Self.uploadFile(
                data: merged,
                remotePath: targetPath,
                accessToken: token
            )

            recordSyncSuccess()
        } catch {
            status = .failed(Self.describe(error))
        }
    }

    /// Downloads remote snapshot from Baidu Netdisk and merges into local DB without uploading.
    func pullAndMergeOnly() async {
        guard let database, isConnected else { return }
        do {
            let token = try await validAccessToken()
            let dirPath = "/apps/\(sanitizedAppDirName)"
            status = .syncing("正在从百度网盘下载快照…")
            guard let remoteSnapshot = try await Self.downloadRemoteSnapshotIfPresent(
                accessToken: token,
                dirPath: dirPath,
                filename: Self.remoteFilename
            ) else {
                status = .failed("网盘目录 \(dirPath) 下尚无同步文件，请先执行一次双向同步或上传。")
                return
            }
            status = .syncing("正在合并到本地数据库…")
            _ = try await Task.detached(priority: .userInitiated) {
                try SyncRepository(database).mergeSnapshot(remoteSnapshot)
            }.value
            recordSyncSuccess()
        } catch {
            status = .failed(Self.describe(error))
        }
    }

    /// Exports local DB snapshot and uploads directly to Baidu Netdisk.
    func pushLocalOnly() async {
        guard let database, isConnected else { return }
        do {
            let token = try await validAccessToken()
            let targetPath = remoteFilePath
            status = .syncing("正在打包本地知识库快照…")
            let payload = try await Task.detached(priority: .userInitiated) {
                let snapshot = try SyncRepository(database).exportSnapshot()
                return try JSONEncoder().encode(snapshot)
            }.value
            status = .syncing("正在上传至百度网盘…")
            try await Self.uploadFile(data: payload, remotePath: targetPath, accessToken: token)
            recordSyncSuccess()
        } catch {
            status = .failed(Self.describe(error))
        }
    }

    private var lastSyncDate: Date? {
        let ts = defaults.double(forKey: Self.lastSyncDefaultsKey)
        return ts > 0 ? Date(timeIntervalSince1970: ts) : nil
    }

    private func recordSyncSuccess() {
        let now = Date()
        defaults.set(now.timeIntervalSince1970, forKey: Self.lastSyncDefaultsKey)
        status = .idle(now)
    }

    private func validAccessToken() async throws -> String {
        if let exp = credentials.expiresAt,
           exp.timeIntervalSinceNow < 300,
           !credentials.refreshToken.isEmpty,
           !credentials.secretKey.isEmpty,
           !appKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            status = .syncing("正在自动续期访问令牌…")
            let refreshed = try await Self.refreshAccessToken(
                refreshToken: credentials.refreshToken,
                appKey: appKey.trimmingCharacters(in: .whitespacesAndNewlines),
                secretKey: credentials.secretKey
            )
            saveCredentials(refreshed)
            return refreshed.accessToken
        }
        return credentials.accessToken
    }

    // MARK: - Input Parser

    nonisolated static func parseInput(_ input: String) -> (accessToken: String?, refreshToken: String?, expiresIn: Int?, code: String?) {
        let trimmedInput = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedInput.isEmpty else { return (nil, nil, nil, nil) }

        // 1. JSON payload paste (e.g. {"access_token":"...", "refresh_token":"...", "expires_in":2592000})
        if trimmedInput.hasPrefix("{"),
           let data = trimmedInput.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(TokenResponse.self, from: data),
           let token = decoded.access_token, !token.isEmpty {
            return (token, decoded.refresh_token, decoded.expires_in, nil)
        }

        // 2. Direct URL or URL embedded inside copied multi-line web page text
        let candidateURLString: String? = {
            if let u = URL(string: trimmedInput), u.scheme != nil {
                return trimmedInput
            }
            if let range = trimmedInput.range(of: #"https?://[^\s"'<>]+"#, options: .regularExpression) {
                return String(trimmedInput[range])
            }
            return nil
        }()

        if let urlStr = candidateURLString, let url = URL(string: urlStr), url.scheme != nil {
            var pairs: [String: String] = [:]
            if let qItems = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems {
                for item in qItems {
                    if let v = item.value { pairs[item.name] = v }
                }
            }
            if let fragment = url.fragment {
                var fragComps = URLComponents()
                fragComps.query = fragment
                for item in fragComps.queryItems ?? [] {
                    if let v = item.value { pairs[item.name] = v }
                }
            }
            if let token = pairs["access_token"], !token.isEmpty {
                return (token, pairs["refresh_token"], pairs["expires_in"].flatMap(Int.init), nil)
            }
            if let code = pairs["code"], !code.isEmpty {
                return (nil, nil, nil, code)
            }
        }

        // 3. Pasted query / fragment snippets like "access_token=121.xxx&expires_in=2592000" or "code=abcd1234"
        for line in trimmedInput.components(separatedBy: .newlines) {
            let cleanLine = line.trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "#?&"))
            if cleanLine.contains("access_token=") || cleanLine.hasPrefix("code=") || cleanLine.contains("&code=") {
                let queryPart: String
                if let idx = cleanLine.range(of: "access_token=")?.lowerBound {
                    queryPart = String(cleanLine[idx...])
                } else if let idx = cleanLine.range(of: "code=")?.lowerBound {
                    queryPart = String(cleanLine[idx...])
                } else {
                    queryPart = cleanLine
                }
                var comps = URLComponents()
                comps.query = queryPart
                var pairs: [String: String] = [:]
                for item in comps.queryItems ?? [] {
                    if let v = item.value { pairs[item.name] = v }
                }
                if let token = pairs["access_token"], !token.isEmpty {
                    return (token, pairs["refresh_token"], pairs["expires_in"].flatMap(Int.init), nil)
                }
                if let code = pairs["code"], !code.isEmpty {
                    return (nil, nil, nil, code)
                }
            }
        }

        return (nil, nil, nil, nil)
    }

    /// Extracts a clean token or authorization code from multi-line or labeled copied text
    /// (e.g. `"授权码：\n 8f29a4b1..."`).
    nonisolated static func extractBareCredentialToken(from raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // Prefer the longest ASCII token-like run (`[A-Za-z0-9._-]+`) of length >= 12
        var matches: [String] = []
        var searchRange = trimmed.startIndex..<trimmed.endIndex
        while let r = trimmed.range(of: #"[A-Za-z0-9._\-]{12,}"#, options: .regularExpression, range: searchRange) {
            matches.append(String(trimmed[r]))
            searchRange = r.upperBound..<trimmed.endIndex
        }
        if let best = matches.max(by: { $0.count < $1.count }) {
            return best
        }
        return trimmed.components(separatedBy: .whitespacesAndNewlines).joined()
    }

    // MARK: - Baidu OpenAPI & xpan Networking

    enum PanError: LocalizedError {
        case apiError(Int, String)
        case invalidResponse(String)

        var errorDescription: String? {
            switch self {
            case let .apiError(code, msg):
                switch code {
                case -6, 110, 111: "百度网盘授权已失效或过期（错误码 \(code)），请重新授权。"
                case 31066, -9: "网盘远端文件不存在。"
                case 31064, -7: "无权写入该目录：请确认「网盘应用目录名」与百度网盘开放平台所建应用名称一致（错误码 \(code)）。"
                default: "百度网盘接口返回错误（\(code)）：\(msg)"
                }
            case .invalidResponse(let detail):
                "百度网盘响应异常：\(detail)"
            }
        }
    }

    private struct TokenResponse: Decodable {
        var access_token: String?
        var refresh_token: String?
        var expires_in: Int?
        var error: String?
        var error_description: String?
    }

    nonisolated private static func exchangeAuthorizationCode(code: String, appKey: String, secretKey: String) async throws -> StoredCredentials {
        var comps = URLComponents(string: "https://openapi.baidu.com/oauth/2.0/token")!
        comps.queryItems = [
            URLQueryItem(name: "grant_type", value: "authorization_code"),
            URLQueryItem(name: "code", value: code),
            URLQueryItem(name: "client_id", value: appKey),
            URLQueryItem(name: "client_secret", value: secretKey),
            URLQueryItem(name: "redirect_uri", value: "oob"),
        ]
        let (data, _) = try await URLSession.shared.data(from: comps.url!)
        let decoded = try JSONDecoder().decode(TokenResponse.self, from: data)
        if let err = decoded.error {
            throw PanError.invalidResponse(decoded.error_description ?? err)
        }
        guard let token = decoded.access_token, !token.isEmpty else {
            throw PanError.invalidResponse("未能获取 access_token")
        }
        return StoredCredentials(
            accessToken: token,
            refreshToken: decoded.refresh_token ?? "",
            secretKey: secretKey,
            expiresAt: decoded.expires_in.map { Date().addingTimeInterval(TimeInterval($0)) }
        )
    }

    nonisolated private static func refreshAccessToken(refreshToken: String, appKey: String, secretKey: String) async throws -> StoredCredentials {
        var comps = URLComponents(string: "https://openapi.baidu.com/oauth/2.0/token")!
        comps.queryItems = [
            URLQueryItem(name: "grant_type", value: "refresh_token"),
            URLQueryItem(name: "refresh_token", value: refreshToken),
            URLQueryItem(name: "client_id", value: appKey),
            URLQueryItem(name: "client_secret", value: secretKey),
        ]
        let (data, _) = try await URLSession.shared.data(from: comps.url!)
        let decoded = try JSONDecoder().decode(TokenResponse.self, from: data)
        if let err = decoded.error {
            throw PanError.invalidResponse(decoded.error_description ?? err)
        }
        guard let token = decoded.access_token, !token.isEmpty else {
            throw PanError.invalidResponse("刷新令牌失败")
        }
        return StoredCredentials(
            accessToken: token,
            refreshToken: decoded.refresh_token ?? refreshToken,
            secretKey: secretKey,
            expiresAt: decoded.expires_in.map { Date().addingTimeInterval(TimeInterval($0)) }
        )
    }

    private struct UserInfoResponse: Decodable {
        var errno: Int
        var errmsg: String?
        var baidu_name: String?
        var netdisk_name: String?
    }

    nonisolated private static func fetchUserInfo(accessToken: String) async throws -> String {
        var comps = URLComponents(string: "https://pan.baidu.com/rest/2.0/xpan/nas")!
        comps.queryItems = [
            URLQueryItem(name: "method", value: "uinfo"),
            URLQueryItem(name: "access_token", value: accessToken),
        ]
        let (data, _) = try await URLSession.shared.data(from: comps.url!)
        let info = try JSONDecoder().decode(UserInfoResponse.self, from: data)
        guard info.errno == 0 else {
            throw PanError.apiError(info.errno, info.errmsg ?? "获取网盘用户信息失败")
        }
        let display = (info.netdisk_name?.isEmpty == false ? info.netdisk_name : info.baidu_name) ?? "百度网盘用户"
        return display
    }

    private struct FileListResponse: Decodable {
        struct Item: Decodable {
            var fs_id: UInt64
            var server_filename: String
            var isdir: Int
        }
        var errno: Int
        var errmsg: String?
        var list: [Item]?
    }

    private struct FileMetasResponse: Decodable {
        struct Meta: Decodable {
            var fs_id: UInt64
            var dlink: String?
        }
        var errno: Int
        var errmsg: String?
        var list: [Meta]?
    }

    nonisolated private static func downloadRemoteSnapshotIfPresent(
        accessToken: String,
        dirPath: String,
        filename: String
    ) async throws -> SyncSnapshot? {
        var listComps = URLComponents(string: "https://pan.baidu.com/rest/2.0/xpan/file")!
        listComps.queryItems = [
            URLQueryItem(name: "method", value: "list"),
            URLQueryItem(name: "dir", value: dirPath),
            URLQueryItem(name: "access_token", value: accessToken),
        ]
        let (listData, _) = try await URLSession.shared.data(from: listComps.url!)
        let listResp = try JSONDecoder().decode(FileListResponse.self, from: listData)
        // -9 or 31066 means `/apps/<dir>` hasn't been created yet (first upload creates it automatically)
        if listResp.errno == -9 || listResp.errno == 31066 {
            return nil
        }
        guard listResp.errno == 0 else {
            throw PanError.apiError(listResp.errno, listResp.errmsg ?? "读取网盘目录失败")
        }
        guard let item = listResp.list?.first(where: { $0.isdir == 0 && $0.server_filename == filename }) else {
            return nil
        }

        // Resolve download dlink via filemetas
        var metaComps = URLComponents(string: "https://pan.baidu.com/rest/2.0/xpan/multimedia")!
        metaComps.queryItems = [
            URLQueryItem(name: "method", value: "filemetas"),
            URLQueryItem(name: "fsids", value: "[\(item.fs_id)]"),
            URLQueryItem(name: "dlink", value: "1"),
            URLQueryItem(name: "access_token", value: accessToken),
        ]
        let (metaData, _) = try await URLSession.shared.data(from: metaComps.url!)
        let metaResp = try JSONDecoder().decode(FileMetasResponse.self, from: metaData)
        guard metaResp.errno == 0, let dlink = metaResp.list?.first?.dlink else {
            throw PanError.apiError(metaResp.errno, metaResp.errmsg ?? "无法获取网盘下载链接")
        }

        let sep = dlink.contains("?") ? "&" : "?"
        guard let downloadURL = URL(string: "\(dlink)\(sep)access_token=\(accessToken.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? accessToken)") else {
            throw PanError.invalidResponse("下载链接格式错误")
        }

        // Baidu PCS requires `User-Agent: pan.baidu.com` when fetching `dlink`
        var req = URLRequest(url: downloadURL)
        req.setValue("pan.baidu.com", forHTTPHeaderField: "User-Agent")
        let (fileData, response) = try await URLSession.shared.data(for: req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw PanError.invalidResponse("下载网盘同步文件失败（HTTP \(http.statusCode)）")
        }
        return try JSONDecoder().decode(SyncSnapshot.self, from: fileData)
    }

    private struct PrecreateResponse: Decodable {
        var errno: Int
        var errmsg: String?
        var uploadid: String?
        var return_type: Int?
        var block_list: [Int]?
    }

    private struct SuperfileUploadResponse: Decodable {
        var md5: String?
        var error_code: Int?
        var error_msg: String?
    }

    private struct CreateFileResponse: Decodable {
        var errno: Int
        var errmsg: String?
        var path: String?
    }

    nonisolated private static func uploadFile(
        data: Data,
        remotePath: String,
        accessToken: String
    ) async throws {
        // 1. Slice payload into 4 MB chunks & compute MD5 list
        var chunks: [Data] = []
        if data.isEmpty {
            chunks = [Data()]
        } else {
            var offset = 0
            while offset < data.count {
                let end = min(offset + chunkSize, data.count)
                chunks.append(data.subdata(in: offset..<end))
                offset = end
            }
        }
        let md5List = chunks.map { chunk in
            Insecure.MD5.hash(data: chunk).map { String(format: "%02x", $0) }.joined()
        }
        let blockListJSON = String(data: try JSONEncoder().encode(md5List), encoding: .utf8) ?? "[]"

        // 2. Precreate (`rtype=3` overwrites previous snapshot cleanly)
        var preComps = URLComponents(string: "https://pan.baidu.com/rest/2.0/xpan/file")!
        preComps.queryItems = [
            URLQueryItem(name: "method", value: "precreate"),
            URLQueryItem(name: "access_token", value: accessToken),
        ]
        var preReq = URLRequest(url: preComps.url!)
        preReq.httpMethod = "POST"
        preReq.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        preReq.httpBody = formURLEncoded([
            ("path", remotePath),
            ("size", "\(data.count)"),
            ("isdir", "0"),
            ("autoinit", "1"),
            ("rtype", "3"),
            ("block_list", blockListJSON),
        ])
        let (preData, _) = try await URLSession.shared.data(for: preReq)
        let preResp = try JSONDecoder().decode(PrecreateResponse.self, from: preData)
        guard preResp.errno == 0 else {
            throw PanError.apiError(preResp.errno, preResp.errmsg ?? "预创建文件失败")
        }
        // return_type == 2 means rapid upload succeeded instantaneously on Baidu's side
        if preResp.return_type == 2 {
            return
        }
        let uploadID = preResp.uploadid ?? ""
        let blocksToUpload = preResp.block_list.flatMap { $0.isEmpty ? nil : $0 } ?? Array(0..<chunks.count)

        // 3. Upload each 4 MB chunk via `d.pcs.baidu.com/rest/2.0/pcs/superfile2`
        for seq in blocksToUpload where seq >= 0 && seq < chunks.count {
            var upComps = URLComponents(string: "https://d.pcs.baidu.com/rest/2.0/pcs/superfile2")!
            upComps.queryItems = [
                URLQueryItem(name: "method", value: "upload"),
                URLQueryItem(name: "access_token", value: accessToken),
                URLQueryItem(name: "type", value: "tmpfile"),
                URLQueryItem(name: "path", value: remotePath),
                URLQueryItem(name: "uploadid", value: uploadID),
                URLQueryItem(name: "partseq", value: "\(seq)"),
            ]
            let boundary = "MemtreeBoundary-\(UUID().uuidString)"
            var upReq = URLRequest(url: upComps.url!)
            upReq.httpMethod = "POST"
            upReq.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

            var body = Data()
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"file\"; filename=\"part\(seq)\"\r\n".data(using: .utf8)!)
            body.append("Content-Type: application/octet-stream\r\n\r\n".data(using: .utf8)!)
            body.append(chunks[seq])
            body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)
            upReq.httpBody = body

            let (upData, _) = try await URLSession.shared.data(for: upReq)
            let upResp = try JSONDecoder().decode(SuperfileUploadResponse.self, from: upData)
            if let errCode = upResp.error_code, errCode != 0 {
                throw PanError.apiError(errCode, upResp.error_msg ?? "分片上传失败")
            }
        }

        // 4. Finalize file via `method=create` (`rtype=3` atomic replace)
        var createComps = URLComponents(string: "https://pan.baidu.com/rest/2.0/xpan/file")!
        createComps.queryItems = [
            URLQueryItem(name: "method", value: "create"),
            URLQueryItem(name: "access_token", value: accessToken),
        ]
        var createReq = URLRequest(url: createComps.url!)
        createReq.httpMethod = "POST"
        createReq.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        createReq.httpBody = formURLEncoded([
            ("path", remotePath),
            ("size", "\(data.count)"),
            ("isdir", "0"),
            ("rtype", "3"),
            ("uploadid", uploadID),
            ("block_list", blockListJSON),
        ])
        let (createData, _) = try await URLSession.shared.data(for: createReq)
        let createResp = try JSONDecoder().decode(CreateFileResponse.self, from: createData)
        guard createResp.errno == 0 else {
            throw PanError.apiError(createResp.errno, createResp.errmsg ?? "合并创建网盘文件失败")
        }
    }

    nonisolated private static func formURLEncoded(_ pairs: [(String, String)]) -> Data? {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let parts: [String] = pairs.map { k, v -> String in
            let ek = k.addingPercentEncoding(withAllowedCharacters: allowed) ?? k
            let ev = v.addingPercentEncoding(withAllowedCharacters: allowed) ?? v
            return "\(ek)=\(ev)"
        }
        return Data(parts.joined(separator: "&").utf8)
    }

    nonisolated private static func describe(_ error: any Error) -> String {
        if let localized = (error as? any LocalizedError)?.errorDescription { return localized }
        return error.localizedDescription
    }

    // MARK: - Secure Keychain + Sandbox Fallback Persistence

    private static let keychainService = "com.anymoice.memtree.baidupan"
    private static let keychainAccount = "oauth_credentials"

    private static var fallbackFileURL: URL {
        let dir = (try? AppPaths.databaseDirectory()) ?? FileManager.default.temporaryDirectory
        return dir.appendingPathComponent("BaiduSync", isDirectory: true).appendingPathComponent("oauth.json")
    }

    private func saveCredentials(_ creds: StoredCredentials) {
        self.credentials = creds
        guard let data = try? JSONEncoder().encode(creds) else { return }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.keychainService,
            kSecAttrAccount as String: Self.keychainAccount,
        ]
        SecItemDelete(query as CFDictionary)
        var addQuery = query
        addQuery[kSecValueData as String] = data
        let status = SecItemAdd(addQuery as CFDictionary, nil)

        // Fallback to restricted-permission sandbox file on unsigned/ad-hoc builds where Keychain lacks entitlements
        if status != errSecSuccess {
            let url = Self.fallbackFileURL
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: [.atomic, .completeFileProtection])
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } else {
            try? FileManager.default.removeItem(at: Self.fallbackFileURL)
        }
    }

    private static func loadCredentials() -> StoredCredentials {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        if SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
           let data = item as? Data,
           let decoded = try? JSONDecoder().decode(StoredCredentials.self, from: data) {
            return decoded
        }
        if let data = try? Data(contentsOf: fallbackFileURL),
           let decoded = try? JSONDecoder().decode(StoredCredentials.self, from: data) {
            return decoded
        }
        return StoredCredentials()
    }

    private static func clearCredentials() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
        ]
        SecItemDelete(query as CFDictionary)
        try? FileManager.default.removeItem(at: fallbackFileURL)
    }
}
