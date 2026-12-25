import Foundation
import Observation
import Security
#if os(macOS)
import AppKit
#endif

/// Dotted numeric version (`1.2.3`, optional `v` prefix and `-beta.1` pre-release suffix).
struct AppVersion: Comparable, Hashable, CustomStringConvertible, Sendable {
    var components: [Int]
    var preRelease: String?

    init?(_ string: String) {
        var s = string.trimmingCharacters(in: .whitespacesAndNewlines)
        // Strip leading tag path prefix if parsed from an Atom/HTML tag URL (`.../releases/tag/v0.7.0`)
        if let slash = s.lastIndex(of: "/") {
            s = String(s[s.index(after: slash)...])
        }
        if s.hasPrefix("v") || s.hasPrefix("V") { s.removeFirst() }
        let parts = s.split(separator: "-", maxSplits: 1)
        guard let core = parts.first, !core.isEmpty else { return nil }
        let numbers = core.split(separator: ".").map { Int($0) }
        guard !numbers.isEmpty, numbers.allSatisfy({ $0 != nil }) else { return nil }
        components = numbers.compactMap { $0 }
        preRelease = parts.count > 1 ? String(parts[1]) : nil
    }

    var description: String {
        components.map(String.init).joined(separator: ".") + (preRelease.map { "-\($0)" } ?? "")
    }

    static func < (lhs: AppVersion, rhs: AppVersion) -> Bool {
        let count = max(lhs.components.count, rhs.components.count)
        for i in 0..<count {
            let l = i < lhs.components.count ? lhs.components[i] : 0
            let r = i < rhs.components.count ? rhs.components[i] : 0
            if l != r { return l < r }
        }
        // 1.0.0-beta < 1.0.0
        switch (lhs.preRelease, rhs.preRelease) {
        case (nil, nil), (nil, _?): return false
        case (_?, nil): return true
        case let (l?, r?): return l.compare(r, options: .numeric) == .orderedAscending
        }
    }

    static func == (lhs: AppVersion, rhs: AppVersion) -> Bool { !(lhs < rhs) && !(rhs < lhs) }

    func hash(into hasher: inout Hasher) {
        var trimmed = components
        while trimmed.last == 0 { trimmed.removeLast() }
        hasher.combine(trimmed)
        hasher.combine(preRelease)
    }
}

/// A GitHub release as seen by the updater.
/// Stores both `browser_download_url` (for public web downloads) and `apiAssetURL`
/// (`https://api.github.com/repos/.../releases/assets/{id}` with `Accept: application/octet-stream`,
/// required by GitHub whenever downloading release assets from a private repository).
struct ReleaseInfo: Equatable, Sendable {
    var version: AppVersion
    var tagName: String
    var title: String
    var notes: String
    var pageURL: URL
    var publishedAt: Date?
    var macArchiveURL: URL?
    var macArchiveAPIURL: URL?
    var macArchiveBytes: Int64?
    var macDiskImageURL: URL?
    var macDiskImageAPIURL: URL?
    var macDiskImageBytes: Int64?
    var iosPackageURL: URL?
    var iosPackageAPIURL: URL?
    var iosPackageBytes: Int64?

    init(
        version: AppVersion,
        tagName: String? = nil,
        title: String,
        notes: String,
        pageURL: URL,
        publishedAt: Date? = nil,
        macArchiveURL: URL? = nil,
        macArchiveAPIURL: URL? = nil,
        macArchiveBytes: Int64? = nil,
        macDiskImageURL: URL? = nil,
        macDiskImageAPIURL: URL? = nil,
        macDiskImageBytes: Int64? = nil,
        iosPackageURL: URL? = nil,
        iosPackageAPIURL: URL? = nil,
        iosPackageBytes: Int64? = nil
    ) {
        self.version = version
        self.tagName = tagName ?? "v\(version.description)"
        self.title = title
        self.notes = notes
        self.pageURL = pageURL
        self.publishedAt = publishedAt
        self.macArchiveURL = macArchiveURL
        self.macArchiveAPIURL = macArchiveAPIURL
        self.macArchiveBytes = macArchiveBytes
        self.macDiskImageURL = macDiskImageURL
        self.macDiskImageAPIURL = macDiskImageAPIURL
        self.macDiskImageBytes = macDiskImageBytes
        self.iosPackageURL = iosPackageURL
        self.iosPackageAPIURL = iosPackageAPIURL
        self.iosPackageBytes = iosPackageBytes
    }

