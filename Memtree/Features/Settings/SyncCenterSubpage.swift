import MindAnkiCore
import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Unified「同步」settings subpage keeping ONLY:
/// 1. WebDAV 同步（坚果云）
/// 2. iCloud 同步（iCloud Drive 文件夹 / CloudKit）
struct SyncCenterSubpage: View {
    @Environment(AppModel.self) private var app
    @Environment(\.colorScheme) private var colorScheme
    @State private var isSyncingAll = false

    var body: some View {
        let webdav = app.webdav
        let folderSync = app.folderSync
        let cloud = app.cloud

        Form {
            Section {
                NavigationLink {
                    WebDAVSyncSubpage()
                } label: {
                    HStack {
                        SettingsRowLabel(title: "坚果云 WebDAV 同步", systemImage: "server.rack")
                        Spacer()
                        if webdav.status.isBusy {
                            ProgressView().controlSize(.small)
                        } else {
                            Text(webdav.isConfigured ? "已连接" : "未配置")
                                .font(.subheadline)
                                .foregroundStyle(webdav.isConfigured ? Color.green : Color.secondary)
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
                    LanPeerSyncSubpage()
                } label: {
                    HStack {
                        SettingsRowLabel(title: "局域网实时同步", systemImage: "wifi.circle")
                        Spacer()
                        if app.lanSync.status.isBusy {
                            ProgressView().controlSize(.small)
                        } else {
                            Text(lanSummaryText(app.lanSync))
                                .font(.subheadline)
                                .foregroundStyle(app.lanSync.isEnabled && !app.lanSync.peers.isEmpty ? Color.green : Color.secondary)
                                .lineLimit(1)
                        }
                    }
                }
            } header: {
                Text("同步方式")
            } footer: {
                Text("支持坚果云 WebDAV、iCloud 与同局域网毫秒级免账号直连同步，覆盖导图、卡片、学习记录、待办、倒数日、个人资料与签到等级等全部应用数据。")
            }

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
                            SettingsRowLabel(title: "立即同步全部数据", systemImage: "arrow.triangle.2.circlepath")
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

            BackupAndTimeMachineSection()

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

    private func lanSummaryText(_ lan: LanPeerSyncController) -> String {
        guard lan.isEnabled else { return "未开启" }
        if !lan.peers.isEmpty {
            return "发现 \(lan.peers.count) 台设备"
        }
        return "等待发现设备"
    }
}

// MARK: - LAN Peer-to-Peer Realtime Sync Subpage

struct LanPeerSyncSubpage: View {
    @Environment(AppModel.self) private var app
    @Environment(\.colorScheme) private var colorScheme

    private var inputFill: Color {
        colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.04)
    }

    private var inputBorder: Color {
        colorScheme == .dark ? Color.white.opacity(0.22) : Color.black.opacity(0.16)
    }

    var body: some View {
        @Bindable var lan = app.lanSync

        Form {
            Section {
                HStack(spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Theme.monoInk(colorScheme).opacity(0.10))
                            .frame(width: 44, height: 44)
                        Image(systemName: "wifi.circle.fill")
                            .font(.system(size: 21, weight: .semibold))
                            .foregroundStyle(Theme.monoInk(colorScheme))
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text("局域网毫秒级实时同步")
                            .font(.headline)
                        Text("本机名称：\(lan.localDeviceName) · \(lan.status.label)")
                            .font(.caption)
                            .foregroundStyle(lan.status.isError ? .red : .secondary)
                            .lineLimit(2)
                    }
                    Spacer()
                    if lan.status.isBusy {
                        ProgressView().controlSize(.small)
                    }
                }
                .padding(.vertical, 4)

                Toggle(isOn: $lan.isEnabled) {
                    SettingsRowLabel(title: "开启局域网同步与设备发现", systemImage: "antenna.radiowaves.left.and.right")
                }

                if lan.isEnabled {
                    Toggle(isOn: $lan.autoRealtimePush) {
                        SettingsRowLabel(title: "编辑后自动推送到在线设备", systemImage: "bolt.horizontal")
                    }
                }
            } footer: {
                Text("同一 Wi-Fi 或局域网下的 Mac、iPhone 与 iPad 无需账号或第三方服务器，打开本开关即可自动发现并双向合并同步全部数据与媒体附件。")
            }

            if lan.isEnabled {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("局域网配对口令（选填）", systemImage: "lock.shield")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        TextField(
                            "",
                            text: $lan.pairingPasscode,
                            prompt: Text("留空免密直连；填写后两端须一致").foregroundStyle(Color.secondary.opacity(0.45))
                        )
                        .textFieldStyle(.plain)
                        .font(.subheadline)
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                        .autocorrectionDisabled()
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(inputFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(inputBorder, lineWidth: 1)
                        )
                    }
                    .padding(.vertical, 4)
                } header: {
                    Text("安全配对")
                } footer: {
                    Text("在公共 Wi-Fi 环境下，建议设置相同的配对口令以防止误连。")
                }

                Section {
                    if lan.peers.isEmpty {
                        HStack(spacing: 10) {
                            ProgressView()
                                .controlSize(.small)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("正在搜索同一局域网下的 Memtree 设备…")
                                    .font(.subheadline)
                                Text("请确保另一台设备连接同一 Wi-Fi 且同样开启了「局域网实时同步」。")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 4)
                    } else {
                        ForEach(lan.peers) { peer in
                            HStack(spacing: 12) {
                                Image(systemName: "laptopcomputer.and.iphone")
                                    .font(.system(size: 16, weight: .medium))
                                    .foregroundStyle(Theme.monoInk(colorScheme))
                                    .frame(width: 24)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(peer.name)
                                        .font(.subheadline.weight(.semibold))
                                    Text("在线 · 可立即双向合并")
                                        .font(.caption2)
                                        .foregroundStyle(.green)
                                }
                                Spacer()
                                Button {
                                    Task { await lan.sync(with: peer) }
                                } label: {
                                    Text("同步")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(Theme.monoOnInk(colorScheme))
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .background(Capsule().fill(Theme.monoInk(colorScheme)))
                                }
                                .buttonStyle(.plain)
                                .disabled(lan.status.isBusy)
                            }
                            .padding(.vertical, 2)
                        }

                        Button {
                            Task { await lan.syncWithAllPeers() }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "arrow.triangle.2.circlepath")
                                    .font(.subheadline.weight(.semibold))
                                Text("与全部发现设备立即双向同步")
                                    .font(.subheadline.weight(.semibold))
                            }
                            .foregroundStyle(Theme.monoOnInk(colorScheme))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(lan.status.isBusy ? Color.secondary.opacity(0.35) : Theme.monoInk(colorScheme))
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(lan.status.isBusy)
                        .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                        .listRowBackground(Color.clear)
                    }
                } header: {
                    Text("附近在线设备（\(lan.peers.count)）")
                }
            }
        }
        .formStyle(.grouped)
        .tint(Theme.monoToggleTint(colorScheme))
        .navigationTitle("局域网实时同步")
    }
}

