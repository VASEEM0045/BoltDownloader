import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @EnvironmentObject private var coordinator: DownloadCoordinator
    @EnvironmentObject private var settings: AppSettings
    @State private var showingFolderPicker = false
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
                                    showingFolderPicker = true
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
                                    Text("\(ByteCountFormatter.string(fromByteCount: resumeTempBytes, countStyle: .file)) · Partial chunks & .fastresume")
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
            .fileImporter(
                isPresented: $showingFolderPicker,
                allowedContentTypes: [.folder],
                allowsMultipleSelection: false
            ) { result in
                if case .success(let urls) = result, let folderURL = urls.first {
                    let access = folderURL.startAccessingSecurityScopedResource()
                    defer { if access { folderURL.stopAccessingSecurityScopedResource() } }
                    if let bookmark = try? folderURL.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
                        settings.usbExportBookmark = bookmark
                        settings.usbExportFolderName = folderURL.lastPathComponent
                    }
                }
            }
        }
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
