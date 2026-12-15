// Google Drive backup, sync schedule, and cross-device Replay management settings screen.
import BitChordCore
import SwiftUI

/// Opened from Settings → Your data → Google Drive Backup.
/// Manages Google Drive OAuth, automatic backup cadence, synced devices, and device restore.
struct DriveBackupScreen: View {
    @Environment(AppModel.self) private var app
    @State private var manager = DriveBackupManager.shared
    @State private var downloadsBackup = DriveDownloadsBackup.shared
    @State private var deviceToRestore: RemoteDriveDevice?
    @State private var deviceToDelete: RemoteDriveDevice?
    @State private var confirmRestoreDownloads = false
    @State private var confirmDeleteDownloads = false

    var body: some View {
        List {
            driveAccountSection

            if manager.isConnected {
                downloadedSongsSection
                scheduleSection
                syncedDevicesSection
            }
        }
        .settingsGroupList()
        .collectionsListBottomInset()
        .navigationTitle("Google Drive Backup")
        .navigationBarTitleDisplayMode(.large)
        .modifier(DriveBackupAlertsModifier(
            deviceToRestore: $deviceToRestore,
            deviceToDelete: $deviceToDelete,
            confirmRestoreDownloads: $confirmRestoreDownloads,
            confirmDeleteDownloads: $confirmDeleteDownloads,
            manager: manager,
            downloadsBackup: downloadsBackup
        ))
        .task(id: "\(manager.isConnected)|\(manager.hasDownloadsFileScope)") {
            await downloadsBackup.refreshRemoteSummary()
        }
    }

    @ViewBuilder
    private var driveAccountSection: some View {
        SettingsGroup(header: "Google Drive", topSpacing: 8) {
            if manager.isConnected {
                LabeledContent("Google Account", value: manager.accountEmail ?? "")
                if let lastSyncAt = manager.lastSyncAt {
                    LabeledContent("Last Synced", value: lastSyncAt.formatted(date: .abbreviated, time: .shortened))
                }
                if let status = manager.statusText ?? (downloadsBackup.isRunning ? downloadsBackup.statusText : nil) {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text(status)
                            .foregroundStyle(.secondary)
                    }
                }
                Button {
                    Task { await manager.syncNow(stats: app.replayStats, downloadLibrary: app.downloadLibrary) }
                } label: {
                    Label("Back Up & Sync Now", systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(manager.isSyncing || downloadsBackup.isRunning)

                Button("Disconnect Google Drive", role: .destructive) {
                    Task { await manager.disconnect(stats: app.replayStats) }
                }
                .disabled(manager.isSyncing || downloadsBackup.isRunning)
            } else {
                Text("Back up your listening stats (hidden app folder) and downloaded songs (My Drive › BitChord Backups) to your Google Drive.")
                    .font(AppFont.text(.subheadline))
                    .foregroundStyle(.secondary)

                if let status = manager.statusText ?? (downloadsBackup.isRunning ? downloadsBackup.statusText : nil) {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text(status)
                            .foregroundStyle(.secondary)
                    }
                }

                Button {
                    Task { await manager.connect(stats: app.replayStats) }
                } label: {
                    Label("Connect Google Drive", systemImage: "icloud.and.arrow.up")
                }
                .disabled(manager.isSyncing || !DriveAuthSession.isConfigured)

                if !DriveAuthSession.isConfigured {
                    Text("Google Drive backup isn't available in this build.")
                        .font(AppFont.text(.footnote))
                        .foregroundStyle(.secondary)
                }
            }

            if let err = manager.lastError {
                Text(err)
                    .font(AppFont.text(.footnote))
                    .foregroundStyle(.red)
            }
        }
    }

    @ViewBuilder
    private var scheduleSection: some View {
        SettingsGroup(header: "Schedule & Device") {
            Picker("Automatic Sync", selection: Binding(
                get: { manager.frequency },
                set: { manager.setFrequency($0) }
            )) {
                ForEach(BackupFrequency.allCases) { freq in
                    Text(freq.label).tag(freq)
                }
            }
            Toggle("Sync Over Cellular", isOn: Binding(
                get: { manager.overCellular },
                set: { manager.setOverCellular($0) }
            ))
            .tint(AppTheme.switchTint)
            TextField("This Device Name", text: Binding(
                get: { manager.deviceName },
                set: { manager.setDeviceName($0) }
            ))
        }
    }