    var hasMacArchive: Bool { macArchiveURL != nil || macArchiveAPIURL != nil }
    var hasMacDiskImage: Bool { macDiskImageURL != nil || macDiskImageAPIURL != nil }
    var hasIOSPackage: Bool { iosPackageURL != nil || iosPackageAPIURL != nil }

    var platformPackageSizeText: String? {
        #if os(macOS)
        let bytes = macDiskImageBytes ?? macArchiveBytes
        #else
        let bytes = iosPackageBytes
        #endif
        guard let bytes, bytes > 0 else { return nil }
        return String(format: "%.2f MB", Double(bytes) / 1_048_576.0)
    }

    fileprivate struct Payload: Decodable {
        struct Asset: Decodable {
            var name: String
            var url: URL?
            var browser_download_url: URL
            var size: Int64?
        }
        var tag_name: String
        var name: String?
        var body: String?
        var html_url: URL
        var published_at: Date?
        var draft: Bool?
        var prerelease: Bool?
        var assets: [Asset]
    }

    private static func makeRelease(from payload: Payload) throws -> ReleaseInfo {
        guard let version = AppVersion(payload.tag_name) else {
            throw UpdateError.unparsableVersion(payload.tag_name)
        }
        func match(_ suffix: String) -> Payload.Asset? {
            payload.assets.first { $0.name.lowercased().hasSuffix(suffix.lowercased()) }
        }
        let macZip = match("-macOS.zip")
        let macDmg = match(".dmg")
        let iosIpa = match(".ipa")
        return ReleaseInfo(
            version: version,
            tagName: payload.tag_name,
            title: payload.name?.isEmpty == false ? payload.name! : payload.tag_name,
            notes: payload.body ?? "",
            pageURL: payload.html_url,
            publishedAt: payload.published_at,
            macArchiveURL: macZip?.browser_download_url,
            macArchiveAPIURL: macZip?.url,
            macArchiveBytes: macZip?.size,
            macDiskImageURL: macDmg?.browser_download_url,
            macDiskImageAPIURL: macDmg?.url,
            macDiskImageBytes: macDmg?.size,
            iosPackageURL: iosIpa?.browser_download_url,
            iosPackageAPIURL: iosIpa?.url,
            iosPackageBytes: iosIpa?.size
        )
    }

    private static var jsonDecoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    /// Decodes `GET /repos/{owner}/{repo}/releases/latest`.
    static func decode(_ data: Data) throws -> ReleaseInfo {
        let payload = try jsonDecoder.decode(Payload.self, from: data)
        return try makeRelease(from: payload)
    }

    /// Decodes `GET /repos/{owner}/{repo}/releases?per_page=10`, returning the highest non-draft version.
    static func decodeList(_ data: Data) throws -> ReleaseInfo {
        let list = try jsonDecoder.decode([Payload].self, from: data)
        let candidates = list
            .filter { $0.draft != true }
            .compactMap { try? makeRelease(from: $0) }
            .sorted { $0.version > $1.version }
        guard let best = candidates.first else {
            throw UpdateError.noPublishedRelease
        }
        return best
    }