// MARK: - Polished Jianguoyun WebDAV Login & Sync Subpage

struct WebDAVSyncSubpage: View {
    @Environment(AppModel.self) private var app
    @Environment(\.colorScheme) private var colorScheme
    @State private var revealPassword = false
    @State private var confirmDisconnect = false

    private var inputFill: Color {
        colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.04)
    }

    private var inputBorder: Color {
        colorScheme == .dark ? Color.white.opacity(0.22) : Color.black.opacity(0.16)
    }

    var body: some View {
        @Bindable var webdav = app.webdav

        Form {
            // Header Banner Card
            Section {
                HStack(spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Theme.monoInk(colorScheme).opacity(0.10))
                            .frame(width: 44, height: 44)
                        Image(systemName: "externaldrive.badge.icloud")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(Theme.monoInk(colorScheme))
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text("坚果云 WebDAV 全量极速同步")
                            .font(.headline)
                        Text(webdav.status.label)
                            .font(.caption)
                            .foregroundStyle(webdav.status.isError ? .red : .secondary)
                            .lineLimit(2)
                    }
                    Spacer()
                    if webdav.status.isBusy {
                        ProgressView().controlSize(.small)
                    }
                }
                .padding(.vertical, 4)
            }

            // Polished Credentials Card with clear bordered fields & soft placeholders
            Section {
                VStack(alignment: .leading, spacing: 14) {
                    labeledField(title: "坚果云账号（邮箱）", icon: "envelope") {
                        TextField(
                            "",
                            text: $webdav.username,
                            prompt: Text("请输入坚果云注册邮箱").foregroundStyle(Color.secondary.opacity(0.45))
                        )
                        .textFieldStyle(.plain)
                        .font(.subheadline)
                        #if os(iOS)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        #endif
                        .autocorrectionDisabled()
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Label("第三方应用密码", systemImage: "key.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button(revealPassword ? "隐藏" : "显示") {
                                revealPassword.toggle()
                            }
                            .font(.caption)
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                        }

                        Group {
                            if revealPassword {
                                TextField(
                                    "",
                                    text: $webdav.password,
                                    prompt: Text("请输入坚果云应用专用密码").foregroundStyle(Color.secondary.opacity(0.45))
                                )
                                .textFieldStyle(.plain)
                                .font(.subheadline.monospaced())
                                #if os(iOS)
                                .textInputAutocapitalization(.never)
                                #endif
                                .autocorrectionDisabled()
                            } else {
                                SecureField(
                                    "",
                                    text: $webdav.password,
                                    prompt: Text("请输入坚果云应用专用密码").foregroundStyle(Color.secondary.opacity(0.45))
                                )
                                .textFieldStyle(.plain)
                                .font(.subheadline.monospaced())
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(inputFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(inputBorder, lineWidth: 1)
                        )
                    }

                    labeledField(title: "服务器地址", icon: "link") {
                        TextField(
                            "",
                            text: $webdav.serverURL,
                            prompt: Text("https://dav.jianguoyun.com/dav/").foregroundStyle(Color.secondary.opacity(0.45))
                        )
                        .textFieldStyle(.plain)
                        .font(.subheadline.monospaced())
                        #if os(iOS)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        #endif
                        .autocorrectionDisabled()
                    }

                    labeledField(title: "同步目录名", icon: "folder") {
                        TextField(
                            "",
                            text: $webdav.remoteFolder,
                            prompt: Text("Memtree").foregroundStyle(Color.secondary.opacity(0.45))
                        )
                        .textFieldStyle(.plain)
                        .font(.subheadline.monospaced())
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                        .autocorrectionDisabled()
                    }
                }
                .padding(.vertical, 6)
            } header: {
                Text("登录坚果云")
            } footer: {
                Text("获取方式：登录坚果云网页版 → 账户信息 → 安全选项 → 第三方应用管理 → 添加应用「Memtree」并复制生成的应用密码。密码加密存储于本机钥匙串。")
            }

            // Sync Strategy
            Section("极速同步策略") {
                Toggle(isOn: $webdav.autoSyncOnLaunch) {
                    SettingsRowLabel(title: "启动与切回前台时自动同步", systemImage: "bolt.fill")
                }

                Picker(selection: $webdav.autoSyncInterval) {
                    ForEach(WebDAVSyncController.AutoSyncInterval.allCases) { interval in
                        Text(interval.title).tag(interval)
                    }
                } label: {
                    SettingsRowLabel(title: "远端变更检测频率", systemImage: "timer")
                }
            }

            // Action Buttons
            Section {
                Button {
                    Task { await webdav.syncNow() }
                } label: {
                    HStack {
                        Spacer()
                        if webdav.status.isBusy {
                            ProgressView().controlSize(.small)
                            Text("正在同步全部数据…")
                                .font(.subheadline.weight(.semibold))
                        } else {
                            Label("保存配置并立即同步", systemImage: "arrow.triangle.2.circlepath")
                                .font(.subheadline.weight(.semibold))
                        }
                        Spacer()
                    }
                    .padding(.vertical, 4)
                    .foregroundStyle(Theme.monoOnInk(colorScheme))
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(webdav.isConfigured ? Theme.monoInk(colorScheme) : Color.secondary.opacity(0.35))
                    )
                }
                .buttonStyle(.plain)
                .disabled(!webdav.isConfigured || webdav.status.isBusy)

                if webdav.isConfigured {
                    Button(role: .destructive) {
                        confirmDisconnect = true
                    } label: {
                        SettingsRowLabel(title: "退出坚果云并停用同步", systemImage: "trash", tint: .red)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .formStyle(.grouped)
        .tint(Theme.monoToggleTint(colorScheme))
        .navigationTitle("坚果云 WebDAV")
        .confirmationDialog("退出坚果云同步？", isPresented: $confirmDisconnect, titleVisibility: .visible) {
            Button("清除密码并停用（保留本地数据）", role: .destructive) {
                webdav.disconnect()
            }
        }
    }

    private func labeledField<Content: View>(
        title: String,
        icon: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            content()
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(inputFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(inputBorder, lineWidth: 1)
                )
        }
    }
}

