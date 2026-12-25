import MindAnkiCore
import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import PhotosUI
import UIKit
#endif

/// Unified Apple-native Settings page across iOS / iPadOS / macOS:
/// - Uniform `22×22` monochrome SF Symbols (`SettingsRowLabel`)
/// - Monochrome black/dark toggle switches (`Theme.monoToggleTint`)
/// - Custom photo & vector cartoon avatars, multi-channel sync, and sleek update card
struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.colorScheme) private var colorScheme
    var embeddedInTab = false

    var body: some View {
        #if os(macOS)
        ScrollView {
            Form {
                UserProfileAndCheckInSection()
                CloudSyncOverviewSection()
                GeneralSettingsSection()
                SystemAndPrivacySettingsSection()
                AboutAndUpdateSection()
            }
            .formStyle(.grouped)
            .tint(Theme.monoToggleTint(colorScheme))
            .frame(maxWidth: embeddedInTab ? 740 : 580)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
        }
        .frame(minWidth: embeddedInTab ? nil : 560, minHeight: embeddedInTab ? nil : 560)
        .background(Theme.groupedBackground)
        .navigationTitle("我的")
        #else
        Form {
            UserProfileAndCheckInSection()
            CloudSyncOverviewSection()
            GeneralSettingsSection()
            SystemAndPrivacySettingsSection()
            AboutAndUpdateSection()
        }
        .formStyle(.grouped)
        .tint(Theme.monoToggleTint(colorScheme))
        .navigationTitle("我的")
        #endif
    }
}

// MARK: - 0. User Profile & 12-Level Check-In Card (356 Days Max)

private struct UserProfileAndCheckInSection: View {
    @Environment(AppModel.self) private var app
    @Environment(\.colorScheme) private var colorScheme
    @State private var showProfileEditor = false
    @State private var showLevelLadder = false

    var body: some View {
        let profile = app.userProfile
        let checkIn = app.checkInState
        let level = checkIn.currentLevel
        let nextLevel = checkIn.nextLevel
        let streak = checkIn.currentStreak(asOf: .now)
        let total = checkIn.totalDays
        let checkedToday = checkIn.isCheckedIn(on: .now)
        let todayMinutes = checkIn.usageSeconds(on: .now) / 60
        let canCheckIn = checkIn.canCheckInToday(todayReviews: app.todayReviewCount, now: .now)

        Section {
            // Profile Header
            HStack(spacing: 14) {
                Button {
                    showProfileEditor = true
                } label: {
                    UserAvatarView(spec: profile.avatarEmoji, size: 56)
                }
                .buttonStyle(.plain)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 7) {
                        Text(profile.nickname.isEmpty ? "Memtree 学习者" : profile.nickname)
                            .font(.headline.weight(.bold))
                            .lineLimit(1)

                        Button {
                            showLevelLadder = true
                        } label: {
                            Text("Lv.\(level.level)")
                                .font(.system(size: 11, weight: .bold, design: .rounded))
                                .foregroundStyle(Color.white)
                                .padding(.horizontal, 8.5)
                                .padding(.vertical, 3)
                                .background(Color(hex: level.hexColor), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }

                    Text(profile.bio.isEmpty ? "用思维导图与间隔重复构建长期记忆" : profile.bio)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                Spacer(minLength: 4)

                Button {
                    showProfileEditor = true
                } label: {
                    Image(systemName: "pencil.circle")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("编辑个人信息与头像")
            }
            .padding(.vertical, 4)

            // Check-In Stats & Level Progress
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 0) {
                    metricCell(value: "\(streak)", unit: "天", label: "连续签到")
                    Divider().frame(height: 28)
                    metricCell(value: "\(total)", unit: "天", label: "累计签到")
                    Divider().frame(height: 28)
                    metricCell(value: "Lv.\(level.level)", unit: "/12", label: level.title, tint: Color(hex: level.hexColor))
                }

                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        if let nextLevel {
                            Text("距离 Lv.\(nextLevel.level) \(nextLevel.title) 还差 \(max(0, nextLevel.requiredDays - total)) 天")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            Text("已达成最高等级 Lv.12 \(level.title)（满级 356 天）")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color(hex: level.hexColor))
                        }
                        Spacer()
                        Text("\(min(total, CheckInLevel.maxLevelDays))/\(CheckInLevel.maxLevelDays)天")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }

                    ProgressView(value: checkIn.progressToNextLevel)
                        .progressViewStyle(.linear)
                        .tint(Color(hex: level.hexColor))
                }