    @ViewBuilder
    private var syncedDevicesSection: some View {
        SettingsGroup(
            header: "Synced Devices (\(manager.devices.count))",
            footer: "Listening history from all synced Android and iOS devices is merged automatically into Replay without double-counting."
        ) {
            if manager.devices.isEmpty {
                Text("No synced devices yet. Tap Back Up & Sync Now to upload this device.")
                    .font(AppFont.text(.subheadline))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(manager.devices) { device in
                    syncedDeviceRow(device)
                }
            }
        }
    }

    private func syncedDeviceRow(_ device: RemoteDriveDevice) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(device.name)
                    .font(AppFont.text(.headline))
                if device.deviceId == manager.deviceId {
                    Text("This Device")
                        .font(AppFont.text(.caption2, weight: .bold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.accentColor.opacity(0.18), in: Capsule())
                }
                Spacer()
                Text(ByteCountFormatter.string(fromByteCount: device.sizeBytes, countStyle: .file))
                    .font(AppFont.text(.caption))
                    .foregroundStyle(.secondary)
            }
            Text("\(device.monthCount) months · Updated \(device.updatedAt.formatted(date: .abbreviated, time: .shortened))")
                .font(AppFont.text(.caption))
                .foregroundStyle(.secondary)
            if device.deviceId != manager.deviceId {
                HStack(spacing: 16) {
                    Button("Restore as This Device") {
                        deviceToRestore = device
                    }
                    .font(AppFont.text(.caption, weight: .semibold))
                    .buttonStyle(.borderless)
                    .disabled(manager.isSyncing)
                    Button("Remove", role: .destructive) {
                        deviceToDelete = device
                    }
                    .font(AppFont.text(.caption))
                    .buttonStyle(.borderless)
                    .disabled(manager.isSyncing)
                }
                .padding(.top, 2)
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var downloadedSongsSection: some View {
        let pending = downloadsBackup.pendingSummary(library: app.downloadLibrary)
        SettingsGroup(
            header: "Downloaded Songs Backup",
            footer: "Saves BitChord downloaded audio files, covers, and release metadata in My Drive › BitChord Backups › Downloads (excludes imported Local Music). Deleting songs on this device keeps your Drive backup intact."
        ) {
            LabeledContent("Drive Folder", value: "BitChord Backups › Downloads")

            if !manager.hasDownloadsFileScope {
                Text("Grant folder access to back up and restore downloaded audio files in your Google Drive.")
                    .font(AppFont.text(.footnote))
                    .foregroundStyle(.secondary)
                Button {
                    Task {
                        if await manager.authorizeDownloadsFolderAccess() {
                            await downloadsBackup.refreshRemoteSummary()
                        }
                    }
                } label: {
                    Label("Grant Downloads Folder Access", systemImage: "folder.badge.plus")
                }
                .disabled(manager.isSyncing || downloadsBackup.isRunning)
            } else {
                if let summary = downloadsBackup.remoteSummary {
                    let sizeText = ByteCountFormatter.string(fromByteCount: summary.totalBytes, countStyle: .file)
                    LabeledContent(
                        "Backed Up in Drive",
                        value: "\(summary.trackCount) song\(summary.trackCount == 1 ? "" : "s") · \(sizeText)"
                    )
                }

                if pending.pendingTrackCount > 0 {
                    let pendingSize = ByteCountFormatter.string(fromByteCount: pending.pendingBytes, countStyle: .file)
                    LabeledContent(
                        "Ready to Back Up",
                        value: "\(pending.pendingTrackCount) song\(pending.pendingTrackCount == 1 ? "" : "s") · \(pendingSize)"
                    )
                } else if pending.totalLocalTracks > 0 {
                    LabeledContent(
                        "On Device",
                        value: "\(pending.totalLocalTracks) song\(pending.totalLocalTracks == 1 ? "" : "s") up to date"
                    )
                }

                if let lastBackup = downloadsBackup.lastBackupAt {
                    LabeledContent("Last Songs Backup", value: lastBackup.formatted(date: .abbreviated, time: .shortened))
                }

                Toggle("Auto-Back Up Downloads", isOn: Binding(
                    get: { downloadsBackup.autoBackupEnabled },
                    set: { downloadsBackup.setAutoBackup($0) }
                ))
                .tint(AppTheme.switchTint)
                .disabled(downloadsBackup.isRunning)

                if downloadsBackup.isRunning {
                    VStack(alignment: .leading, spacing: 8) {
                        if let fraction = downloadsBackup.progressFraction {
                            ProgressView(value: fraction)
                                .tint(Color.accentColor)
                        } else {
                            ProgressView()
                        }
                        HStack {
                            Text(downloadsBackup.statusText ?? "Working…")
                                .font(AppFont.text(.caption))
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                            Spacer()
                            Button("Cancel", role: .cancel) {
                                downloadsBackup.cancelActiveOperation()
                            }
                            .font(AppFont.text(.caption, weight: .semibold))
                            .disabled(downloadsBackup.isCancelling)
                        }
                    }
                    .padding(.vertical, 4)
                } else if let status = downloadsBackup.statusText {
                    Text(status)
                        .font(AppFont.text(.caption))
                        .foregroundStyle(.secondary)
                }

                let missingCount = downloadsBackup.missingFromDeviceCount(library: app.downloadLibrary)

                if pending.pendingTrackCount > 0 {
                    Button {
                        Task { await downloadsBackup.backUpDownloads(library: app.downloadLibrary) }
                    } label: {
                        Label("Back Up Now (\(pending.pendingTrackCount) Pending)", systemImage: "icloud.and.arrow.up")
                    }
                    .disabled(downloadsBackup.isRunning || manager.isSyncing)
                } else if pending.totalLocalTracks == 0 {
                    Text("No downloaded songs on device")
                        .font(AppFont.text(.subheadline))
                        .foregroundStyle(.secondary)
                }

                if missingCount > 0 {
                    Button {
                        confirmRestoreDownloads = true
                    } label: {
                        Label(
                            "Restore Downloaded Songs (\(missingCount) Missing)",
                            systemImage: "icloud.and.arrow.down"
                        )
                    }
                    .disabled(downloadsBackup.isRunning || manager.isSyncing)
                }

                if (downloadsBackup.remoteSummary?.trackCount ?? 0) > 0 {
                    Button("Delete Downloads Backup", role: .destructive) {
                        confirmDeleteDownloads = true
                    }
                    .disabled(downloadsBackup.isRunning || manager.isSyncing)
                }
            }

            if let err = downloadsBackup.lastError {
                Text(err)
                    .font(AppFont.text(.footnote))
                    .foregroundStyle(.red)
            }
        }
    }
}

private struct DriveBackupAlertsModifier: ViewModifier {
    @Environment(AppModel.self) private var app
    @Binding var deviceToRestore: RemoteDriveDevice?
    @Binding var deviceToDelete: RemoteDriveDevice?
    @Binding var confirmRestoreDownloads: Bool
    @Binding var confirmDeleteDownloads: Bool
    let manager: DriveBackupManager
    let downloadsBackup: DriveDownloadsBackup