// MARK: - iCloud Sync Subpage (iCloud Drive Sync + CloudKit)

struct ICloudSyncSubpage: View {
    @Environment(AppModel.self) private var app
    @Environment(\.colorScheme) private var colorScheme
    #if os(iOS)
    @State private var isPickingSyncFile = false
    @State private var isExportingSyncFile = false
    #else
    @State private var isPickingFolder = false
    #endif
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
                        SettingsRowLabel(
                            title: folderSync.isSingleFileMode ? "当前同步文件" : "当前同步文件夹",
                            systemImage: folderSync.isSingleFileMode ? "doc.badge.gearshape" : "folder.badge.gearshape"
                        )
                    }

                    Toggle(isOn: $folderSync.autoSyncEnabled) {
                        SettingsRowLabel(title: "启动应用时自动同步", systemImage: "arrow.clockwise")
                    }

                    Button {
                        Task { await folderSync.syncNow() }
                    } label: {
                        SettingsRowLabel(
                            title: folderSync.isSingleFileMode ? "立即读写 iCloud 同步文件" : "立即读写同步文件夹",
                            systemImage: "arrow.triangle.2.circlepath.icloud"
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(folderSync.status.isBusy)
                }

                #if os(iOS)
                Button {
                    isPickingSyncFile = true
                } label: {
                    SettingsRowLabel(
                        title: folderSync.isConfigured ? "重新连接 iCloud 同步文件…" : "连接 iCloud 同步文件（memtree-sync-v1.json）",
                        systemImage: "icloud.and.arrow.down"
                    )
                }
                .buttonStyle(.plain)

                Button {
                    isExportingSyncFile = true
                } label: {
                    SettingsRowLabel(
                        title: "在 iCloud 新建 memtree-sync-v1.json 并绑定",
                        systemImage: "doc.badge.plus"
                    )
                }
                .buttonStyle(.plain)
                #else
                Button {
                    switch folderSync.autoConnectICloudMemtreeFolder() {
                    case .connected(let name):
                        app.info("已自动连接并同步「\(name)」")
                    case .needsSystemGrant:
                        isPickingFolder = true
                    case .failed(let msg):
                        app.info(msg)
                    }
                } label: {
                    SettingsRowLabel(
                        title: folderSync.isConfigured ? "重新自动连接 iCloud「Memtree」" : "一键开启 iCloud「Memtree」自动同步",
                        systemImage: "icloud.and.arrow.up"
                    )
                }
                .buttonStyle(.plain)

                Button {
                    isPickingFolder = true
                } label: {
                    SettingsRowLabel(
                        title: "手动指定同步目录…",
                        systemImage: "folder.badge.plus"
                    )
                }
                .buttonStyle(.plain)
                #endif

                if folderSync.isConfigured {
                    Button(role: .destructive) {
                        confirmUnbind = true
                    } label: {
                        SettingsRowLabel(
                            title: folderSync.isSingleFileMode ? "解除同步文件绑定" : "解除同步文件夹绑定",
                            systemImage: "xmark.circle",
                            tint: .red
                        )
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                #if os(iOS)
                Text("iCloud Drive 单文件直连同步（侧载专享）")
                #else
                Text("iCloud Drive「Memtree」一键同步")
                #endif
            } footer: {
                #if os(iOS)
                Text("iOS 侧载版无法向系统申请 iCloud 文件夹授权，改用单文件直连即可完美同步：若 Mac 已开启 iCloud 同步，直接点「连接 iCloud 同步文件」进入「iCloud 云盘 → Memtree」轻点 `memtree-sync-v1.json` 即可双端互通；首次使用请先点「在 iCloud 新建 memtree-sync-v1.json 并绑定」存入「iCloud 云盘 → Memtree」。")
                #else
                Text("点击「一键开启」将自动在 iCloud 云盘中检索或创建「Memtree」文件夹并写入 `memtree-sync-v1.json`，与 iOS 端单文件直连完全互通，实时同步全部导图、卡片、待办与签到数据。")
                #endif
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
                        : "当前安装包未使用付费 Apple 开发者账号签名 CloudKit 容器，请直接使用上方「iCloud Drive 同步」。"
                )
            }
        }
        .formStyle(.grouped)
        .tint(Theme.monoToggleTint(colorScheme))
        .navigationTitle("iCloud 同步")
        #if os(iOS)
        .onChange(of: isPickingSyncFile) { _, active in
            guard active else { return }
            IOSDocumentSyncPickerPresenter.shared.presentOpenSyncFile { url in
                isPickingSyncFile = false
                if let url {
                    if folderSync.bindSyncFile(url: url) {
                        app.info("已连接并同步 iCloud 文件「\(url.lastPathComponent)」")
                    }
                }
            }
        }
        .onChange(of: isExportingSyncFile) { _, active in
            guard active else { return }
            do {
                let tempURL = try folderSync.prepareExportableSyncFile()
                IOSDocumentSyncPickerPresenter.shared.presentExportSyncFile(tempURL: tempURL) { exportedURL in
                    isExportingSyncFile = false
                    if exportedURL != nil {
                        app.info("已创建「memtree-sync-v1.json」，请轻点该文件完成持久读写授权")
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            isPickingSyncFile = true
                        }
                    }
                }
            } catch {
                isExportingSyncFile = false
                app.show(error)
            }
        }
        #else
        .fileImporter(
            isPresented: $isPickingFolder,
            allowedContentTypes: [.folder],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                if let first = urls.first {
                    if folderSync.bindFolder(url: first) {
                        app.info("已自动连接并同步「\(folderSync.folderDisplayName)」")
                    }
                }
            case .failure(let error):
                app.show(error)
            }
        }
        #endif
        .confirmationDialog("解除 iCloud 同步绑定？", isPresented: $confirmUnbind, titleVisibility: .visible) {
            Button("解除绑定（保留本地与云端文件）", role: .destructive) {
                folderSync.unbindFolder()
            }
        }
    }
}