                // Today's Check-In Rule & Action Button
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(checkedToday ? "今日已达成签到" : "今日签到条件（满足其一即可）")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(checkedToday ? .green : .primary)
                        Text("学习卡片 \(min(app.todayReviewCount, CheckInState.requiredDailyCards))/\(CheckInState.requiredDailyCards) 张 · 使用时长 \(min(todayMinutes, 10))/10 分钟")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 4)

                    if checkedToday {
                        Label("已签到", systemImage: "checkmark.circle.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.green)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.green.opacity(0.12), in: Capsule())
                    } else {
                        Button {
                            app.performCheckIn(silent: false)
                        } label: {
                            Text(canCheckIn ? "立即签到" : "未达标")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(canCheckIn ? Color.white : .secondary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(
                                    Capsule().fill(
                                        canCheckIn
                                            ? Color(hex: level.hexColor)
                                            : Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.07)
                                    )
                                )
                        }
                        .buttonStyle(.plain)
                        .disabled(!canCheckIn)
                    }
                }
            }
            .padding(.vertical, 4)
        }
        .sheet(isPresented: $showProfileEditor) {
            UserProfileEditorSheet(initial: profile) { updated in
                app.saveUserProfile(updated)
            }
        }
        .sheet(isPresented: $showLevelLadder) {
            CheckInLevelLadderSheet(totalDays: total, currentLevel: level)
        }
    }

    private func metricCell(value: String, unit: String, label: String, tint: Color? = nil) -> some View {
        VStack(spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 1) {
                Text(value)
                    .font(.system(size: 18, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(tint ?? Color.primary)
                Text(unit)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            Text(label)
                .font(.caption2.weight(tint == nil ? .regular : .semibold))
                .foregroundStyle(tint ?? Color.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct UserProfileEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var nickname: String
    @State private var bio: String
    @State private var avatarSpec: String
    @State private var isPickingMacPhoto = false
    @State private var photoLoadError: String?
    #if os(iOS)
    @State private var selectedPhotoItem: PhotosPickerItem?
    #endif
    let onSave: (UserProfile) -> Void

    init(initial: UserProfile, onSave: @escaping (UserProfile) -> Void) {
        _nickname = State(initialValue: initial.nickname)
        _bio = State(initialValue: initial.bio)
        _avatarSpec = State(initialValue: initial.avatarEmoji)
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 16) {
                        UserAvatarView(spec: avatarSpec, size: 68)

                        VStack(alignment: .leading, spacing: 8) {
                            Text("自定义头像")
                                .font(.subheadline.weight(.semibold))
                            HStack(spacing: 8) {
                                let buttonForeground = Theme.monoOnInk(colorScheme)
                                let buttonBackground = Theme.monoInk(colorScheme)
                                #if os(iOS)
                                PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                                    Label("从相册选择", systemImage: "photo.on.rectangle")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(buttonForeground)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 7)
                                        .background(Capsule().fill(buttonBackground))
                                }
                                .buttonStyle(.plain)
                                #else
                                Button {
                                    isPickingMacPhoto = true
                                } label: {
                                    Label("选择本地图片", systemImage: "photo.on.rectangle")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(buttonForeground)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 7)
                                        .background(Capsule().fill(buttonBackground))
                                }
                                .buttonStyle(.plain)
                                #endif

                                if UserAvatarImageCodec.isCustomPhoto(avatarSpec) {
                                    Button("恢复卡通") {
                                        avatarSpec = CartoonAvatarPreset.cat.spec
                                    }
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                    .buttonStyle(.plain)
                                }
                            }
                            if let photoLoadError {
                                Text(photoLoadError)
                                    .font(.caption2)
                                    .foregroundStyle(.red)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 4)
                }

                Section("默认卡通头像") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 12) {
                        ForEach(CartoonAvatarPreset.allCases) { preset in
                            let selected = avatarSpec == preset.spec
                            Button {
                                avatarSpec = preset.spec
                                photoLoadError = nil
                            } label: {
                                VStack(spacing: 5) {
                                    UserAvatarView(spec: preset.spec, size: 48)
                                        .overlay(
                                            Circle()
                                                .strokeBorder(
                                                    selected ? Theme.monoInk(colorScheme) : Color.clear,
                                                    lineWidth: 2.2
                                                )
                                        )
                                    Text(preset.title)
                                        .font(.caption2.weight(selected ? .semibold : .regular))
                                        .foregroundStyle(selected ? .primary : .secondary)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 4)
                                .background(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(selected ? Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.06) : Color.clear)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section("个人资料") {
                    TextField("昵称", text: $nickname)
                    TextField("学习签名", text: $bio, axis: .vertical)
                        .lineLimit(2...4)
                }
            }
            .formStyle(.grouped)
            .navigationTitle("编辑个人信息")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: selectedPhotoItem) { _, newItem in
                guard let newItem else { return }
                Task {
                    if let data = try? await newItem.loadTransferable(type: Data.self),
                       let encoded = UserAvatarImageCodec.encodeCustomPhoto(from: data) {
                        avatarSpec = encoded
                        photoLoadError = nil
                    } else {
                        photoLoadError = "无法读取所选照片，请换一张图片重试。"
                    }
                    selectedPhotoItem = nil
                }
            }
            #else
            .fileImporter(
                isPresented: $isPickingMacPhoto,
                allowedContentTypes: [.image],
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    guard let url = urls.first else { return }
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    if let data = try? Data(contentsOf: url),
                       let encoded = UserAvatarImageCodec.encodeCustomPhoto(from: data) {
                        avatarSpec = encoded
                        photoLoadError = nil
                    } else {
                        photoLoadError = "无法读取所选图片，请换一张图片重试。"
                    }
                case .failure:
                    break
                }
            }
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        onSave(UserProfile(
                            nickname: nickname.trimmingCharacters(in: .whitespacesAndNewlines),
                            bio: bio.trimmingCharacters(in: .whitespacesAndNewlines),
                            avatarEmoji: avatarSpec
                        ))
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 440, minHeight: 520)
        #endif
    }
}