    /// Parses GitHub's public `releases.atom` feed as a rate-limit-immune fallback when
    /// `api.github.com` returns HTTP 403 rate-limit on shared public networks.
    static func decodeAtomFeed(_ data: Data, repository: String = UpdateChecker.repository) throws -> ReleaseInfo {
        guard let xml = String(data: data, encoding: .utf8) else {
            throw UpdateError.noPublishedRelease
        }
        // Match `<entry>` blocks containing `/releases/tag/<TAG>`
        let pattern = #"/releases/tag/([^"<\s?]+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            throw UpdateError.noPublishedRelease
        }
        let nsRange = NSRange(xml.startIndex..<xml.endIndex, in: xml)
        let matches = regex.matches(in: xml, range: nsRange)
        var best: (version: AppVersion, tag: String)?
        for m in matches {
            guard m.numberOfRanges > 1,
                  let r = Range(m.range(at: 1), in: xml) else { continue }
            let rawTag = String(xml[r]).removingPercentEncoding ?? String(xml[r])
            guard let v = AppVersion(rawTag) else { continue }
            if best == nil || v > best!.version {
                best = (v, rawTag)
            }
        }
        guard let found = best else {
            throw UpdateError.noPublishedRelease
        }
        let ver = found.version.description
        let tag = found.tag
        let baseDownload = "https://github.com/\(repository)/releases/download/\(tag)"
        var extractedNotes = ""
        if let contentRegex = try? NSRegularExpression(pattern: #"<content[^>]*>([\s\S]*?)</content>"#, options: []),
           let firstMatch = contentRegex.firstMatch(in: xml, range: nsRange),
           firstMatch.numberOfRanges > 1,
           let cr = Range(firstMatch.range(at: 1), in: xml) {
            extractedNotes = String(xml[cr])
                .replacingOccurrences(of: "&lt;", with: "<")
                .replacingOccurrences(of: "&gt;", with: ">")
                .replacingOccurrences(of: "&amp;", with: "&")
                .replacingOccurrences(of: #"<[^>]+>"#, with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return ReleaseInfo(
            version: found.version,
            tagName: tag,
            title: "Memtree \(ver)",
            notes: extractedNotes,
            pageURL: URL(string: "https://github.com/\(repository)/releases/tag/\(tag)")!,
            publishedAt: nil,
            macArchiveURL: URL(string: "\(baseDownload)/Memtree-\(ver)-macOS.zip"),
            macDiskImageURL: URL(string: "\(baseDownload)/Memtree-\(ver)-macOS.dmg"),
            iosPackageURL: URL(string: "\(baseDownload)/Memtree-\(ver)-iOS.ipa")
        )
    }
}

enum UpdateError: LocalizedError, Equatable {
    case unparsableVersion(String)
    case noPublishedRelease
    case privateOrNotFound
    case unauthorizedToken
    case rateLimited
    case http(Int)
    case noMacArchive
    case noIOSPackage
    case appNotFoundInArchive
    case bundleMismatch(String)
    case notWritable(String)
    case processFailed(String)

    var errorDescription: String? {
        switch self {
        case .unparsableVersion(let tag):
            "无法解析版本号 \(tag)"
        case .noPublishedRelease:
            "暂未检测到可下载的正式版本"
        case .privateOrNotFound:
            "暂时无法访问更新服务（HTTP 404），请检查网络连接后重试。"
        case .unauthorizedToken:
            "更新服务访问受限（HTTP 401），请稍后重试。"
        case .rateLimited:
            "当前网络检查更新过于频繁（HTTP 403），请稍后再试。"
        case .http(let code):
            "检查更新失败（HTTP \(code)），请稍后重试。"
        case .noMacArchive:
            "该版本未包含 macOS 更新包"
        case .noIOSPackage:
            "该版本未包含 iOS 安装包 (.ipa)"
        case .appNotFoundInArchive:
            "更新压缩包中找不到 Memtree.app"
        case .bundleMismatch(let id):
            "更新包的 Bundle ID 不匹配（\(id)）"
        case .notWritable(let path):
            "当前目录（\(path)）无写入权限，请先将 Memtree 拖入「应用程序」文件夹，或直接下载 DMG 安装。"
        case .processFailed(let message):
            message
        }
    }
}

/// Checks GitHub Releases for a newer build across both Public and Private repositories.
/// - Supports optional Keychain-stored GitHub Personal Access Token (plus automatic `gh` CLI token discovery on macOS).
/// - Uses multi-endpoint fallback (`/releases/latest` → `/releases?per_page=10` → `releases.atom`).
/// - On macOS: downloads `.zip` via authenticated `application/octet-stream` API asset URL (or public URL),
///   replaces the `.app` bundle in place and relaunches (or downloads & opens `.dmg` if App-Translocated).
/// - On iOS: downloads `.ipa` in-app with live progress so private/public `.ipa` files can be handed straight
///   to AltStore / SideStore / Files via the native system Share Sheet.
@MainActor
@Observable
final class UpdateChecker {
    enum State: Equatable {
        case idle
        case checking
        case upToDate(ReleaseInfo?)
        case available(ReleaseInfo)
        case downloading(Double)
        case downloadedIPA(ReleaseInfo, URL)
        case installing
        case failed(String)
    }

