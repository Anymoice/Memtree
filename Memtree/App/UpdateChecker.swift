import Foundation
import Observation
#if os(macOS)
import AppKit
#endif

/// Dotted numeric version (`1.2.3`, optional `v` prefix and `-beta.1` pre-release suffix).
struct AppVersion: Comparable, Hashable, CustomStringConvertible, Sendable {
    var components: [Int]
    var preRelease: String?

    init?(_ string: String) {
        var s = string.trimmingCharacters(in: .whitespacesAndNewlines)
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
struct ReleaseInfo: Equatable, Sendable {
    var version: AppVersion
    var title: String
    var notes: String
    var pageURL: URL
    var publishedAt: Date?
    var macArchiveURL: URL?
    var macDiskImageURL: URL?
    var iosPackageURL: URL?

    /// Decodes the `GET /repos/{owner}/{repo}/releases/latest` payload.
    static func decode(_ data: Data) throws -> ReleaseInfo {
        struct Payload: Decodable {
            struct Asset: Decodable {
                var name: String
                var browser_download_url: URL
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
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let payload = try decoder.decode(Payload.self, from: data)
        guard let version = AppVersion(payload.tag_name) else {
            throw UpdateError.unparsableVersion(payload.tag_name)
        }
        func asset(_ suffix: String) -> URL? {
            payload.assets.first { $0.name.lowercased().hasSuffix(suffix.lowercased()) }?.browser_download_url
        }
        return ReleaseInfo(
            version: version,
            title: payload.name?.isEmpty == false ? payload.name! : payload.tag_name,
            notes: payload.body ?? "",
            pageURL: payload.html_url,
            publishedAt: payload.published_at,
            macArchiveURL: asset("-macOS.zip"),
            macDiskImageURL: asset(".dmg"),
            iosPackageURL: asset(".ipa")
        )
    }
}

enum UpdateError: LocalizedError, Equatable {
    case unparsableVersion(String)
    case http(Int)
    case noMacArchive
    case appNotFoundInArchive
    case bundleMismatch(String)
    case notWritable(String)
    case processFailed(String)

    var errorDescription: String? {
        switch self {
        case .unparsableVersion(let tag): "无法解析版本号 \(tag)"
        case .http(let code): code == 404 ? "还没有发布任何版本" : "GitHub 返回 HTTP \(code)"
        case .noMacArchive: "该版本没有 macOS 安装包"
        case .appNotFoundInArchive: "安装包中找不到 Memtree.app"
        case .bundleMismatch(let id): "安装包的 Bundle ID 不匹配（\(id)）"
        case .notWritable(let path): "没有权限替换 \(path)，请手动下载 DMG 安装"
        case .processFailed(let message): message
        }
    }
}

/// Checks GitHub Releases for a newer build. On macOS it can download, replace
/// the running app bundle and relaunch; on iOS it links to the release / AltStore source.
@MainActor
@Observable
final class UpdateChecker {
    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(ReleaseInfo)
        case downloading(Double)
        case installing
        case failed(String)
    }

    static let repository = "Anymoice/Memtree"
    static let latestReleaseAPI = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
    static let releasesPage = URL(string: "https://github.com/\(repository)/releases")!
    /// AltStore / SideStore source published with every release.
    static let altStoreSource = URL(string: "https://github.com/\(repository)/releases/latest/download/altstore-source.json")!
    static var altStoreAddSourceURL: URL {
        var c = URLComponents(string: "altstore://source")!
        c.queryItems = [URLQueryItem(name: "url", value: altStoreSource.absoluteString)]
        return c.url!
    }

    private enum Keys {
        static let automatic = "update.automaticallyChecks"
        static let lastCheck = "update.lastCheck"
        static let skipped = "update.skippedVersion"
    }

    private(set) var state: State = .idle
    private(set) var lastCheck: Date?
    var automaticallyChecks: Bool {
        didSet { defaults.set(automaticallyChecks, forKey: Keys.automatic) }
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
    }

    var availableRelease: ReleaseInfo? {
        if case .available(let r) = state { return r }
        return nil
    }

    /// Daily background check (only if enabled). Never shows errors.
    func checkAutomaticallyIfDue(now: Date = .now) {
        guard automaticallyChecks else { return }
        if let lastCheck, now.timeIntervalSince(lastCheck) < 20 * 3600 { return }
        Task { await check(userInitiated: false) }
    }

    func check(userInitiated: Bool = true) async {
        if case .checking = state { return }
        if case .downloading = state { return }
        state = .checking
        do {
            var request = URLRequest(url: Self.latestReleaseAPI, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("Memtree/\(currentVersion)", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse, http.statusCode != 200 { throw UpdateError.http(http.statusCode) }
            let release = try ReleaseInfo.decode(data)
            lastCheck = .now
            defaults.set(lastCheck, forKey: Keys.lastCheck)
            if release.version > currentVersion,
               userInitiated || defaults.string(forKey: Keys.skipped) != release.version.description {
                state = .available(release)
            } else {
                state = .upToDate
            }
        } catch {
            state = userInitiated ? .failed(error.localizedDescription) : .idle
        }
    }

    func skip(_ release: ReleaseInfo) {
        defaults.set(release.version.description, forKey: Keys.skipped)
        state = .upToDate
    }

    #if os(macOS)
    // MARK: macOS self-update

    /// Downloads the macOS archive, swaps the app bundle in place and relaunches.
    func installUpdate(_ release: ReleaseInfo) async {
        guard let archive = release.macArchiveURL else {
            state = .failed(UpdateError.noMacArchive.localizedDescription)
            return
        }
        let target = Bundle.main.bundleURL
        let parent = target.deletingLastPathComponent()
        guard FileManager.default.isWritableFile(atPath: parent.path) else {
            state = .failed(UpdateError.notWritable(parent.path).localizedDescription)
            return
        }
        state = .downloading(0)
        do {
            let zip = try await download(archive)
            state = .installing
            let bundleID = Bundle.main.bundleIdentifier
            let newApp = try await Task.detached(priority: .userInitiated) {
                try Self.unpack(zip, expectedBundleID: bundleID)
            }.value
            try Self.relaunch(replacing: target, with: newApp)
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    private func download(_ url: URL) async throws -> URL {
        let delegate = DownloadProgress { [weak self] fraction in
            Task { @MainActor in
                guard let self, case .downloading = self.state else { return }
                self.state = .downloading(fraction)
            }
        }
        var request = URLRequest(url: url, timeoutInterval: 120)
        request.setValue("Memtree/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        let (temp, response) = try await session.download(for: request, delegate: delegate)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 { throw UpdateError.http(http.statusCode) }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("update-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let zip = dir.appendingPathComponent("Memtree.zip")
        try FileManager.default.moveItem(at: temp, to: zip)
        return zip
    }

    nonisolated private static func unpack(_ zip: URL, expectedBundleID: String?) throws -> URL {
        let out = zip.deletingLastPathComponent().appendingPathComponent("unpacked", isDirectory: true)
        try run("/usr/bin/ditto", ["-x", "-k", zip.path, out.path])
        let items = try FileManager.default.contentsOfDirectory(at: out, includingPropertiesForKeys: nil)
        guard let app = items.first(where: { $0.pathExtension == "app" }) else { throw UpdateError.appNotFoundInArchive }
        let id = Bundle(url: app)?.bundleIdentifier ?? "?"
        if let expectedBundleID, id != expectedBundleID { throw UpdateError.bundleMismatch(id) }
        // Defensive: the archive may have been fetched by a quarantining agent.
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
    #endif
}

#if os(macOS)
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
#endif