private struct CheckInLevelLadderSheet: View {
    @Environment(\.dismiss) private var dismiss
    let totalDays: Int
    let currentLevel: CheckInLevel

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(CheckInLevel.ladder) { item in
                        let reached = totalDays >= item.requiredDays
                        let badgeColor = Color(hex: item.hexColor)
                        HStack(spacing: 10) {
                            Text("Lv.\(item.level)")
                                .font(.caption.weight(.bold).monospacedDigit())
                                .foregroundStyle(.white)
                                .frame(width: 46, height: 22)
                                .background(badgeColor, in: Capsule())

                            Circle()
                                .fill(badgeColor)
                                .frame(width: 9, height: 9)

                            Spacer()

                            Text(item.requiredDays == 0 ? "初始等级" : "累计 \(item.requiredDays) 天")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                            Image(systemName: reached ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(reached ? badgeColor : Color.secondary.opacity(0.35))
                        }
                    }
                } header: {
                    Text("12 级成长体系（满级 356 天）")
                } footer: {
                    Text("每日复习满 5 张卡片或使用软件满 10 分钟即可达成当日签到，签到记录与等级自动随云端多端同步。")
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .navigationTitle("签到等级说明")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 540)
        #endif
    }
}

// MARK: - 1. General & Maintenance

private struct GeneralSettingsSection: View {
    @Environment(AppModel.self) private var app
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        @Bindable var prefs = app.preferences
        Section("外观与通用") {
            Picker(selection: $prefs.appearance) {
                ForEach(AppAppearanceMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            } label: {
                SettingsRowLabel(title: "外观与图标", systemImage: "paintbrush")
            }

            Picker(selection: $prefs.defaultViewMode) {
                Text("思维导图").tag(DocumentViewMode.mindMap)
                Text("大纲").tag(DocumentViewMode.outline)
                Text("左右分屏（Mac / iPad）").tag(DocumentViewMode.split)
            } label: {
                SettingsRowLabel(title: "默认打开视图", systemImage: "rectangle.split.2x1")
            }

            Toggle(isOn: $prefs.showCanvasGrid) {
                SettingsRowLabel(title: "导图画布点阵网格", systemImage: "circle.grid.3x3")
            }

            #if os(iOS)
            Toggle(isOn: $prefs.collapseTabBarOnScroll) {
                SettingsRowLabel(title: "上滑时收起底部标签栏", systemImage: "dock.arrow.down.rectangle")
            }
            #endif

            #if os(macOS)
            NavigationLink {
                ShortcutsGuideSubpage()
            } label: {
                SettingsRowLabel(title: "键盘快捷键", systemImage: "keyboard")
            }
            #endif

            NavigationLink {
                BackupAndMaintenanceSubpage()
            } label: {
                SettingsRowLabel(title: "备份与快照保险箱", systemImage: "archivebox")
            }
        }
        .tint(Theme.monoToggleTint(colorScheme))
    }
}