    nonisolated static let repository = "Anymoice/Memtree"
    nonisolated static let latestReleaseAPI = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
    nonisolated static let releasesListAPI = URL(string: "https://api.github.com/repos/\(repository)/releases?per_page=10")!
    nonisolated static let releasesAtomURL = URL(string: "https://github.com/\(repository)/releases.atom")!
    nonisolated static let releasesPage = URL(string: "https://github.com/\(repository)/releases")!
    /// AltStore / SideStore source published with every release.
    nonisolated static let altStoreSource = URL(string: "https://github.com/\(repository)/releases/latest/download/altstore-source.json")!
    nonisolated static var altStoreAddSourceURL: URL {
        var c = URLComponents(string: "altstore://source")!
        c.queryItems = [URLQueryItem(name: "url", value: altStoreSource.absoluteString)]
        return c.url!
    }

    private enum Keys {
        static let automatic = "update.automaticallyChecks"
        static let lastCheck = "update.lastCheck"
        static let skipped = "update.skippedVersion"
    }

    private static let keychainService = "com.anymoice.memtree.updater"
    private static let keychainAccount = "github_pat"

    private(set) var state: State = .idle
    private(set) var lastCheck: Date?
    /// Latest release fetched during `.upToDate` or `.available`, useful for manual re-download.
    private(set) var latestFetchedRelease: ReleaseInfo?

    var automaticallyChecks: Bool {
        didSet { defaults.set(automaticallyChecks, forKey: Keys.automatic) }
    }

    /// Optional user-configured GitHub Personal Access Token (Fine-grained `Contents: Read-only`)
    /// stored securely in Keychain so private GitHub repositories can check & download updates on iOS & macOS.
    var githubToken: String {
        didSet {
            let trimmed = githubToken.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed != githubToken {
                githubToken = trimmed
                return
            }
            Self.saveStoredToken(trimmed)
        }
    }

    /// Indicates whether a local `gh` CLI token was auto-detected on macOS when `githubToken` is empty.
    private(set) var detectedLocalGHCLIToken: String = ""

    var hasEffectiveToken: Bool {
        !effectiveToken.isEmpty
    }

    private var effectiveToken: String {
        let manual = githubToken.trimmingCharacters(in: .whitespacesAndNewlines)
        if !manual.isEmpty { return manual }
        return detectedLocalGHCLIToken
    }

    private let defaults: UserDefaults
    private let session: URLSession

    let currentVersion: AppVersion
    let currentBuild: String

    init(defaults: UserDefaults = .standard, session: URLSession = .shared, bundle: Bundle = .main) {
        self.defaults = defaults
        self.session = session
        let short = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
        currentVersion = AppVersion(short) ?? AppVersion("0.0.0")!
        currentBuild = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        automaticallyChecks = defaults.object(forKey: Keys.automatic) as? Bool ?? true
        lastCheck = defaults.object(forKey: Keys.lastCheck) as? Date
        githubToken = Self.loadStoredToken()
        #if os(macOS)
        detectedLocalGHCLIToken = Self.discoverMacGHCLIToken() ?? ""
        #endif
    }

    var availableRelease: ReleaseInfo? {
        switch state {
        case .available(let r), .downloadedIPA(let r, _):
            return r
        default:
            return nil
        }
    }

    /// Daily background check (only if enabled). Never shows intrusive errors.
    func checkAutomaticallyIfDue(now: Date = .now) {
        guard automaticallyChecks else { return }
        if let lastCheck, now.timeIntervalSince(lastCheck) < 12 * 3600 { return }
        Task { await check(userInitiated: false) }
    }

    func check(userInitiated: Bool = true) async {
        if case .checking = state { return }
        if case .downloading = state { return }
        state = .checking

        #if os(macOS)
        if githubToken.isEmpty && detectedLocalGHCLIToken.isEmpty {
            detectedLocalGHCLIToken = await Task.detached(priority: .utility) {
                Self.discoverMacGHCLIToken() ?? ""
            }.value
        }
        #endif

        let token = effectiveToken

        do {
            let release = try await fetchLatestRelease(token: token)
            latestFetchedRelease = release
            lastCheck = .now
            defaults.set(lastCheck, forKey: Keys.lastCheck)
            if release.version > currentVersion,
               userInitiated || defaults.string(forKey: Keys.skipped) != release.version.description {
                state = .available(release)
            } else {
                state = .upToDate(release)
            }
        } catch {
            state = userInitiated ? .failed(Self.describe(error)) : .idle
        }
    }

