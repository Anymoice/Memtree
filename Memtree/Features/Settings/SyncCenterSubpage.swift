import MindAnkiCore
import SwiftUI
import UniformTypeIdentifiers

/// Unified「同步」settings subpage consolidating:
/// 1. 局域网直连同步 (Bonjour + TCP real-time peer sync, zero account)
/// 2. WebDAV 通用同步 (坚果云 / Nextcloud / 群晖 NAS / 自定义 WebDAV)
/// 3. iCloud 同步 (免开发者账号 iCloud Drive 文件夹同步 + CloudKit 私有库)
/// 4. 百度网盘同步 (OAuth 2.0 应用目录双向合并)
struct SyncCenterSubpage: View {
    @Environment(AppModel.self) private var app
    @Environment(\.colorScheme) private var colorScheme
    @State private var isSyncingAll = false

    var body: some View {
        @Bindable var lan = app.lanSync
        let webdav = app.webdav
        let folderSync = app.folderSync
        let cloud = app.cloud
        let baidu = app.baiduPan

        Form {
            // MARK: 1. Real-Time LAN Direct Sync
            Section {
                Toggle(isOn: $lan.isEnabled) {
                    SettingsRowLabel(title: "局域网直连同步", systemImage: "wifi")
                }

                if lan.isEnabled {
                    Toggle(isOn: $lan.autoRealtimePush) {
                        SettingsRowLabel(title: "内容变更后自动实时同步", systemImage: "bolt.horizontal")
                    }

                    HStack(spacing: 10) {
                        SettingsRowLabel(title: "配对口令（选填）", systemImage: "key")
                        Spacer()
                        TextField("留空则同网免口令", text: $lan.pairingPasscode)
                            .multilineTextAlignment(.trailing)
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            #endif
                            .autocorrectionDisabled()
                    }

                    HStack(spacing: 10) {
                        SettingsRowLabel(title: "本机名称", systemImage: "laptopcomputer.and.iphone")
                        Spacer()
                        Text(lan.localDeviceName)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }

                    if lan.peers.isEmpty {
                        HStack(spacing: 10) {
                            ProgressView().controlSize(.small)
                            Text("正在搜索同一 Wi‑Fi 下打开局域网同步的设备…")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        ForEach(lan.peers) { peer in
                            Button {
                                Task { await lan.sync(with: peer) }
                            } label: {
                                HStack(spacing: 10) {
                                    SettingsRowLabel(title: peer.name, systemImage: "iphone.radiowaves.left.and.right")
                                    Spacer()
                                    if lan.status.isBusy {
                                        ProgressView().controlSize(.small)
                                    } else {
                                        Text("立即同步")
                                            .font(.footnote.weight(.medium))
                                            .foregroundStyle(.primary)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                            .disabled(lan.status.isBusy)
                        }
                    }

                    if lan.status != .unconfigured {
                        HStack {
                            Text("最近状态")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(lan.status.label)
                                .font(.caption)
                                .foregroundStyle(lan.status.isError ? .red : .secondary)
                        }
                    }
                }
            } header: {
                Text("局域网毫秒级实时同步")
            } footer: {
                Text("Mac、iPhone 与 iPad 连接同一 Wi‑Fi 并同时开启此开关即可自动发现并毫秒级双向合并，无需任何账号或服务器。")
            }

            // MARK: 2. Cloud & Cross-Network Channels
            Section {
                NavigationLink {
                    WebDAVSyncSubpage()
                } label: {
                    HStack {
                        SettingsRowLabel(title: "WebDAV 同步", systemImage: "server.rack")
                        Spacer()
                        if webdav.status.isBusy {
                            ProgressView().controlSize(.small)
                        } else {
                            Text(webdav.isConfigured ? webdav.preset.title : "未配置")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }

                NavigationLink {
                    ICloudSyncSubpage()
                } label: {
                    HStack {
                        SettingsRowLabel(title: "iCloud 同步", systemImage: "icloud")
                        Spacer()
                        Text(iCloudSummaryText(folderSync: folderSync, cloud: cloud))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                NavigationLink {
                    BaiduPanSyncSubpage()
                } label: {
                    HStack {
                        SettingsRowLabel(title: "百度网盘同步", systemImage: "externaldrive.badge.icloud")
                        Spacer()
                        if baidu.status.isBusy {
                            ProgressView().controlSize(.small)
                        } else {
                            Text(baidu.isConnected ? (baidu.accountName.isEmpty ? "已绑定" : baidu.accountName) : "未绑定")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
            } header: {
                Text("跨网络云同步")
            } footer: {
                Text("所有同步通道共用同一套增量合并引擎（按每条记录最新修改时间合并，互不覆盖），可单独使用也可多通道并存互补。")
            }

            // MARK: 3. One-Tap Sync All Active Channels
            if app.activeSyncSummaryLabel != "未开启" {
                Section {
                    Button {
                        guard !isSyncingAll else { return }
                        isSyncingAll = true
                        Task {
                            await app.pullToRefreshSync()
                            isSyncingAll = false
                        }
                    } label: {
                        HStack {
                            SettingsRowLabel(title: "立即同步全部已启用通道", systemImage: "arrow.triangle.2.circlepath")
                            Spacer()
                            if isSyncingAll {
                                ProgressView().controlSize(.small)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(isSyncingAll)
                }
            }
            // MARK: 4. Media Storage & Orphan Cleanup
            MediaStorageCleanupSection()
        }
        .formStyle(.grouped)
        .tint(Theme.monoToggleTint(colorScheme))
        .navigationTitle("同步")
    }

    private func iCloudSummaryText(folderSync: FolderSyncController, cloud: CloudSyncController) -> String {
        if CloudSyncController.isCapable && cloud.isEnabled {
            return "CloudKit 已开启"
        }
        if folderSync.isConfigured {
            return folderSync.folderDisplayName.isEmpty ? "iCloud 文件夹已开启" : folderSync.folderDisplayName
        }
        return "未开启"
    }
}

// MARK: - WebDAV Configuration Subpage

struct WebDAVSyncSubpage: View {
    @Environment(AppModel.self) private var app
    @Environment(\.colorScheme) private var colorScheme
    @State private var revealPassword = false
    @State private var confirmDisconnect = false

    var body: some View {
        @Bindable var webdav = app.webdav

        Form {
            Section {
                HStack {
                    SettingsRowLabel(title: "同步状态", systemImage: "bolt.horizontal.icloud")
                    Spacer()
                    if webdav.status.isBusy {
                        ProgressView().controlSize(.small)
                    }
                    Text(webdav.status.label)
                        .font(.footnote)
                        .foregroundStyle(webdav.status.isError ? .red : .secondary)
                        .multilineTextAlignment(.trailing)
                }

                Picker(selection: $webdav.preset) {
                    ForEach(WebDAVSyncController.ProviderPreset.allCases) { item in
                        Text(item.title).tag(item)
                    }
                } label: {
                    SettingsRowLabel(title: "服务商预设", systemImage: "cloud")
                }

                Picker(selection: $webdav.autoSyncInterval) {
                    ForEach(WebDAVSyncController.AutoSyncInterval.allCases) { interval in
                        Text(interval.title).tag(interval)
                    }
                } label: {
                    SettingsRowLabel(title: "前台自动同步频率", systemImage: "timer")
                }

                Toggle(isOn: $webdav.autoSyncOnLaunch) {
                    SettingsRowLabel(title: "启动应用时自动同步", systemImage: "arrow.clockwise")
                }
            } header: {
                Text("连接概览")
            }

            Section {
                VStack(alignment: .leading, spacing: 6) {
                    SettingsRowLabel(title: "服务器地址 (URL)", systemImage: "link")
                    TextField("https://dav.jianguoyun.com/dav/", text: $webdav.serverURL)
                        .font(.subheadline.monospaced())
                        #if os(iOS)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        #endif
                        .autocorrectionDisabled()
                }

                VStack(alignment: .leading, spacing: 6) {
                    SettingsRowLabel(title: "账号 / 邮箱", systemImage: "person")
                    TextField("输入网盘账号或邮箱", text: $webdav.username)
                        .font(.subheadline)
                        #if os(iOS)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        #endif
                        .autocorrectionDisabled()
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        SettingsRowLabel(title: "应用密码", systemImage: "lock.rectangle")
                        Spacer()
                        Button(revealPassword ? "隐藏" : "显示") {
                            revealPassword.toggle()
                        }
                        .font(.caption)
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                    }
                    if revealPassword {
                        TextField("填入第三方应用专用密码", text: $webdav.password)
                            .font(.subheadline.monospaced())
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            #endif
                            .autocorrectionDisabled()
                    } else {
                        SecureField("填入第三方应用专用密码", text: $webdav.password)
                            .font(.subheadline.monospaced())
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    SettingsRowLabel(title: "远端同步目录名", systemImage: "folder")
                    TextField("Memtree", text: $webdav.remoteFolder)
                        .font(.subheadline.monospaced())
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                        .autocorrectionDisabled()
                }
            } header: {
                Text("服务器与凭证")
            } footer: {
                Text("若使用坚果云：登录坚果云网页版 →「账户信息 → 安全选项 → 第三方应用管理」新建应用密码填入上方，服务器保持默认 `https://dav.jianguoyun.com/dav/` 即可。密码加密保存在本机钥匙串中。")
            }

            Section {
                Button {
                    Task { await webdav.syncNow() }
                } label: {
                    HStack {
                        SettingsRowLabel(title: "测试连接并立即同步", systemImage: "arrow.triangle.2.circlepath")
                        Spacer()
                        if webdav.status.isBusy {
                            ProgressView().controlSize(.small)
                        }
                    }
                }
                .buttonStyle(.plain)
                .disabled(!webdav.isConfigured || webdav.status.isBusy)

                if webdav.isConfigured {
                    Button(role: .destructive) {
                        confirmDisconnect = true
                    } label: {
                        SettingsRowLabel(title: "清除 WebDAV 密码并停用", systemImage: "trash", tint: .red)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .formStyle(.grouped)
        .tint(Theme.monoToggleTint(colorScheme))
        .navigationTitle("WebDAV 同步")
        .confirmationDialog("停用 WebDAV 同步？", isPresented: $confirmDisconnect, titleVisibility: .visible) {
            Button("清除密码并停用（保留本地数据）", role: .destructive) {
                webdav.disconnect()
            }
        }
    }
}

// MARK: - iCloud Sync Subpage (iCloud Drive Folder Sync + CloudKit)

struct ICloudSyncSubpage: View {
    @Environment(AppModel.self) private var app
    @Environment(\.colorScheme) private var colorScheme
    @State private var isPickingFolder = false
    @State private var confirmUnbind = false

    var body: some View {
        @Bindable var folderSync = app.folderSync
        let cloud = app.cloud

        Form {
            Section {
                HStack {
                    SettingsRowLabel(title: "同步状态", systemImage: "icloud")
                    Spacer()
                    if folderSync.status.isBusy {
                        ProgressView().controlSize(.small)
                    }
                    Text(folderSync.status.label)
                        .font(.footnote)
                        .foregroundStyle(folderSync.status.isError ? .red : .secondary)
                }

                if folderSync.isConfigured {
                    LabeledContent {
                        Text(folderSync.folderDisplayName)
                            .foregroundStyle(.secondary)
                    } label: {
                        SettingsRowLabel(title: "当前同步文件夹", systemImage: "folder.badge.gearshape")
                    }

                    Toggle(isOn: $folderSync.autoSyncEnabled) {
                        SettingsRowLabel(title: "启动应用时自动同步", systemImage: "arrow.clockwise")
                    }

                    Button {
                        Task { await folderSync.syncNow() }
                    } label: {
                        SettingsRowLabel(title: "立即读写同步文件夹", systemImage: "arrow.triangle.2.circlepath.icloud")
                    }
                    .buttonStyle(.plain)
                    .disabled(folderSync.status.isBusy)
                }

                Button {
                    isPickingFolder = true
                } label: {
                    SettingsRowLabel(
                        title: folderSync.isConfigured ? "更换 iCloud Drive / 云盘文件夹…" : "选择 iCloud Drive 同步文件夹…",
                        systemImage: "folder.badge.plus"
                    )
                }
                .buttonStyle(.plain)

                if folderSync.isConfigured {
                    Button(role: .destructive) {
                        confirmUnbind = true
                    } label: {
                        SettingsRowLabel(title: "解除同步文件夹绑定", systemImage: "xmark.circle", tint: .red)
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                Text("iCloud Drive / 系统「文件」同步（免开发者账号）")
            } footer: {
                Text("无需付费 Apple 开发者签名：在弹出的系统选择器中，在 iCloud 云盘（或已挂载到「文件」App 的 OneDrive / Google Drive / Dropbox）内新建并选中同一个文件夹，多台设备指向该文件夹即可自动合并同步。")
            }

            Section {
                Toggle(
                    isOn: Binding(
                        get: { cloud.isEnabled },
                        set: { cloud.setEnabled($0) }
                    )
                ) {
                    SettingsRowLabel(title: "CloudKit 原生推送同步", systemImage: "bolt.horizontal.icloud")
                }
                .disabled(!CloudSyncController.isCapable)

                if CloudSyncController.isCapable && cloud.isEnabled {
                    Button {
                        Task { await cloud.syncNow() }
                    } label: {
                        HStack {
                            SettingsRowLabel(title: "立即同步 CloudKit", systemImage: "arrow.triangle.2.circlepath.icloud")
                            Spacer()
                            Text(cloud.status.label)
                                .font(.footnote)
                                .foregroundStyle(cloud.status.isError ? .red : .secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                Text("CloudKit 私有数据库")
            } footer: {
                Text(
                    CloudSyncController.isCapable
                        ? "当前构建已包含 CloudKit 容器权限，可直接开启后台推送同步。"
                        : "当前安装包未使用付费 Apple 开发者账号签名 CloudKit 容器，请直接使用上方「iCloud Drive 文件夹同步」。"
                )
            }
        }
        .formStyle(.grouped)
        .tint(Theme.monoToggleTint(colorScheme))
        .navigationTitle("iCloud 同步")
        .fileImporter(
            isPresented: $isPickingFolder,
            allowedContentTypes: [.folder],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                if let first = urls.first {
                    folderSync.bindFolder(url: first)
                }
            case .failure(let error):
                app.show(error)
            }
        }
        .confirmationDialog("解除同步文件夹绑定？", isPresented: $confirmUnbind, titleVisibility: .visible) {
            Button("解除绑定（保留本地与文件夹内数据）", role: .destructive) {
                folderSync.unbindFolder()
            }
        }
    }
}

// MARK: - Media Storage & Orphan Cleanup Section

private struct MediaStorageCleanupSection: View {
    @Environment(AppModel.self) private var app
    @State private var report = MediaStorageReport()
    @State private var isScanning = false
    @State private var isCleaning = false

    var body: some View {
        Section {
            HStack {
                SettingsRowLabel(title: "本地媒体附件", systemImage: "photo.stack")
                Spacer()
                if isScanning {
                    ProgressView().controlSize(.small)
                } else {
                    Text("\(report.totalFileCount) 个 · \(formatBytes(report.totalBytes))")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            HStack {
                SettingsRowLabel(title: "未引用的孤立媒体", systemImage: "trash.slash")
                Spacer()
                Text(report.orphanFilenames.isEmpty
                     ? "无需清理"
                     : "\(report.orphanFilenames.count) 个 · \(formatBytes(report.orphanBytes))")
                    .font(.subheadline)
                    .foregroundStyle(report.orphanFilenames.isEmpty ? .secondary : .primary)
            }

            if !report.orphanFilenames.isEmpty {
                Button(role: .destructive) {
                    cleanOrphans()
                } label: {
                    HStack {
                        SettingsRowLabel(title: "清理孤立媒体释放空间", systemImage: "sparkles")
                        Spacer()
                        if isCleaning {
                            ProgressView().controlSize(.small)
                        }
                    }
                }
                .disabled(isCleaning)
            }
        } header: {
            Text("媒体附件增量同步与存储")
        } footer: {
            Text("WebDAV、iCloud 文件夹与局域网同步均已支持图片与音频按 SHA-1 指纹增量传输。清理孤立媒体仅移除已彻底删除且无任何节点引用的残留文件。")
        }
        .task { await scan() }
    }

    @MainActor
    private func scan() async {
        guard let db = app.database, let mediaDir = try? AppPaths.mediaDirectory() else { return }
        isScanning = true
        let scanned = await Task.detached(priority: .utility) {
            (try? SyncRepository(db).mediaStorageReport(mediaDirectory: mediaDir)) ?? MediaStorageReport()
        }.value
        report = scanned
        isScanning = false
    }

    private func cleanOrphans() {
        guard let db = app.database, let mediaDir = try? AppPaths.mediaDirectory(), !isCleaning else { return }
        isCleaning = true
        Task {
            let result: (deletedCount: Int, freedBytes: Int64) = await Task.detached(priority: .userInitiated) {
                (try? SyncRepository(db).purgeOrphanMedia(mediaDirectory: mediaDir)) ?? (deletedCount: 0, freedBytes: 0)
            }.value
            await scan()
            isCleaning = false
            if result.deletedCount > 0 {
                app.info("已清理 \(result.deletedCount) 个孤立媒体，释放 \(formatBytes(result.freedBytes))")
            }
        }
    }

    private func formatBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, bytes), countStyle: .file)
    }
}