// MARK: - 1b. Privacy Lock, Smart Daily Reminder & Spotlight Integration

private struct SystemAndPrivacySettingsSection: View {
    @Environment(AppModel.self) private var app
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        @Bindable var prefs = app.preferences
        @Bindable var lock = app.biometricLock
        let reminders = app.reminders

        Section {
            Toggle(
                isOn: Binding(
                    get: { lock.isEnabled },
                    set: { target in
                        Task { await lock.setEnabled(target) }
                    }
                )
            ) {
                SettingsRowLabel(
                    title: "\(lock.biometryDisplayName)隐私锁",
                    systemImage: lock.biometrySymbolName
                )
            }

            if lock.isEnabled {
                Picker(selection: $lock.lockDelay) {
                    ForEach(BiometricLockController.LockDelay.allCases) { delay in
                        Text(delay.title).tag(delay)
                    }
                } label: {
                    SettingsRowLabel(title: "自动锁定时机", systemImage: "lock.rotation")
                }

                Button {
                    lock.lockNow()
                } label: {
                    SettingsRowLabel(title: "立即锁定 Memtree", systemImage: "lock")
                }
                .buttonStyle(.plain)
            }

            if let err = lock.errorMessage, !err.isEmpty {
                Text(err)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            Toggle(
                isOn: Binding(
                    get: { reminders.isEnabled },
                    set: { target in
                        Task { await reminders.setEnabled(target, dueCount: app.totalDue) }
                    }
                )
            ) {
                SettingsRowLabel(title: "每日智能复习提醒", systemImage: "bell.badge")
            }

            if reminders.isEnabled {
                DatePicker(
                    selection: Binding(
                        get: { reminders.timeDate },
                        set: { newTime in
                            reminders.timeDate = newTime
                            reminders.reschedule(dueCount: app.totalDue)
                        }
                    ),
                    displayedComponents: .hourAndMinute
                ) {
                    SettingsRowLabel(title: "每日提醒时间", systemImage: "clock")
                }
            }

            if reminders.authorizationDenied {
                Text("系统通知权限未开启，请在系统设置中允许 Memtree 发送本地通知。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Toggle(isOn: $prefs.enableSpotlightIndexing) {
                SettingsRowLabel(title: "Spotlight 系统聚焦搜索索引", systemImage: "magnifyingglass")
            }
            .onChange(of: prefs.enableSpotlightIndexing) { _, _ in
                app.refreshSpotlightIndex()
            }
        } header: {
            Text("隐私与提醒")
        } footer: {
            Text("智能提醒仅在本地运行，当日复习清零后自动顺延至次日不打扰。")
        }
        .tint(Theme.monoToggleTint(colorScheme))
    }
}

// MARK: - 2. Unified Sync Entry (WebDAV 坚果云 & iCloud)

private struct CloudSyncOverviewSection: View {
    @Environment(AppModel.self) private var app
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Section {
            NavigationLink {
                SyncCenterSubpage()
            } label: {
                HStack {
                    SettingsRowLabel(title: "同步", systemImage: "arrow.triangle.2.circlepath")
                    Spacer()
                    Text(app.activeSyncSummaryLabel)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        } header: {
            Text("多端同步")
        } footer: {
            Text("支持坚果云 WebDAV、iCloud 与同局域网实时直连同步。")
        }
        .tint(Theme.monoToggleTint(colorScheme))
    }
}

// MARK: - Backup, Automatic Rolling Snapshots Vault & Maintenance Subpage

private struct BackupAndMaintenanceSubpage: View {
    @Environment(AppModel.self) private var app
    @Environment(\.colorScheme) private var colorScheme
    @State private var confirmSample = false
    @State private var pendingRollbackItem: LocalSnapshotItem?