    func skip(_ release: ReleaseInfo) {
        defaults.set(release.version.description, forKey: Keys.skipped)
        state = .upToDate(release)
    }

    // MARK: - Multi-Endpoint Fetch Strategy

    private func fetchLatestRelease(token: String) async throws -> ReleaseInfo {
        // 1. Primary: GitHub REST API `/releases/latest`
        do {
            let (data, status) = try await fetchAPI(Self.latestReleaseAPI, token: token)
            if status == 200 {
                return try ReleaseInfo.decode(data)
            }
            if status == 401 {
                throw UpdateError.unauthorizedToken
            }
            // 2. Fallback A: `/releases?per_page=10` (handles pre-release-only repos or `/latest` 404)
            if status == 404 {
                let (listData, listStatus) = try await fetchAPI(Self.releasesListAPI, token: token)
                if listStatus == 200 {
                    return try ReleaseInfo.decodeList(listData)
                }
                if listStatus == 401 {
                    throw UpdateError.unauthorizedToken
                }
                if token.isEmpty {
                    // Could still be a public repo with Atom feed accessible, try Atom before reporting privateOrNotFound
                    if let atomRelease = try? await fetchPublicAtomFeed() {
                        return atomRelease
                    }
                    throw UpdateError.privateOrNotFound
                }
                throw UpdateError.noPublishedRelease
            }
            // 3. Fallback B: Public `releases.atom` when unauthenticated `api.github.com` hits 403 IP rate-limit
            if status == 403 || status == 429 {
                if let atomRelease = try? await fetchPublicAtomFeed() {
                    return atomRelease
                }
                throw UpdateError.rateLimited
            }
            throw UpdateError.http(status)
        } catch let err as UpdateError {
            throw err
        } catch {
            // Network hindrance to `api.github.com` — try `github.com/.../releases.atom` when unauthenticated
            if token.isEmpty, let atomRelease = try? await fetchPublicAtomFeed() {
                return atomRelease
            }
            throw error
        }
    }