#if os(iOS)
/// Presents `UIDocumentPickerViewController` directly on the topmost UIViewController for
/// single-file iCloud Drive open (`asCopy: false`) and export (`asCopy: false`).
/// Single-file bookmarks work reliably even on sideloaded iOS builds where `.folder` pickers are blocked.
@MainActor
private final class IOSDocumentSyncPickerPresenter: NSObject, UIDocumentPickerDelegate {
    static let shared = IOSDocumentSyncPickerPresenter()
    private var completion: ((URL?) -> Void)?
    private var activePicker: UIDocumentPickerViewController?

    func presentOpenSyncFile(completion: @escaping (URL?) -> Void) {
        self.completion = completion
        guard let topVC = Self.topViewController() else {
            completion(nil)
            self.completion = nil
            return
        }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.json, .data], asCopy: false)
        picker.allowsMultipleSelection = false
        picker.shouldShowFileExtensions = true
        picker.delegate = self
        if let iCloudURL = FileManager.default.url(forUbiquityContainerIdentifier: nil) {
            picker.directoryURL = iCloudURL
        }
        self.activePicker = picker
        topVC.present(picker, animated: true)
    }

    func presentExportSyncFile(tempURL: URL, completion: @escaping (URL?) -> Void) {
        self.completion = completion
        guard let topVC = Self.topViewController() else {
            completion(nil)
            self.completion = nil
            return
        }
        let picker = UIDocumentPickerViewController(forExporting: [tempURL], asCopy: false)
        picker.shouldShowFileExtensions = true
        picker.delegate = self
        if let iCloudURL = FileManager.default.url(forUbiquityContainerIdentifier: nil) {
            picker.directoryURL = iCloudURL
        }
        self.activePicker = picker
        topVC.present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        let picked = urls.first
        let cb = completion
        completion = nil
        activePicker = nil
        DispatchQueue.main.async {
            cb?(picked)
        }
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        let cb = completion
        completion = nil
        activePicker = nil
        DispatchQueue.main.async {
            cb?(nil)
        }
    }

    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let activeScene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
        let window = activeScene?.windows.first(where: { $0.isKeyWindow }) ?? activeScene?.windows.first
        var vc = window?.rootViewController
        while let presented = vc?.presentedViewController {
            vc = presented
        }
        return vc
    }
}
#endif

