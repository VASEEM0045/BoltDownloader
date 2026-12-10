import QuickLook
import SwiftUI
import UniformTypeIdentifiers

private enum VaultSortOption: String, CaseIterable, Identifiable {
    case dateNewest = "Date (Newest)"
    case dateOldest = "Date (Oldest)"
    case nameAZ = "Name (A–Z)"
    case nameZA = "Name (Z–A)"
    case sizeLargest = "Size (Largest)"
    case sizeSmallest = "Size (Smallest)"
    var id: String { rawValue }
}

private enum VaultGrouping: String, CaseIterable, Identifiable {
    case none = "No Grouping"
    case fileType = "By Type"
    case time = "By Time"
    var id: String { rawValue }
}

struct VaultView: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @EnvironmentObject private var coordinator: DownloadCoordinator
    @EnvironmentObject private var settings: AppSettings

    @State private var previewURL: URL?
    @State private var playingMedia: PlayableMediaSource?
    @State private var verifyTarget: DownloadItem?
    @State private var expectedHashInput: String = ""
    @State private var pendingExportItemID: UUID?
    @State private var showingFolderPicker = false
    @State private var sortOption: VaultSortOption = .dateNewest
    @State private var grouping: VaultGrouping = .none
    @State private var searchQuery: String = ""

    private var vaultItems: [DownloadItem] {
        let completed = coordinator.items.filter { $0.state == .completed && $0.localRelativePath != nil }
        let searched = searchQuery.isEmpty ? completed : completed.filter {
            $0.title.localizedCaseInsensitiveContains(searchQuery)
        }
        switch sortOption {
        case .dateNewest: return searched.sorted { $0.updatedAt > $1.updatedAt }
        case .dateOldest: return searched.sorted { $0.updatedAt < $1.updatedAt }
        case .nameAZ: return searched.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case .nameZA: return searched.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedDescending }
        case .sizeLargest: return searched.sorted { $0.totalBytes > $1.totalBytes }
        case .sizeSmallest: return searched.sorted { $0.totalBytes < $1.totalBytes }
        }
    }

    private var groupedSections: [(title: String, items: [DownloadItem])] {
        let list = vaultItems
        switch grouping {
        case .none:
            return list.isEmpty ? [] : [("", list)]
        case .fileType:
            var dict: [String: [DownloadItem]] = [:]
            for item in list {
                let key = FileTypeHelper.describe(filename: item.title, isTorrent: item.kind == .torrent).category.rawValue
                dict[key, default: []].append(item)
            }
            return BoltFileCategory.allCases.compactMap { cat in
                guard let items = dict[cat.rawValue], !items.isEmpty else { return nil }
                return (cat.rawValue, items)
            }
        case .time:
            let order = ["Today", "Yesterday", "This Week", "Earlier"]
            var dict: [String: [DownloadItem]] = [:]
            for item in list {
                let bucket = FileTypeHelper.timeBucket(for: item.updatedAt)
                dict[bucket, default: []].append(item)
            }
            return order.compactMap { bucket in
                guard let items = dict[bucket], !items.isEmpty else { return nil }
                return (bucket, items)
            }
        }
    }

    var body: some View {
        let tokens = themeManager.tokens

        NavigationStack {
            ZStack {
                tokens.background.ignoresSafeArea()

                ScrollView {
                    VStack(spacing: 12) {
                        HStack(spacing: 8) {
                            Menu {
                                Picker("Sort", selection: $sortOption) {
                                    ForEach(VaultSortOption.allCases) { opt in
                                        Text(opt.rawValue).tag(opt)
                                    }
                                }
                            } label: {
                                Label(sortOption.rawValue, systemImage: "arrow.up.arrow.down")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(tokens.textPrimary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .boltCard(tokens, elevated: true)
                            }

                            Menu {
                                Picker("Group", selection: $grouping) {
                                    ForEach(VaultGrouping.allCases) { grp in
                                        Text(grp.rawValue).tag(grp)
                                    }
                                }
                            } label: {
                                Label(grouping.rawValue, systemImage: "square.grid.2x2")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(tokens.textPrimary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .boltCard(tokens, elevated: true)
                            }

                            Spacer()
                        }

                        if groupedSections.isEmpty {
                            VStack(spacing: 10) {
                                Image(systemName: "externaldrive.badge.checkmark")
                                    .font(.system(size: 38))
                                    .foregroundStyle(tokens.accent)
                                Text("APFS Vault Empty")
                                    .font(.headline)
                                    .foregroundStyle(tokens.textPrimary)
                                Text("Completed downloads stage on internal APFS storage here before 4 MiB sequential USB-C export.")
                                    .font(.caption)
                                    .multilineTextAlignment(.center)
                                    .foregroundStyle(tokens.textSecondary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(28)
                            .boltCard(tokens)
                        } else {
                            ForEach(groupedSections, id: \.title) { section in
                                VStack(alignment: .leading, spacing: 10) {
                                    if !section.title.isEmpty {
                                        Text("\(section.title.uppercased()) (\(section.items.count))")
                                            .font(.caption2.weight(.bold))
                                            .tracking(0.8)
                                            .foregroundStyle(tokens.textSecondary)
                                            .padding(.horizontal, 4)
                                    }
                                    ForEach(section.items) { item in
                                        vaultCard(item, tokens: tokens)
                                    }
                                }
                            }
                        }
                    }
                    .padding(16)
                }
            }
            .searchable(text: $searchQuery, prompt: "Search Vault files")
            .navigationTitle("APFS Vault & USB")
            .navigationBarTitleDisplayMode(.inline)
            .quickLookPreview($previewURL)
            .sheet(item: $playingMedia) { media in
                CustomMediaPlayerSheet(source: media, onGoToDownloads: {})
            }
            .alert("SHA-256 Verification", isPresented: Binding(
                get: { verifyTarget != nil },
                set: { if !$0 { verifyTarget = nil } }
            )) {
                TextField("Optional expected 64-hex SHA-256", text: $expectedHashInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Compute & Verify") {
                    if let target = verifyTarget {
                        coordinator.verifySHA256(id: target.id, expectedHex: expectedHashInput.isEmpty ? nil : expectedHashInput)
                    }
                    verifyTarget = nil
                }
                Button("Cancel", role: .cancel) { verifyTarget = nil }
            } message: {
                Text("Leave blank to compute the file's SHA-256 checksum, or paste a hash to compare.")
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
                        if let exportID = pendingExportItemID {
                            coordinator.exportToUSB(id: exportID, bookmarkData: bookmark)
                        }
                    }
                }
                pendingExportItemID = nil
            }
        }
    }

    private func vaultCard(_ item: DownloadItem, tokens: BoltThemeTokens) -> some View {
        let fileURL = item.localRelativePath.map { StoragePaths.vaultURL(for: $0) }
        let desc = FileTypeHelper.describe(filename: item.title, isTorrent: item.kind == .torrent)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: desc.systemImage)
                    .font(.title3)
                    .foregroundStyle(desc.tint)
                    .frame(width: 34, height: 34)
                    .background(desc.tint.opacity(0.14))
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(tokens.textPrimary)
                        .lineLimit(2)

                    Text("\(desc.extLabel) · \(ByteCountFormatter.string(fromByteCount: item.totalBytes, countStyle: .file)) · \(item.updatedAt.formatted(date: .abbreviated, time: .shortened))")
                        .font(tokens.telemetryFont(size: 11, weight: .medium))
                        .foregroundStyle(tokens.textSecondary)
                }
                Spacer()
                if let fileURL {
                    ShareLink(item: fileURL) {
                        Image(systemName: "square.and.arrow.up")
                            .foregroundStyle(tokens.accent)
                    }
                }
            }

            shaSummaryView(item.sha256Status, tokens: tokens)

            if let exportPct = coordinator.exportProgressByID[item.id] {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Exporting 4 MiB blocks to USB/Files... \(Int(exportPct * 100))%")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(tokens.accent)
                    ProgressView(value: exportPct).tint(tokens.accent)
                }
            } else if let exportedTo = item.exportedLocationName {
                Label("Exported to \(exportedTo)", systemImage: "checkmark.circle.fill")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(tokens.success)
            }

            HStack(spacing: 8) {
                if let fileURL {
                    if desc.category == .video || desc.category == .music {
                        Button {
                            playingMedia = PlayableMediaSource(
                                url: fileURL,
                                title: item.title,
                                isHLS: false,
                                isAudio: desc.category == .music,
                                referrerURL: nil
                            )
                        } label: {
                            Label("Play", systemImage: "play.fill")
                                .font(.caption.weight(.bold))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(tokens.accent)
                    } else {
                        Button {
                            previewURL = fileURL
                        } label: {
                            Label("Preview", systemImage: "eye")
                                .font(.caption.weight(.semibold))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }
                }

                Button {
                    verifyTarget = item
                    expectedHashInput = item.expectedSHA256 ?? ""
                } label: {
                    Label("SHA-256", systemImage: "checkmark.shield")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)

                Button {
                    if let bookmark = settings.usbExportBookmark {
                        coordinator.exportToUSB(id: item.id, bookmarkData: bookmark)
                    } else {
                        pendingExportItemID = item.id
                        showingFolderPicker = true
                    }
                } label: {
                    Label("USB Export", systemImage: "externaldrive.badge.plus")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(tokens.accent)
            }
        }
        .padding(14)
        .boltCard(tokens)
    }

    @ViewBuilder
    private func shaSummaryView(_ status: SHA256Status, tokens: BoltThemeTokens) -> some View {
        switch status {
        case .none:
            EmptyView()
        case .pending:
            Text("SHA-256 computation queued...")
                .font(.caption2)
                .foregroundStyle(tokens.warning)
        case .verified(let hash):
            VStack(alignment: .leading, spacing: 2) {
                Label("SHA-256 Verified Match", systemImage: "checkmark.seal.fill")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(tokens.success)
                Text(hash)
                    .font(tokens.telemetryFont(size: 10, weight: .regular))
                    .foregroundStyle(tokens.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        case .computedOnly(let hash):
            VStack(alignment: .leading, spacing: 2) {
                Text("SHA-256 Digest (tap to copy)")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(tokens.textSecondary)
                Text(hash)
                    .font(tokens.telemetryFont(size: 10, weight: .regular))
                    .foregroundStyle(tokens.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .onTapGesture {
                        UIPasteboard.general.string = hash
                        coordinator.bannerMessage = "SHA-256 copied to clipboard."
                    }
            }
        case .mismatch(let expected, let actual):
            VStack(alignment: .leading, spacing: 2) {
                Label("SHA-256 MISMATCH", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(tokens.danger)
                Text("Expected: \(expected)")
                    .font(tokens.telemetryFont(size: 9, weight: .regular))
                    .foregroundStyle(tokens.textSecondary)
                    .lineLimit(1)
                Text("Actual:   \(actual)")
                    .font(tokens.telemetryFont(size: 9, weight: .regular))
                    .foregroundStyle(tokens.danger)
                    .lineLimit(1)
            }
        }
    }
}