    func body(content: Content) -> some View {
        content
            .alert("Restore Device?", isPresented: Binding(
                get: { deviceToRestore != nil },
                set: { if !$0 { deviceToRestore = nil } }
            )) {
                Button("Cancel", role: .cancel) { deviceToRestore = nil }
                Button("Restore") {
                    if let dev = deviceToRestore {
                        Task { await manager.restore(device: dev, stats: app.replayStats) }
                    }
                    deviceToRestore = nil
                }
            } message: {
                let name = deviceToRestore?.name ?? "this device"
                Text("This replaces local Replay history with \(name)'s backup and adopts its device partition.")
            }
            .alert("Remove Device Backup?", isPresented: Binding(
                get: { deviceToDelete != nil },
                set: { if !$0 { deviceToDelete = nil } }
            )) {
                Button("Cancel", role: .cancel) { deviceToDelete = nil }
                Button("Remove", role: .destructive) {
                    if let dev = deviceToDelete {
                        Task { await manager.deleteRemoteDevice(dev) }
                    }
                    deviceToDelete = nil
                }
            } message: {
                let name = deviceToDelete?.name ?? "the device"
                Text("This permanently deletes \(name)'s backup files from your Google Drive.")
            }
            .alert("Restore Downloaded Songs?", isPresented: $confirmRestoreDownloads) {
                Button("Cancel", role: .cancel) {}
                Button("Restore") {
                    Task { await downloadsBackup.restoreDownloads(library: app.downloadLibrary) }
                }
            } message: {
                Text("Downloads missing songs from My Drive › BitChord Backups › Downloads onto this device without overwriting songs you already have.")
            }
            .alert("Delete Downloads Backup?", isPresented: $confirmDeleteDownloads) {
                Button("Cancel", role: .cancel) {}
                Button("Delete", role: .destructive) {
                    Task { await downloadsBackup.deleteRemoteDownloadsBackup() }
                }
            } message: {
                Text("Permanently removes your backed-up song files from My Drive › BitChord Backups › Downloads. Songs currently saved on this device won't be deleted.")
            }
            .alert("Google Drive Error", isPresented: Binding(
                get: { manager.lastError != nil },
                set: { if !$0 { manager.lastError = nil } }
            )) {
                Button("OK", role: .cancel) { manager.lastError = nil }
            } message: {
                Text(manager.lastError ?? "")
            }
    }
}