    private func fetchAPI(_ url: URL, token: String) async throws -> (Data, Int) {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("Memtree/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        if !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try await session.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 200
        return (data, code)
    }

    private func fetchPublicAtomFeed() async throws -> ReleaseInfo {
        var request = URLRequest(url: Self.releasesAtomURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("application/atom+xml, application/xml, text/xml", forHTTPHeaderField: "Accept")
        request.setValue("Memtree/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw UpdateError.privateOrNotFound
        }
        return try ReleaseInfo.decodeAtomFeed(data)
    }

    // MARK: - Authenticated & Public Binary Asset Downloader (macOS & iOS)

    private func downloadAsset(apiURL: URL?, browserURL: URL?, filename: String) async throws -> URL {
        let token = effectiveToken
        // When a token is available (essential for private GitHub repos!), prefer the REST API asset endpoint
        // with `Accept: application/octet-stream`; URLSession automatically strips Authorization on the 302 hop to S3.
        let useAPI = !token.isEmpty && apiURL != nil
        guard let targetURL = (useAPI ? apiURL : browserURL) ?? apiURL else {
            throw UpdateError.http(404)
        }

        let delegate = DownloadProgress { [weak self] fraction in
            Task { @MainActor in
                guard let self, case .downloading = self.state else { return }
                self.state = .downloading(fraction)
            }
        }
        var request = URLRequest(url: targetURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 180)
        request.setValue("Memtree/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        if useAPI {
            request.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
            request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        } else if !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        let (temp, response) = try await session.download(for: request, delegate: delegate)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            if http.statusCode == 401 { throw UpdateError.unauthorizedToken }
            if http.statusCode == 404 && token.isEmpty { throw UpdateError.privateOrNotFound }
            throw UpdateError.http(http.statusCode)
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("update-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent(filename)
        try FileManager.default.moveItem(at: temp, to: dest)
        return dest
    }

    // MARK: - iOS In-App .ipa Download (Supports Private & Public Repos + System Share Sheet)

    func downloadIOSPackage(_ release: ReleaseInfo) async {
        guard release.iosPackageAPIURL != nil || release.iosPackageURL != nil else {
            state = .failed(UpdateError.noIOSPackage.localizedDescription)
            return
        }
        state = .downloading(0)
        do {
            let filename = "Memtree-\(release.version.description)-iOS.ipa"
            let ipaURL = try await downloadAsset(
                apiURL: release.iosPackageAPIURL,
                browserURL: release.iosPackageURL,
                filename: filename
            )
            state = .downloadedIPA(release, ipaURL)
        } catch {
            state = .failed(Self.describe(error))
        }
    }

    #if os(macOS)
    // MARK: - macOS In-Place Self-Update & DMG Fallback

    /// Whether the running `.app` is mounted inside Gatekeeper AppTranslocation or a read-only DMG volume.
    var canReplaceRunningAppInPlace: Bool {
        let target = Bundle.main.bundleURL
        if target.path.contains("/AppTranslocation/") { return false }
        let parent = target.deletingLastPathComponent()
        return FileManager.default.isWritableFile(atPath: parent.path)
    }

    /// Downloads the macOS archive, swaps the app bundle in place and relaunches.
    /// If the app is currently running from a read-only DMG or AppTranslocation, automatically
    /// downloads the `.dmg` installer and reveals/opens it in Finder!
    func installUpdate(_ release: ReleaseInfo) async {
        if !canReplaceRunningAppInPlace {
            await downloadAndOpenMacDMG(release)
            return
        }
        guard release.macArchiveAPIURL != nil || release.macArchiveURL != nil else {
            if release.macDiskImageAPIURL != nil || release.macDiskImageURL != nil {
                await downloadAndOpenMacDMG(release)
                return
            }
            state = .failed(UpdateError.noMacArchive.localizedDescription)
            return
        }
        let target = Bundle.main.bundleURL
        state = .downloading(0)
        do {
            let zip = try await downloadAsset(
                apiURL: release.macArchiveAPIURL,
                browserURL: release.macArchiveURL,
                filename: "Memtree-\(release.version.description)-macOS.zip"
            )
            state = .installing
            let bundleID = Bundle.main.bundleIdentifier
            let newApp = try await Task.detached(priority: .userInitiated) {
                try Self.unpack(zip, expectedBundleID: bundleID)
            }.value
            try Self.relaunch(replacing: target, with: newApp)
        } catch {
            state = .failed(Self.describe(error))
        }
    }

    func downloadAndOpenMacDMG(_ release: ReleaseInfo) async {
        guard release.macDiskImageAPIURL != nil || release.macDiskImageURL != nil else {
            state = .failed(UpdateError.noMacArchive.localizedDescription)
            return
        }
        state = .downloading(0)
        do {
            let filename = "Memtree-\(release.version.description)-macOS.dmg"
            let tempDMG = try await downloadAsset(
                apiURL: release.macDiskImageAPIURL,
                browserURL: release.macDiskImageURL,
                filename: filename
            )
            let downloadsDir = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
                ?? tempDMG.deletingLastPathComponent()
            let finalDMG = downloadsDir.appendingPathComponent(filename)
            try? FileManager.default.removeItem(at: finalDMG)
            try FileManager.default.moveItem(at: tempDMG, to: finalDMG)
            try? Self.run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", finalDMG.path])
            NSWorkspace.shared.open(finalDMG)
            state = .available(release)
        } catch {
            state = .failed(Self.describe(error))
        }
    }

    nonisolated private static func unpack(_ zip: URL, expectedBundleID: String?) throws -> URL {
        let out = zip.deletingLastPathComponent().appendingPathComponent("unpacked", isDirectory: true)
        try run("/usr/bin/ditto", ["-x", "-k", zip.path, out.path])
        let items = try FileManager.default.contentsOfDirectory(at: out, includingPropertiesForKeys: nil)
        guard let app = items.first(where: { $0.pathExtension == "app" }) else { throw UpdateError.appNotFoundInArchive }
        let id = Bundle(url: app)?.bundleIdentifier ?? "?"
        if let expectedBundleID, id != expectedBundleID { throw UpdateError.bundleMismatch(id) }
        try? run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", app.path])
        return app
    }

    nonisolated private static func run(_ tool: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardError = pipe
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let message = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            throw UpdateError.processFailed("\(tool) 失败：\(message)")
        }
    }

    /// Spawns a detached helper that waits for us to quit, swaps bundles and reopens the app.
    private static func relaunch(replacing target: URL, with newApp: URL) throws {
        let pid = ProcessInfo.processInfo.processIdentifier
        let backup = target.deletingLastPathComponent()
            .appendingPathComponent(".Memtree-previous-\(UUID().uuidString).app")
        let script = """
        #!/bin/sh
        while /bin/kill -0 \(pid) 2>/dev/null; do /bin/sleep 0.2; done
        /bin/mv "$1" "$3" || exit 1
        if /bin/mv "$2" "$1"; then
          /bin/rm -rf "$3"
        else
          /bin/mv "$3" "$1"
        fi
        /usr/bin/open "$1"
        """
        let scriptURL = newApp.deletingLastPathComponent().appendingPathComponent("install.sh")
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [scriptURL.path, target.path, newApp.path, backup.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        NSApp.terminate(nil)
    }

    /// Zero-config helper on macOS: if the developer/user already logged into GitHub CLI (`gh auth login`)
    /// on their Mac, automatically reuses `gh auth token` when no manual PAT was entered in Settings.
    nonisolated private static func discoverMacGHCLIToken() -> String? {
        if let envToken = ProcessInfo.processInfo.environment["GH_TOKEN"] ?? ProcessInfo.processInfo.environment["GITHUB_TOKEN"],
           !envToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return envToken.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let candidates = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh", "/usr/bin/gh"]
        for bin in candidates where FileManager.default.isExecutableFile(atPath: bin) {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: bin)
            proc.arguments = ["auth", "token", "--hostname", "github.com"]
            let out = Pipe()
            proc.standardOutput = out
            proc.standardError = FileHandle.nullDevice
            do {
                try proc.run()
                proc.waitUntilExit()
                if proc.terminationStatus == 0,
                   let str = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                   !str.isEmpty {
                    return str
                }
            } catch {
                continue
            }
        }
        // Also check `~/.config/gh/hosts.yml` plaintext oauth_token fallback
        let hostsURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/gh/hosts.yml")
        if let yaml = try? String(contentsOf: hostsURL, encoding: .utf8) {
            for line in yaml.components(separatedBy: .newlines) {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("oauth_token:") {
                    let val = trimmed.dropFirst("oauth_token:".count)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                        .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                    if !val.isEmpty { return val }
                }
            }
        }
        return nil
    }
    #endif

    // MARK: - Keychain Persistence for GitHub Token

    private static var fallbackTokenFileURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return dir
            .appendingPathComponent("Memtree", isDirectory: true)
            .appendingPathComponent("Updater", isDirectory: true)
            .appendingPathComponent("github_pat.txt")
    }

    private static func saveStoredToken(_ token: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
        ]
        SecItemDelete(query as CFDictionary)
        if token.isEmpty {
            try? FileManager.default.removeItem(at: fallbackTokenFileURL)
            return
        }
        guard let data = token.data(using: .utf8) else { return }
        var add = query
        add[kSecValueData as String] = data
        let status = SecItemAdd(add as CFDictionary, nil)
        if status != errSecSuccess {
            let url = fallbackTokenFileURL
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: [.atomic, .completeFileProtection])
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } else {
            try? FileManager.default.removeItem(at: fallbackTokenFileURL)
        }
    }

    private static func loadStoredToken() -> String {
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
           let str = String(data: data, encoding: .utf8) {
            return str
        }
        if let data = try? Data(contentsOf: fallbackTokenFileURL),
           let str = String(data: data, encoding: .utf8) {
            return str
        }
        return ""
    }

    nonisolated private static func describe(_ error: any Error) -> String {
        if let localized = (error as? any LocalizedError)?.errorDescription { return localized }
        return error.localizedDescription
    }
}

/// Reports a download task's progress (observed via `didCreateTask`, which the
/// async `download(for:delegate:)` API supports without taking over file handling).
private final class DownloadProgress: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let onProgress: @Sendable (Double) -> Void
    private let lock = NSLock()
    private var observation: NSKeyValueObservation?

    init(onProgress: @escaping @Sendable (Double) -> Void) { self.onProgress = onProgress }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        let callback = onProgress
        let token = task.progress.observe(\.fractionCompleted, options: [.new]) { progress, _ in
            callback(progress.fractionCompleted)
        }
        lock.lock()
        observation = token
        lock.unlock()
    }

    deinit { observation?.invalidate() }
}