// MARK: - Backup, Time Machine & Offline Archive Section (Merged from PowerToolsHub)

private struct BackupAndTimeMachineSection: View {
    @Environment(AppModel.self) private var app
    @State private var showConflictSnapshots = false
    @State private var showRestoreArchivePicker = false

    var body: some View {
        Section {
            Button {
                showConflictSnapshots = true
            } label: {
                SettingsRowLabel(title: "时光机与同步冲突安全快照", systemImage: "clock.arrow.circlepath")
            }
            .buttonStyle(.plain)

            Button {
                exportOfflineArchive()
            } label: {
                SettingsRowLabel(title: "导出完整离线归档（.memtree-backup）", systemImage: "archivebox.fill")
            }
            .buttonStyle(.plain)

            Button {
                showRestoreArchivePicker = true
            } label: {
                SettingsRowLabel(title: "从离线归档恢复全部数据与媒体", systemImage: "arrow.down.doc.fill")
            }
            .buttonStyle(.plain)
        } header: {
            Text("备份与时光机")
        } footer: {
            Text("每次多端合并前都会自动保留冲突安全快照；也可随时导出包含全部导图、卡片与媒体附件的 `.memtree-backup` 离线归档。")
        }
        .sheet(isPresented: $showConflictSnapshots) {
            SyncConflictDiffSheet()
        }
        .fileImporter(
            isPresented: $showRestoreArchivePicker,
            allowedContentTypes: [.data, .zip],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first, let db = app.database {
                do {
                    let mediaDir = try? AppPaths.mediaDirectory()
                    let restoredMedia = try FullArchiveBackupController.restoreArchive(at: url, into: db, mediaDirectory: mediaDir)
                    app.info("已完整还原离线归档（含 \(restoredMedia) 个媒体文件）")
                } catch {
                    app.show(error)
                }
            }
        }
    }

    private func exportOfflineArchive() {
        guard let db = app.database else { return }
        do {
            let mediaDir = try? AppPaths.mediaDirectory()
            let archiveURL = try FullArchiveBackupController.exportArchive(database: db, mediaDirectory: mediaDir)
            #if os(macOS)
            NSWorkspace.shared.activateFileViewerSelecting([archiveURL])
            app.info("已导出完整离线归档至访达：\(archiveURL.lastPathComponent)")
            #else
            if let scene = UIApplication.shared.connectedScenes.first(where: { $0.activationState == .foregroundActive }) as? UIWindowScene,
               var top = scene.keyWindow?.rootViewController {
                while let presented = top.presentedViewController { top = presented }
                let vc = UIActivityViewController(activityItems: [archiveURL], applicationActivities: nil)
                if let pop = vc.popoverPresentationController {
                    pop.sourceView = top.view
                    pop.sourceRect = CGRect(x: top.view.bounds.midX, y: 80, width: 1, height: 1)
                }
                top.present(vc, animated: true)
            }
            #endif
        } catch {
            app.show(error)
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