    var body: some View {
        @Bindable var snapshots = app.snapshots
        Form {
            Section {
                Toggle(isOn: $snapshots.autoDailyEnabled) {
                    SettingsRowLabel(title: "每日启动自动创建快照", systemImage: "clock.arrow.2.circlepath")
                }

                Button {
                    guard let db = app.database else { return }
                    app.perform {
                        _ = try snapshots.createSnapshot(database: db, tag: "manual")
                        app.info("已创建新的本地全库快照")
                    }
                } label: {
                    SettingsRowLabel(title: "立即创建本地全库快照", systemImage: "plus.square.on.square")
                }
                .buttonStyle(.plain)

                if snapshots.snapshots.isEmpty {
                    Text("暂无本地快照记录")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(snapshots.snapshots) { item in
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.createdAt.formatted(date: .abbreviated, time: .standard))
                                    .font(.subheadline.weight(.medium))
                                    .monospacedDigit()
                                Text("\(item.tagLabel) · \(ByteCountFormatter.string(fromByteCount: item.sizeBytes, countStyle: .file))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            ShareLink(item: item.url) {
                                Image(systemName: "square.and.arrow.up")
                                    .font(.subheadline)
                            }
                            .buttonStyle(.plain)
                            .help("分享或导出此快照文件")

                            Button("回滚") {
                                pendingRollbackItem = item
                            }
                            .nativeGlassButton()
                            .controlSize(.small)
                        }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                snapshots.deleteSnapshot(item)
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                        .contextMenu {
                            Button("回滚到此时间点") {
                                pendingRollbackItem = item
                            }
                            ShareLink(item: item.url) {
                                Label("导出快照文件", systemImage: "square.and.arrow.up")
                            }
                            Divider()
                            Button("删除此快照", role: .destructive) {
                                snapshots.deleteSnapshot(item)
                            }
                        }
                    }
                }
            } header: {
                Text("本地自动滚动快照保险箱（保留最近 \(LocalSnapshotManager.maxRetainedSnapshots) 份）")
            } footer: {
                Text("快照完整保存文件夹、导图节点树、XMind 标注、闪卡排期与复习流水；回滚前会自动保存一份保护快照，确保零数据丢失。")
            }

