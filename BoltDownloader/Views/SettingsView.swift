import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @EnvironmentObject private var settings: AppSettings
    @State private var showingFolderPicker = false

    private let themeColumns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]

    var body: some View {
        let tokens = themeManager.tokens

        NavigationStack {
            ZStack {
                tokens.background.ignoresSafeArea()

                ScrollView {
                    VStack(spacing: 16) {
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
                        }
                        .padding(14)
                        .boltCard(tokens)

                        // Browser, Integrity & USB Storage
                        VStack(alignment: .leading, spacing: 12) {
                            Text("BROWSER, INTEGRITY & USB")
                                .font(.caption.weight(.bold))
                                .tracking(1.0)
                                .foregroundStyle(tokens.textSecondary)

                            Toggle("AdGuard Content Blocker", isOn: $settings.adGuardEnabled)
                                .tint(tokens.accent)
                                .foregroundStyle(tokens.textPrimary)

                            Toggle("Auto SHA-256 Check on Finish", isOn: $settings.autoVerifySHA256)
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
