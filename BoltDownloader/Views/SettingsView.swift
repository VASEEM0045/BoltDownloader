import SwiftUI
import UniformTypeIdentifiers

private enum StudioPickerMode {
    case usbFolder
    case browserRestoreJSON
    case downloadsExportFolder
    case downloadsRestoreFolder

    var allowedTypes: [UTType] {
        switch self {
        case .browserRestoreJSON:
            return [.json]
        case .usbFolder, .downloadsExportFolder, .downloadsRestoreFolder:
            return [.folder]
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @EnvironmentObject private var coordinator: DownloadCoordinator
    @EnvironmentObject private var settings: AppSettings
    @StateObject private var browser = BoltBrowserStore.shared
    @State private var showingFilePicker = false
    @State private var activePickerMode: StudioPickerMode = .usbFolder
    @State private var showingBrowserBackupExporter = false
    @State private var browserBackupDoc = BoltJSONBackupDocument()
    @State private var backupAlertTitle = "Backup & Restore"
    @State private var backupAlertMessage: String?
    @State private var copiedShortcutHint: String?
    @State private var appCacheBytes: Int64 = 0
    @State private var resumeTempBytes: Int64 = 0
    @State private var isClearingCache = false
    @State private var confirmingTempClear = false

    private let themeColumns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]

    private var completedVaultCount: Int {
        coordinator.items.filter { $0.state == .completed && $0.localRelativePath != nil }.count
    }

    private var completedVaultBytes: Int64 {
        coordinator.items
            .filter { $0.state == .completed && $0.localRelativePath != nil }
            .reduce(0) { $0 + $1.totalBytes }
    }

    var body: some View {
        let tokens = themeManager.tokens

        NavigationStack {
            ZStack {
                tokens.background.ignoresSafeArea()

                ScrollView {
                    VStack(spacing: 16) {
                        // Vault Moved into Studio
                        NavigationLink {
                            VaultView(embedNavigationStack: false)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "externaldrive.fill.badge.checkmark")
                                    .font(.title2)
                                    .foregroundStyle(tokens.accent)
                                    .frame(width: 44, height: 44)
                                    .background(tokens.accent.opacity(0.15))
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                                VStack(alignment: .leading, spacing: 3) {
                                    Text("APFS Vault & USB Storage")
                                        .font(.subheadline.weight(.bold))
                                        .foregroundStyle(tokens.textPrimary)
                                    Text("\(completedVaultCount) file\(completedVaultCount == 1 ? "" : "s") · \(ByteCountFormatter.string(fromByteCount: completedVaultBytes, countStyle: .file)) · Play, Share & USB Export")
                                        .font(.caption)
                                        .foregroundStyle(tokens.textSecondary)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                }

                                Spacer()

                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(tokens.textSecondary)
                            }
                            .padding(14)
                            .boltCard(tokens)
                        }
                        // Multi-Theme Studio
                        VStack(alignment: .leading, spacing: 12) {
                            Text("MULTI-THEME STUDIO")
                                .font(.caption.weight(.bold))
                                .tracking(1.0)
                                .foregroundStyle(tokens.textSecondary)

                            LazyVGrid(columns: themeColumns, spacing: 10) {
                                ForEach(BoltThemeID.allCases) { themeID in
                                    themePreviewCard(themeID, activeTokens: tokens)
                                }
                            }

                            Divider().overlay(tokens.border)

                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text("APP FONT & DISPLAY SIZE")
                                        .font(.caption2.weight(.bold))
                                        .tracking(0.9)
                                        .foregroundStyle(tokens.textSecondary)
                                    Spacer()
                                    Text(themeManager.fontScale.rawValue)
                                        .font(tokens.telemetryFont(size: 11, weight: .bold))
                                        .foregroundStyle(tokens.accent)
                                }

                                Picker("Font Size", selection: $themeManager.fontScale) {
                                    ForEach(AppFontScale.allCases) { scale in
                                        Text(scale.rawValue).tag(scale)
                                    }
                                }
                                .pickerStyle(.segmented)

                                Text("Preview: Download speed & titles scale across the whole app.")
                                    .font(.caption)
                                    .foregroundStyle(tokens.textSecondary)
                            }
                        }
                        .padding(14)
                        .boltCard(tokens)

                        // Multi-Part & Boost
                        VStack(alignment: .leading, spacing: 12) {
                            Text("MULTI-PART, BOOST & CONCURRENCY")
                                .font(.caption.weight(.bold))
                                .tracking(1.0)
                                .foregroundStyle(tokens.textSecondary)

                            Stepper(value: $settings.downloadPartsCount, in: 1...32) {
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack {
                                        Text("File Split Parts")
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(tokens.textPrimary)
                                        Spacer()
                                        Text("\(settings.downloadPartsCount) parts")
                                            .font(tokens.telemetryFont(size: 14, weight: .bold))
                                            .foregroundStyle(tokens.accent)
                                    }
                                    Text("Number of range parts per HTTP download (1–32)")
                                        .font(.caption2)
                                        .foregroundStyle(tokens.textSecondary)
                                }
                            }

                            Stepper(value: $settings.maxConcurrentDownloads, in: 1...5) {
                                HStack {
                                    Text("Concurrent HTTP Downloads")
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(tokens.textPrimary)
                                    Spacer()
                                    Text("\(settings.maxConcurrentDownloads)")
                                        .font(tokens.telemetryFont(size: 15, weight: .bold))
                                        .foregroundStyle(tokens.accent)
                                }
                            }

                            Picker("Speed Unit", selection: $settings.speedUnit) {
                                ForEach(SpeedUnit.allCases) { unit in
                                    Text(unit.rawValue).tag(unit)
                                }
                            }
                            .pickerStyle(.segmented)

                            Toggle("Dual-Radio Boost by Default", isOn: $settings.dualBoostByDefault)
                                .tint(tokens.accent)
                                .foregroundStyle(tokens.textPrimary)

                            Stepper(value: $settings.wifiParallelStreams, in: 1...8) {
                                HStack {
                                    Text("Wi-Fi Streams")
                                        .font(.subheadline)
                                        .foregroundStyle(tokens.textPrimary)
                                    Spacer()
                                    Text("\(settings.wifiParallelStreams)")
                                        .font(tokens.telemetryFont(size: 14, weight: .bold))
                                        .foregroundStyle(tokens.wifiAccent)
                                }
                            }

                            Stepper(value: $settings.cellularParallelStreams, in: 1...4) {
                                HStack {
                                    Text("Cellular Streams")
                                        .font(.subheadline)
                                        .foregroundStyle(tokens.textPrimary)
                                    Spacer()
                                    Text("\(settings.cellularParallelStreams)")
                                        .font(tokens.telemetryFont(size: 14, weight: .bold))
                                        .foregroundStyle(tokens.cellularAccent)
                                }
                            }

                            Divider().overlay(tokens.border)

                            Toggle(isOn: $settings.disableTorrentSeedingPermanently) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Disable Torrent Seeding Permanently")
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(tokens.textPrimary)
                                    Text("Strict download-only rule: finished torrents immediately stop and never seed")
                                        .font(.caption2)
                                        .foregroundStyle(tokens.textSecondary)
                                }
                            }
                            .tint(tokens.success)
                            .onChange(of: settings.disableTorrentSeedingPermanently) { _, newValue in
                                coordinator.setDisableTorrentSeeding(newValue)
                            }
                        }
                        .padding(14)
                        .boltCard(tokens)

                        // Browser, User-Agent Spoofing & USB Storage
                        VStack(alignment: .leading, spacing: 12) {
                            Text("STRICT USER-AGENT & BROWSER TWEAKS")
                                .font(.caption.weight(.bold))
                                .tracking(1.0)
                                .foregroundStyle(tokens.textSecondary)

                            Toggle("Strict User-Agent Enforcement", isOn: $settings.strictUserAgentEnforcement)
                                .tint(tokens.accent)
                                .foregroundStyle(tokens.textPrimary)

                            Text("Enforces the selected User-Agent on Browser WebView, JS navigator properties, file probe, and HTTP download chunks.")
                                .font(.caption2)
                                .foregroundStyle(tokens.textSecondary)

                            HStack {
                                Text("Browser Identity")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(tokens.textPrimary)
                                Spacer()
                                Picker("Browser Identity", selection: $settings.userAgentPreset) {
                                    ForEach(BrowserUserAgentPreset.allCases) { preset in
                                        Text(preset.rawValue).tag(preset)
                                    }
                                }
                                .pickerStyle(.menu)
                            }

                            if settings.userAgentPreset == .custom {
                                TextField("Enter custom User-Agent string", text: $settings.customUserAgentString, axis: .vertical)
                                    .lineLimit(2...4)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .font(tokens.telemetryFont(size: 11, weight: .regular))
                                    .foregroundStyle(tokens.textPrimary)
                                    .padding(10)
                                    .boltCard(tokens, elevated: true)
                            }

                            Text(settings.effectiveUserAgent)
                                .font(tokens.telemetryFont(size: 10, weight: .regular))
                                .foregroundStyle(tokens.textSecondary)
                                .lineLimit(2)

                            Divider().overlay(tokens.border)

                            Toggle("AdGuard Content Blocker", isOn: $settings.adGuardEnabled)
                                .tint(tokens.accent)
                                .foregroundStyle(tokens.textPrimary)

                            Divider().overlay(tokens.border)

                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Default USB-C / Files Destination")
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(tokens.textPrimary)
                                    Text(settings.usbExportFolderName ?? "Not selected yet")
                                        .font(.caption)
                                        .foregroundStyle(tokens.textSecondary)
                                }
                                Spacer()
                                Button("Choose") {
                                    openPicker(.usbFolder)
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                        .padding(14)
                        .boltCard(tokens)

                        // iOS Shortcuts & URL Scheme API
                        VStack(alignment: .leading, spacing: 10) {
                            Text("IOS SHORTCUTS & URL SCHEME API")
                                .font(.caption.weight(.bold))
                                .tracking(1.0)
                                .foregroundStyle(tokens.textSecondary)

                            Text("Trigger Bolt from Apple Shortcuts (native AppIntents actions + URL scheme / x-callback-url):")
                                .font(.caption2)
                                .foregroundStyle(tokens.textSecondary)

                            ForEach([
                                ("Download URL", "bolt://download?url=https://example.com/file.zip&boost=true"),
                                ("Open Browser", "bolt://browser?url=https://duckduckgo.com"),
                                ("Pause All", "bolt://pause-all"),
                                ("Resume All", "bolt://resume-all")
                            ], id: \.0) { label, scheme in
                                HStack(spacing: 8) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(label)
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(tokens.textPrimary)
                                        Text(scheme)
                                            .font(tokens.telemetryFont(size: 10, weight: .regular))
                                            .foregroundStyle(tokens.textSecondary)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    Button {
                                        UIPasteboard.general.string = scheme
                                        copiedShortcutHint = label
                                    } label: {
                                        Text(copiedShortcutHint == label ? "Copied" : "Copy")
                                            .font(.caption2.weight(.bold))
                                    }
                                    .buttonStyle(.bordered)
                                }
                            }
                        }
                        .padding(14)
                        .boltCard(tokens)

                        // Clear App Cache & Resume Temp Data
                        VStack(alignment: .leading, spacing: 12) {
                            Text("STORAGE CACHE & RESUME TEMP DATA")
                                .font(.caption.weight(.bold))
                                .tracking(1.0)
                                .foregroundStyle(tokens.textSecondary)

                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("App & Browser Cache")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(tokens.textPrimary)
                                    Text("\(ByteCountFormatter.string(fromByteCount: appCacheBytes, countStyle: .file)) · WebKit & HTTP cache")
                                        .font(.caption2)
                                        .foregroundStyle(tokens.textSecondary)
                                }
                                Spacer()
                                Button {
                                    isClearingCache = true
                                    Task {
                                        _ = await coordinator.clearAppCache()
                                        refreshStorageStats()
                                        isClearingCache = false
                                    }
                                } label: {
                                    if isClearingCache {
                                        ProgressView().scaleEffect(0.8)
                                    } else {
                                        Text("Clear Cache")
                                            .font(.caption.weight(.bold))
                                    }
                                }
                                .buttonStyle(.bordered)
                                .tint(tokens.accent)
                                .disabled(isClearingCache)
                            }

                            Divider().overlay(tokens.border)

                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Resume Temp Data")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(tokens.textPrimary)
                                    Text("\(ByteCountFormatter.string(fromByteCount: resumeTempBytes, countStyle: .file)) · Bolt Downloader/Chunks & .fastresume")
                                        .font(.caption2)
                                        .foregroundStyle(tokens.textSecondary)
                                }
                                Spacer()
                                Button(role: .destructive) {
                                    confirmingTempClear = true
                                } label: {
                                    Text("Clear Temp")
                                        .font(.caption.weight(.bold))
                                }
                                .buttonStyle(.bordered)
                                .tint(tokens.danger)
                            }
                        }
                        .padding(14)
                        .boltCard(tokens)

                        // Backup & Restore to Apple Files App
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Text("BACKUP & RESTORE (FILES APP)")
                                    .font(.caption.weight(.bold))
                                    .tracking(1.0)
                                    .foregroundStyle(tokens.textSecondary)
                                Spacer()
                                if coordinator.isBackupInProgress {
                                    ProgressView()
                                        .scaleEffect(0.8)
                                }
                            }

                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("Bookmarks & Browser History")
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(tokens.textPrimary)
                                        Text("\(browser.bookmarks.count) bookmarks · \(browser.history.count) history entries")
                                            .font(.caption2)
                                            .foregroundStyle(tokens.textSecondary)
                                    }
                                    Spacer()
                                }

                                HStack(spacing: 10) {
                                    Button {
                                        if let data = browser.makeBrowserBackupData() {
                                            browserBackupDoc = BoltJSONBackupDocument(data: data)
                                            showingBrowserBackupExporter = true
                                        }
                                    } label: {
                                        Label("Export JSON", systemImage: "square.and.arrow.up")
                                            .font(.caption.weight(.bold))
                                            .frame(maxWidth: .infinity)
                                    }
                                    .buttonStyle(.bordered)
                                    .tint(tokens.accent)

                                    Button {
                                        openPicker(.browserRestoreJSON)
                                    } label: {
                                        Label("Restore JSON", systemImage: "square.and.arrow.down")
                                            .font(.caption.weight(.bold))
                                            .frame(maxWidth: .infinity)
                                    }
                                    .buttonStyle(.bordered)
                                    .tint(tokens.success)
                                }
                            }

                            Divider().overlay(tokens.border)

                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("Downloaded Files & Task Data")
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(tokens.textPrimary)
                                        Text("\(coordinator.items.count) tasks · Exports Vault files, Torrents & metadata to Files folder")
                                            .font(.caption2)
                                            .foregroundStyle(tokens.textSecondary)
                                    }
                                    Spacer()
                                }

                                HStack(spacing: 10) {
                                    Button {
                                        openPicker(.downloadsExportFolder)
                                    } label: {
                                        Label("Export Data", systemImage: "folder.badge.plus")
                                            .font(.caption.weight(.bold))
                                            .frame(maxWidth: .infinity)
                                    }
                                    .buttonStyle(.bordered)
                                    .tint(tokens.accent)
                                    .disabled(coordinator.isBackupInProgress)

                                    Button {
                                        openPicker(.downloadsRestoreFolder)
                                    } label: {
                                        Label("Restore Data", systemImage: "arrow.clockwise.circle")
                                            .font(.caption.weight(.bold))
                                            .frame(maxWidth: .infinity)
                                    }
                                    .buttonStyle(.bordered)
                                    .tint(tokens.success)
                                    .disabled(coordinator.isBackupInProgress)
                                }
                            }
                        }
                        .padding(14)
                        .boltCard(tokens)

                        Text("Bolt Downloader v1.0.0 · Strict iOS 17.0+ · TrollStore Build")
                            .font(tokens.telemetryFont(size: 11, weight: .medium))
                            .foregroundStyle(tokens.textSecondary)
                            .padding(.top, 4)
                    }
                    .padding(16)
                }
            }
            .navigationTitle("Theme Studio & Settings")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { refreshStorageStats() }
            .confirmationDialog(
                "Clear Resume Temp Data?",
                isPresented: $confirmingTempClear,
                titleVisibility: .visible
            ) {
                Button("Clear Temp Data", role: .destructive) {
                    _ = coordinator.clearResumeTempData()
                    refreshStorageStats()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Deletes temporary partial chunks (.boltpart), HLS segments, and .fastresume metadata. Completed Vault files remain untouched.")
            }
            .fileExporter(
                isPresented: $showingBrowserBackupExporter,
                document: browserBackupDoc,
                contentType: .json,
                defaultFilename: "BoltBrowserBackup-\(Self.backupDateString())"
            ) { result in
                switch result {
                case .success:
                    backupAlertTitle = "Export Complete"
                    backupAlertMessage = "Saved \(browser.bookmarks.count) bookmarks and \(browser.history.count) history entries to Files app."
                case .failure(let error):
                    backupAlertTitle = "Export Failed"
                    backupAlertMessage = error.localizedDescription
                }
            }
            .fileImporter(
                isPresented: $showingFilePicker,
                allowedContentTypes: activePickerMode.allowedTypes,
                allowsMultipleSelection: false
            ) { result in
                handlePickerResult(result)
            }
            .alert(backupAlertTitle, isPresented: Binding(
                get: { backupAlertMessage != nil },
                set: { if !$0 { backupAlertMessage = nil } }
            )) {
                Button("OK", role: .cancel) { backupAlertMessage = nil }
            } message: {
                Text(backupAlertMessage ?? "")
            }
        }
    }

    private func openPicker(_ mode: StudioPickerMode) {
        activePickerMode = mode
        DispatchQueue.main.async {
            showingFilePicker = true
        }
    }

    private func handlePickerResult(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            backupAlertTitle = "Picker Failed"
            backupAlertMessage = error.localizedDescription
        case .success(let urls):
            guard let url = urls.first else { return }
            switch activePickerMode {
            case .usbFolder:
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                if let bookmark = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
                    settings.usbExportBookmark = bookmark
                    settings.usbExportFolderName = url.lastPathComponent
                }

            case .browserRestoreJSON:
                do {
                    let counts = try browser.restoreBrowserBackup(from: url)
                    backupAlertTitle = "Browser Restore Complete"
                    backupAlertMessage = "Restored \(counts.bookmarksAdded) new bookmarks and \(counts.historyAdded) new history entries."
                } catch {
                    backupAlertTitle = "Browser Restore Failed"
                    backupAlertMessage = error.localizedDescription
                }

            case .downloadsExportFolder:
                Task {
                    do {
                        let summary = try await coordinator.exportDownloadedDataBackup(toParentFolder: url)
                        let sizeStr = ByteCountFormatter.string(fromByteCount: summary.totalBytes, countStyle: .file)
                        backupAlertTitle = "Downloads Backup Exported"
                        backupAlertMessage = "Created \(summary.folderName) with \(summary.taskCount) downloads (\(summary.fileCount) files, \(sizeStr))."
                    } catch {
                        backupAlertTitle = "Downloads Export Failed"
                        backupAlertMessage = error.localizedDescription
                    }
                }

            case .downloadsRestoreFolder:
                Task {
                    do {
                        let summary = try await coordinator.restoreDownloadedDataBackup(fromFolder: url)
                        refreshStorageStats()
                        backupAlertTitle = "Downloads Restored"
                        backupAlertMessage = "Restored \(summary.tasksAdded) download entries and \(summary.filesRestored) files into Vault."
                    } catch {
                        backupAlertTitle = "Downloads Restore Failed"
                        backupAlertMessage = error.localizedDescription
                    }
                }
            }
        }
    }

    private static func backupDateString() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date())
    }

    private func refreshStorageStats() {
        let diag = coordinator.cacheAndResumeTempSizes()
        appCacheBytes = diag.cacheBytes
        resumeTempBytes = diag.resumeTempBytes
    }

    private func themePreviewCard(_ themeID: BoltThemeID, activeTokens: BoltThemeTokens) -> some View {
        let preview = themeID.tokens
        let selected = themeManager.selectedTheme == themeID

        return Button {
            withAnimation(.easeInOut(duration: 0.2)) {
                themeManager.selectedTheme = themeID
            }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 5) {
                    Circle().fill(preview.background).frame(width: 12, height: 12)
                        .overlay(Circle().stroke(Color.gray.opacity(0.4), lineWidth: 0.5))
                    Circle().fill(preview.wifiAccent).frame(width: 12, height: 12)
                    Circle().fill(preview.cellularAccent).frame(width: 12, height: 12)
                    Spacer()
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(activeTokens.accent)
                    }
                }

                Text(themeID.displayName)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(preview.textPrimary)
                    .lineLimit(1)

                Text(themeID.subtitle)
                    .font(.system(size: 10))
                    .foregroundStyle(preview.textSecondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(preview.surface)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(selected ? activeTokens.accent : preview.border, lineWidth: selected ? 2 : 1)
            )
        }
    }
}

struct BoltJSONBackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data

    init(data: Data = Data()) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        self.data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