            Section {
                Button {
                    app.transfer.beginExport(documentIDs: app.library.documents.compactMap(\.id))
                } label: {
                    SettingsRowLabel(title: "导出全库 Anki 备份 (.apkg)…", systemImage: "externaldrive.badge.timemachine")
                }
                .buttonStyle(.plain)
                .disabled(app.library.documents.isEmpty)

                Button {
                    app.transfer.beginImport(into: nil)
                } label: {
                    SettingsRowLabel(title: "从备份或 Anki 牌组恢复 (.apkg)…", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.plain)

                Button {
                    confirmSample = true
                } label: {
                    SettingsRowLabel(title: "重新添加内置示例导图", systemImage: "sparkles.rectangle.stack")
                }
                .buttonStyle(.plain)

                #if os(macOS)
                Button {
                    if let dir = try? AppPaths.databaseDirectory() {
                        NSWorkspace.shared.activateFileViewerSelecting([dir])
                    }
                } label: {
                    SettingsRowLabel(title: "在访达中显示本地数据库目录", systemImage: "folder")
                }
                .buttonStyle(.plain)
                #endif
            } header: {
                Text("Anki 全库备份与维护")
            } footer: {
                Text("所有导图节点、闪卡与复习历史 100% 存储在设备本地 SQLite 数据库（Schema v\(MindAnkiCoreInfo.schemaVersion)）中。")
            }
        }
        .formStyle(.grouped)
        .tint(Theme.monoToggleTint(colorScheme))
        .navigationTitle("备份与快照保险箱")
        .onAppear {
            snapshots.refreshList()
        }
        .confirmationDialog("在「示例」文件夹中重新添加示例导图文档？", isPresented: $confirmSample, titleVisibility: .visible) {
            Button("添加") {
                app.perform {
                    try app.database?.writer.write { db in try SampleLibrary.install(db) }
                    app.info("已添加示例导图")
                }
            }
        }
        .confirmationDialog(
            "确认将全库回滚到所选快照时间点？",
            isPresented: Binding(
                get: { pendingRollbackItem != nil },
                set: { if !$0 { pendingRollbackItem = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let item = pendingRollbackItem {
                Button("回滚全库（自动创建回滚前保护点）", role: .destructive) {
                    pendingRollbackItem = nil
                    guard let db = app.database else { return }
                    app.perform {
                        try snapshots.restoreSnapshot(item, into: db)
                        app.reloadSettings()
                        app.refreshSpotlightIndex()
                        app.info("已成功回滚至 \(item.createdAt.formatted(date: .abbreviated, time: .shortened)) 快照")
                    }
                }
            }
        }
    }
}

// MARK: - Keyboard Shortcuts & System App Intents Subpage

private struct ShortcutsGuideSubpage: View {
    private let items: [(String, String, String)] = [
        ("切换四个主页面", "square.grid.2x2", "⌘1 · ⌘2 · ⌘3 · ⌘4"),
        ("新建思维导图", "doc.badge.plus", "⌘N"),
        ("多步撤销 / 重做（含恢复已删分支与闪卡）", "arrow.uturn.backward", "⌘Z / ⇧⌘Z"),
        ("导图内实时搜索定位", "magnifyingglass", "⌘F"),
        ("添加子主题 / 同级主题", "arrow.turn.down.right", "Tab / Return"),
        ("节点一键制卡（含下属分支）", "rectangle.stack.badge.plus", "⌘K"),
        ("选中文字挖空", "rectangle.dashed", "⌘⇧C"),
        ("节点内直接编辑备注", "note.text", "⇧Return"),
        ("节点折叠 / 展开", "chevron.down.circle", "⌘."),
        ("标记节点完成", "checkmark.circle", "⌘Return"),
        ("复习翻面 / 逐条揭晓分支 / 评为「一般」", "space", "Space"),
        ("复习选择「困难 / 一般 / 简单」", "1.circle", "1 / 2 / 3"),
        ("复习离线语音朗读", "speaker.wave.2", "V"),
        ("复习中收藏 / 标为熟悉", "star", "S / F"),
        ("复习中展开导图脉络 / 编辑", "point.3.connected.trianglepath.dotted", "M / E"),
    ]

    var body: some View {
        Form {
            Section("Mac 与 iPad 妙控键盘") {
                ForEach(items, id: \.0) { label, icon, keys in
                    LabeledContent {
                        Text(keys)
                            .font(.callout.monospaced())
                            .foregroundStyle(.secondary)
                    } label: {
                        SettingsRowLabel(title: label, systemImage: icon)
                    }
                }
            }

            Section {
                LabeledContent {
                    Text("Siri / 快捷指令")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } label: {
                    SettingsRowLabel(title: "开始今日卡片复习", systemImage: "play.circle")
                }

                LabeledContent {
                    Text("Siri / 快捷指令")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } label: {
                    SettingsRowLabel(title: "新建思维导图", systemImage: "doc.badge.plus")
                }
            } header: {
                Text("Apple 系统「快捷指令」与 Siri 动作")
            } footer: {
                Text("可在苹果原生「快捷指令」App 中将 Memtree 动作加入自动化或桌面控制组件。")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("键盘快捷键与快捷指令")
    }
}

// MARK: - 3. Sleek Software Version & Direct Update Card

private struct AboutAndUpdateSection: View {
    @Environment(AppModel.self) private var app
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        @Bindable var updater = app.updater
        let softFill = Color.primary.opacity(colorScheme == .dark ? 0.11 : 0.055)

        Section {
            VStack(alignment: .leading, spacing: 14) {
                // Top Header Row: Icon + Title/Version + Right Pill Check Button
                HStack(alignment: .center, spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(softFill)
                            .frame(width: 40, height: 40)
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(Color.primary)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text("版本更新与安装包下载")
                            .font(.headline.weight(.bold))
                            .lineLimit(1)
                        Text("当前版本 v\(updater.currentVersion.description)")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 8)

                    Button {
                        Task { await updater.check(userInitiated: true) }
                    } label: {
                        HStack(spacing: 5) {
                            if case .checking = updater.state {
                                ProgressView()
                                    .controlSize(.mini)
                            } else {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 12.5, weight: .semibold))
                            }
                            Text("检查更新")
                                .font(.subheadline.weight(.semibold))
                        }
                        .foregroundStyle(Color.primary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(softFill))
                    }
                    .buttonStyle(.plain)
                    .disabled(isBusy(updater.state))
                }

                // Middle Status Row
                statusLine(updater)

                // Release Notes (only when a newer version is available)
                if case .available(let release) = updater.state, !release.notes.isEmpty {
                    ScrollView {
                        Text(LocalizedStringKey(release.notes))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 110)
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(softFill)
                    )
                }

                // Bottom Full-Width Primary Download / Share Button
                primaryDownloadAction(updater, softFill: softFill)
            }
            .padding(.vertical, 6)

            Toggle(isOn: $updater.automaticallyChecks) {
                SettingsRowLabel(title: "自动检查更新", systemImage: "clock.arrow.circlepath")
            }
        } footer: {
            Text("仅在检查更新或手动开启多端同步时发起网络请求，本地知识库默认完全离线保存。")
        }
        .tint(Theme.monoToggleTint(colorScheme))
    }

    private func isBusy(_ state: UpdateChecker.State) -> Bool {
        switch state {
        case .checking, .downloading, .installing: true
        default: false
        }
    }

    private func formatVersionAndSize(_ release: ReleaseInfo) -> String {
        if let size = release.platformPackageSizeText {
            return "v\(release.version.description) · \(size)"
        }
        return "v\(release.version.description)"
    }

    @ViewBuilder
    private func statusLine(_ updater: UpdateChecker) -> some View {
        switch updater.state {
        case .idle:
            HStack(spacing: 8) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(Color.primary)
                Text("点击「检查更新」获取最新版本与安装包")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        case .checking:
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text("正在检查最新版本…")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        case .upToDate(let release):
            let detail = release.map { "（\(formatVersionAndSize($0))）" } ?? "（v\(updater.currentVersion.description)）"
            HStack(spacing: 8) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(Color.primary)
                Text("当前已是最新版本 \(detail)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        case .available(let release):
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.primary)
                Text("发现新版本（\(formatVersionAndSize(release))）")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
            }
        case .downloading(let fraction):
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("正在下载安装包…")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(Int(max(0, min(1, fraction)) * 100))%")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                ProgressView(value: fraction)
                    .tint(.primary)
            }
        case .downloadedIPA(let release, _):
            HStack(spacing: 8) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(.green)
                Text("已下载安装包（\(formatVersionAndSize(release))）")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        case .installing:
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text("正在安装更新，即将自动重启…")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        case .failed(let message):
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(.orange)
                    .padding(.top, 2)
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func primaryDownloadAction(_ updater: UpdateChecker, softFill: Color) -> some View {
        switch updater.state {
        case .downloadedIPA(_, let ipaURL):
            ShareLink(item: ipaURL) {
                HStack(spacing: 7) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 14, weight: .semibold))
                    Text("通过系统分享安装安装包")
                        .font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(Theme.monoOnInk(colorScheme))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Theme.monoInk(colorScheme))
                )
            }
            .buttonStyle(.plain)

        default:
            let hasNewVersion: Bool = {
                if case .available = updater.state { return true }
                return false
            }()
            #if os(macOS)
            let buttonTitle = hasNewVersion ? "立即下载并更新" : "直连下载当前安装包"
            #else
            let buttonTitle = hasNewVersion ? "直连下载新版本 IPA" : "直连下载当前 IPA"
            #endif

            Button {
                Task { await triggerDirectDownload(updater) }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "arrow.down.to.line")
                        .font(.system(size: 14, weight: .semibold))
                    Text(buttonTitle)
                        .font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(hasNewVersion ? Theme.monoOnInk(colorScheme) : Color.primary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(hasNewVersion ? Theme.monoInk(colorScheme) : softFill)
                )
            }
            .buttonStyle(.plain)
            .disabled(isBusy(updater.state))
        }
    }

    private func triggerDirectDownload(_ updater: UpdateChecker) async {
        var targetRelease: ReleaseInfo?
        switch updater.state {
        case .available(let release):
            targetRelease = release
        case .upToDate(let release):
            targetRelease = release
        default:
            await updater.check(userInitiated: true)
            switch updater.state {
            case .available(let release):
                targetRelease = release
            case .upToDate(let release):
                targetRelease = release
            default:
                targetRelease = nil
            }
        }
        guard let release = targetRelease else { return }
        #if os(macOS)
        if case .available = updater.state, release.hasMacArchive {
            await updater.installUpdate(release)
        } else if release.hasMacDiskImage {
            await updater.downloadAndOpenMacDMG(release)
        } else if release.hasMacArchive {
            await updater.installUpdate(release)
        }
        #else
        if release.hasIOSPackage {
            await updater.downloadIOSPackage(release)
        }
        #endif
    }
}

extension CloudSyncController.Status {
    var label: String {
        switch self {
        case .unavailable(let reason): reason
        case .disabled: "未开启"
        case .starting: "正在连接 iCloud…"
        case .syncing: "正在同步…"
        case .idle(let date?): "已同步 · \(date.formatted(.relative(presentation: .named)))"
        case .idle(nil): "已开启"
        case .failed(let message): message
        }
    }

    var isError: Bool {
        if case .failed = self { return true }
        return false
    }
}
