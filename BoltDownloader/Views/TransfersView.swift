import SwiftUI

private enum TransferFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case active = "Active"
    case torrents = "Torrents"
    case completed = "Done"
    var id: String { rawValue }
}

private enum TransferSortOption: String, CaseIterable, Identifiable {
    case dateNewest = "Date (Newest)"
    case dateOldest = "Date (Oldest)"
    case nameAZ = "Name (A–Z)"
    case nameZA = "Name (Z–A)"
    case sizeLargest = "Size (Largest)"
    case sizeSmallest = "Size (Smallest)"
    var id: String { rawValue }
}

private enum TransferGrouping: String, CaseIterable, Identifiable {
    case none = "No Grouping"
    case fileType = "By Type"
    case time = "By Time"
    var id: String { rawValue }
}

struct TransfersView: View {
    let onOpenBrowserForRefresh: () -> Void

    @EnvironmentObject private var themeManager: ThemeManager
    @EnvironmentObject private var coordinator: DownloadCoordinator
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var interfaceMonitor: InterfaceAvailabilityMonitor

    @State private var filter: TransferFilter = .all
    @State private var sortOption: TransferSortOption = .dateNewest
    @State private var grouping: TransferGrouping = .none
    @State private var searchQuery: String = ""
    @State private var showingAddSheet = false
    @State private var selectedTorrentID: UUID?
    @State private var expiredLinkTarget: DownloadItem?
    @State private var expiredLinkInput: String = ""

    private var filteredAndSortedItems: [DownloadItem] {
        let base: [DownloadItem] = {
            switch filter {
            case .all: return coordinator.items
            case .active: return coordinator.items.filter { $0.state == .downloading || $0.state == .queued || $0.state == .verifying }
            case .torrents: return coordinator.items.filter { $0.kind == .torrent }
            case .completed: return coordinator.items.filter { $0.state == .completed }
            }
        }()

        let searched = searchQuery.isEmpty ? base : base.filter {
            $0.title.localizedCaseInsensitiveContains(searchQuery) ||
            $0.sourceURL.localizedCaseInsensitiveContains(searchQuery)
        }

        switch sortOption {
        case .dateNewest: return searched.sorted { $0.createdAt > $1.createdAt }
        case .dateOldest: return searched.sorted { $0.createdAt < $1.createdAt }
        case .nameAZ: return searched.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case .nameZA: return searched.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedDescending }
        case .sizeLargest: return searched.sorted { $0.totalBytes > $1.totalBytes }
        case .sizeSmallest: return searched.sorted { $0.totalBytes < $1.totalBytes }
        }
    }

    private var groupedSections: [(title: String, items: [DownloadItem])] {
        let list = filteredAndSortedItems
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
                let bucket = FileTypeHelper.timeBucket(for: item.createdAt)
                dict[bucket, default: []].append(item)
            }
            return order.compactMap { bucket in
                guard let items = dict[bucket], !items.isEmpty else { return nil }
                return (bucket, items)
            }
        }
    }

    private var totalWifiSpeed: Double {
        coordinator.items.reduce(0) { $0 + $1.wifiBytesPerSec }
    }

    private var totalCellSpeed: Double {
        coordinator.items.reduce(0) { $0 + $1.cellularBytesPerSec }
    }

    var body: some View {
        let tokens = themeManager.tokens

        NavigationStack {
            ZStack {
                tokens.background.ignoresSafeArea()

                ScrollView {
                    VStack(spacing: 14) {
                        radioTelemetryHeader(tokens)
                        filterAndSortBar(tokens)

                        if groupedSections.isEmpty {
                            emptyState(tokens)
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
                                        TransferCardView(
                                            item: item,
                                            onInspectTorrent: { selectedTorrentID = item.id },
                                            onUpdateExpiredLinkDirect: {
                                                expiredLinkTarget = item
                                                expiredLinkInput = item.sourceURL
                                            },
                                            onUpdateExpiredLinkBrowser: {
                                                _ = coordinator.startBrowserLinkRefresh(for: item.id)
                                                onOpenBrowserForRefresh()
                                            }
                                        )
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 24)
                }
            }
            .searchable(text: $searchQuery, prompt: "Filter downloads")
            .navigationTitle("Bolt Downloader")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showingAddSheet = true
                    } label: {
                        Image(systemName: "plus.circle.fill")
                            .font(.title3)
                            .foregroundStyle(tokens.accent)
                    }
                }
            }
            .sheet(isPresented: $showingAddSheet) {
                AddTransferSheet()
            }
            .sheet(item: Binding(
                get: { selectedTorrentID.map { IdentifiableUUID(id: $0) } },
                set: { selectedTorrentID = $0?.id }
            )) { wrapped in
                TorrentDetailSheet(itemID: wrapped.id)
            }
            .alert("Refresh Expired Link (Direct)", isPresented: Binding(
                get: { expiredLinkTarget != nil },
                set: { if !$0 { expiredLinkTarget = nil } }
            )) {
                TextField("https://...", text: $expiredLinkInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Resume from Saved Offset") {
                    if let target = expiredLinkTarget {
                        coordinator.updateExpiredLink(id: target.id, newURL: expiredLinkInput)
                    }
                    expiredLinkTarget = nil
                }
                if let target = expiredLinkTarget {
                    Button("Open in Browser Instead") {
                        _ = coordinator.startBrowserLinkRefresh(for: target.id)
                        expiredLinkTarget = nil
                        onOpenBrowserForRefresh()
                    }
                }
                Button("Cancel", role: .cancel) { expiredLinkTarget = nil }
            } message: {
                Text("Saved partial bytes and chunks will be preserved and resumed from where it stopped.")
            }
        }
    }

    private func radioTelemetryHeader(_ tokens: BoltThemeTokens) -> some View {
        VStack(spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("AGGREGATE STREAM")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(1.1)
                        .foregroundStyle(tokens.textSecondary)
                    Button {
                        settings.speedUnit = (settings.speedUnit == .megabytesPerSec) ? .megabitsPerSec : .megabytesPerSec
                    } label: {
                        Text(settings.speedUnit.format(bytesPerSec: totalWifiSpeed + totalCellSpeed))
                            .font(tokens.telemetryFont(size: 24, weight: .bold).monospacedDigit())
                            .foregroundStyle(tokens.textPrimary)
                            .lineLimit(1)
                            .frame(height: 30, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                HStack(spacing: 8) {
                    radioBadge(label: "Wi-Fi", active: interfaceMonitor.wifiAvailable, color: tokens.wifiAccent, tokens: tokens)
                    radioBadge(label: "Cell", active: interfaceMonitor.cellularAvailable, color: tokens.cellularAccent, tokens: tokens)
                }
            }

            HStack(spacing: 12) {
                Label("Wi-Fi \(settings.speedUnit.format(bytesPerSec: totalWifiSpeed))", systemImage: "wifi")
                    .font(tokens.telemetryFont(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(tokens.wifiAccent)
                    .lineLimit(1)
                Spacer()
                Label("Cell \(settings.speedUnit.format(bytesPerSec: totalCellSpeed))", systemImage: "antenna.radiowaves.left.and.right")
                    .font(tokens.telemetryFont(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(tokens.cellularAccent)
                    .lineLimit(1)
            }
            .frame(height: 16)

            Divider().overlay(tokens.border)

            storageIndicatorRow(tokens)
        }
        .padding(14)
        .boltCard(tokens)
    }

    private func storageIndicatorRow(_ tokens: BoltThemeTokens) -> some View {
        let storage = DeviceStorageInfo.current()
        let isLow = storage.usedFraction > 0.90
        return VStack(spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: "internaldrive.fill")
                    .font(.caption2)
                    .foregroundStyle(isLow ? tokens.danger : tokens.accent)
                Text("Storage Left: \(storage.availableFormatted) free")
                    .font(tokens.telemetryFont(size: 11, weight: .bold))
                    .foregroundStyle(isLow ? tokens.danger : tokens.textPrimary)
                Spacer()
                if storage.totalBytes > 0 {
                    Text("\(Int((1.0 - storage.usedFraction) * 100))% of \(storage.totalFormatted)")
                        .font(tokens.telemetryFont(size: 10, weight: .medium))
                        .foregroundStyle(tokens.textSecondary)
                }
            }
            if storage.totalBytes > 0 {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(tokens.textSecondary.opacity(0.18))
                        Capsule()
                            .fill(isLow ? tokens.danger : tokens.accent)
                            .frame(width: max(4, geo.size.width * storage.usedFraction))
                    }
                }
                .frame(height: 4)
            }
        }
    }

    private func radioBadge(label: String, active: Bool, color: Color, tokens: BoltThemeTokens) -> some View {
        HStack(spacing: 5) {
            Circle()
                .fill(active ? color : tokens.textSecondary.opacity(0.35))
                .frame(width: 7, height: 7)
            Text(label)
                .font(.caption2.weight(.bold))
                .foregroundStyle(active ? tokens.textPrimary : tokens.textSecondary)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .boltCard(tokens, elevated: true)
    }

    private func filterAndSortBar(_ tokens: BoltThemeTokens) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                ForEach(TransferFilter.allCases) { item in
                    let selected = filter == item
                    Button {
                        filter = item
                    } label: {
                        Text(item.rawValue)
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .frame(maxWidth: .infinity)
                            .foregroundStyle(selected ? (tokens.isLight ? .white : .black) : tokens.textSecondary)
                            .background(selected ? tokens.accent : tokens.surface)
                            .clipShape(Capsule())
                            .overlay(Capsule().strokeBorder(tokens.border, lineWidth: selected ? 0 : 1))
                    }
                }
            }

            HStack(spacing: 8) {
                Menu {
                    Picker("Sort", selection: $sortOption) {
                        ForEach(TransferSortOption.allCases) { opt in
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
                        ForEach(TransferGrouping.allCases) { grp in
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
        }
    }

    private func emptyState(_ tokens: BoltThemeTokens) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "bolt.shield.fill")
                .font(.system(size: 40))
                .foregroundStyle(tokens.accent)
            Text("No Transfers Yet")
                .font(.headline)
                .foregroundStyle(tokens.textPrimary)
            Text("Tap + to start a Wi-Fi + Cellular Boost download, magnet link, or .torrent file.")
                .font(.caption)
                .multilineTextAlignment(.center)
                .foregroundStyle(tokens.textSecondary)
            Button {
                showingAddSheet = true
            } label: {
                Label("Add Transfer", systemImage: "plus")
                    .font(.subheadline.weight(.bold))
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    .background(tokens.accent)
                    .foregroundStyle(tokens.isLight ? .white : .black)
                    .clipShape(Capsule())
            }
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(28)
        .boltCard(tokens)
    }
}

private struct IdentifiableUUID: Identifiable {
    let id: UUID
}

private struct TransferCardView: View {
    let item: DownloadItem
    let onInspectTorrent: () -> Void
    let onUpdateExpiredLinkDirect: () -> Void
    let onUpdateExpiredLinkBrowser: () -> Void

    @EnvironmentObject private var themeManager: ThemeManager
    @EnvironmentObject private var coordinator: DownloadCoordinator
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var interfaceMonitor: InterfaceAvailabilityMonitor
    @State private var showChunkGrid = false
    @State private var showingDeleteConfirm = false

    var body: some View {
        let tokens = themeManager.tokens
        let fileDesc = FileTypeHelper.describe(filename: item.title, isTorrent: item.kind == .torrent)
        let isResumable = (item.kind == .torrent) || item.supportsByteRanges

        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: fileDesc.systemImage)
                    .font(.title3)
                    .foregroundStyle(fileDesc.tint)
                    .frame(width: 34, height: 34)
                    .background(fileDesc.tint.opacity(0.14))
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

                VStack(alignment: .leading, spacing: 4) {
                    MarqueeText(
                        text: item.title,
                        font: .subheadline.weight(.bold),
                        color: tokens.textPrimary
                    )

                    HStack(spacing: 5) {
                        statusPill(tokens)

                        Text("Resume: \(isResumable ? "Yes" : "No")")
                            .font(.system(size: 9, weight: .bold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background((isResumable ? tokens.success : tokens.warning).opacity(0.16))
                            .foregroundStyle(isResumable ? tokens.success : tokens.warning)
                            .clipShape(Capsule())

                        if item.kind == .httpBoost && item.boostEnabled {
                            Text("BOOST")
                                .font(.system(size: 9, weight: .black))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(tokens.accent.opacity(0.18))
                                .foregroundStyle(tokens.accent)
                                .clipShape(Capsule())
                        } else if item.kind == .hlsVideo {
                            Text("HLS → MP4")
                                .font(.system(size: 9, weight: .black))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(tokens.accent.opacity(0.18))
                                .foregroundStyle(tokens.accent)
                                .clipShape(Capsule())
                        }
                    }
                }

                Spacer()

                Menu {
                    if item.state == .downloading || item.state == .queued || item.state == .verifying {
                        Button { coordinator.pause(id: item.id) } label: {
                            Label("Pause", systemImage: "pause.fill")
                        }
                    } else if item.state == .paused || item.state == .failed {
                        Button { coordinator.resume(id: item.id) } label: {
                            Label("Resume", systemImage: "play.fill")
                        }
                    }
                    if item.kind == .httpBoost && item.state != .completed {
                        Button {
                            coordinator.toggleBoost(id: item.id)
                        } label: {
                            Label(
                                item.boostEnabled ? "Disable Boost" : "Boost (Wi-Fi + Cell)",
                                systemImage: item.boostEnabled ? "bolt.slash.fill" : "bolt.fill"
                            )
                        }
                    }
                    if (item.kind == .httpBoost || item.kind == .hlsVideo) && (item.state == .paused || item.state == .failed) {
                        Button(action: onUpdateExpiredLinkDirect) {
                            Label("Refresh Link (Paste URL)", systemImage: "link.badge.plus")
                        }
                        Button(action: onUpdateExpiredLinkBrowser) {
                            Label("Refresh Link in Browser", systemImage: "safari")
                        }
                    }
                    if item.kind == .torrent {
                        Button(action: onInspectTorrent) {
                            Label("Files & Peers", systemImage: "list.bullet.rectangle")
                        }
                    }
                    Button(role: .destructive) {
                        showingDeleteConfirm = true
                    } label: {
                        Label("Delete...", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.title3)
                        .foregroundStyle(tokens.textSecondary)
                }
            }
            .confirmationDialog(
                "Remove \"\(item.title)\"?",
                isPresented: $showingDeleteConfirm,
                titleVisibility: .visible
            ) {
                Button("Delete Task & File(s)", role: .destructive) {
                    coordinator.delete(id: item.id, removeFiles: true)
                }
                Button("Delete Task Only (Keep File)") {
                    coordinator.delete(id: item.id, removeFiles: false)
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Choose whether to remove the task and delete its file(s) from storage, or keep the downloaded file(s).")
            }

            // Progress bar
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(tokens.surfaceElevated)
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [tokens.wifiAccent, item.boostEnabled ? tokens.cellularAccent : tokens.accent],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: max(4, geo.size.width * CGFloat(item.progress)))
                }
            }
            .frame(height: 8)

            HStack {
                Text("\(ByteCountFormatter.string(fromByteCount: item.receivedBytes, countStyle: .file)) / \(item.totalBytes > 0 ? ByteCountFormatter.string(fromByteCount: item.totalBytes, countStyle: .file) : "Unknown")")
                    .font(tokens.telemetryFont(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(tokens.textSecondary)
                    .lineLimit(1)

                Spacer()

                if item.state == .downloading {
                    if item.kind == .httpBoost {
                        let speedText: String = {
                            if item.wifiBytesPerSec > 0 && item.cellularBytesPerSec > 0 {
                                return "W \(settings.speedUnit.format(bytesPerSec: item.wifiBytesPerSec)) · C \(settings.speedUnit.format(bytesPerSec: item.cellularBytesPerSec))"
                            } else if item.cellularBytesPerSec > 0 || (!interfaceMonitor.wifiAvailable && interfaceMonitor.cellularAvailable) {
                                return "Cell \(settings.speedUnit.format(bytesPerSec: item.cellularBytesPerSec))"
                            } else {
                                return "Wi-Fi \(settings.speedUnit.format(bytesPerSec: item.wifiBytesPerSec))"
                            }
                        }()
                        Text(speedText)
                            .font(tokens.telemetryFont(size: 11, weight: .bold).monospacedDigit())
                            .foregroundStyle((item.cellularBytesPerSec > 0 && item.wifiBytesPerSec <= 0) ? tokens.cellularAccent : tokens.accent)
                            .lineLimit(1)
                    } else if item.kind == .hlsVideo {
                        let activeSpd = max(item.wifiBytesPerSec, item.cellularBytesPerSec)
                        let radioPrefix = (!interfaceMonitor.wifiAvailable && interfaceMonitor.cellularAvailable) ? "Cell" : "Wi-Fi"
                        Text("\(radioPrefix) \(settings.speedUnit.format(bytesPerSec: activeSpd)) · \(item.hlsStatusText ?? "HLS")")
                            .font(tokens.telemetryFont(size: 11, weight: .bold).monospacedDigit())
                            .foregroundStyle((!interfaceMonitor.wifiAvailable && interfaceMonitor.cellularAvailable) ? tokens.cellularAccent : tokens.accent)
                            .lineLimit(1)
                    } else if let st = item.torrentStats {
                        Text("\(settings.speedUnit.format(bytesPerSec: item.wifiBytesPerSec)) · \(st.peersConnected)p/\(st.seedsConnected)s")
                            .font(tokens.telemetryFont(size: 11, weight: .bold).monospacedDigit())
                            .foregroundStyle(tokens.cellularAccent)
                            .lineLimit(1)
                    }
                } else if item.kind == .hlsVideo && item.state == .verifying {
                    let pct = Int(((item.conversionProgress ?? 0) * 100).rounded())
                    Text("Converting MP4 · \(pct)%")
                        .font(tokens.telemetryFont(size: 11, weight: .bold).monospacedDigit())
                        .foregroundStyle(tokens.cellularAccent)
                        .lineLimit(1)
                } else {
                    Text("\(Int(item.progress * 100))%")
                        .font(tokens.telemetryFont(size: 11, weight: .bold).monospacedDigit())
                        .foregroundStyle(tokens.textPrimary)
                        .lineLimit(1)
                }
            }
            .frame(height: 16)

            // Elapsed Time, ETA & Part Details (Req #5)
            TimelineView(.periodic(from: .now, by: item.state.isActive ? 1.0 : 60.0)) { context in
                let elapsed = FileTypeHelper.formatDuration(item.elapsedSeconds(at: context.date))
                let etaText: String = {
                    if let eta = item.estimatedRemainingSeconds {
                        return "ETA \(FileTypeHelper.formatDuration(eta))"
                    }
                    return item.state == .completed ? "Finished" : "ETA --:--"
                }()
                let partsInfo: String = {
                    switch item.kind {
                    case .httpBoost:
                        return "\(max(1, item.chunks.count > 0 ? item.chunks.count : item.partsTargetCount)) parts · \(item.activeWifiConnections)W/\(item.activeCellularConnections)C"
                    case .hlsVideo:
                        return item.hlsStatusText ?? "HLS → MP4"
                    case .torrent:
                        return "Torrent · \(item.torrentStats?.files.count ?? 0) files"
                    }
                }()

                HStack(spacing: 8) {
                    Label(elapsed, systemImage: "clock")
                    Text("·")
                    Text(etaText)
                    Spacer()
                    Text(partsInfo)
                }
                .font(tokens.telemetryFont(size: 10, weight: .medium).monospacedDigit())
                .foregroundStyle(tokens.textSecondary)
                .lineLimit(1)
                .frame(height: 14)
            }

            if let err = item.errorMessage {
                VStack(alignment: .leading, spacing: 6) {
                    Text(err)
                        .font(.caption2)
                        .foregroundStyle(tokens.danger)
                    if item.kind == .httpBoost {
                        HStack(spacing: 8) {
                            Button("Refresh Direct", action: onUpdateExpiredLinkDirect)
                                .font(.caption2.weight(.bold))
                                .buttonStyle(.bordered)
                            Button("Refresh in Browser", action: onUpdateExpiredLinkBrowser)
                                .font(.caption2.weight(.bold))
                                .buttonStyle(.borderedProminent)
                                .tint(tokens.accent)
                        }
                    }
                }
            }

            if item.kind == .httpBoost && !item.chunks.isEmpty {
                Button {
                    withAnimation { showChunkGrid.toggle() }
                } label: {
                    HStack {
                        Text(showChunkGrid ? "Hide Chunk Grid" : "Show Live Chunk Grid (\(item.chunks.filter { $0.isComplete }.count)/\(item.chunks.count))")
                            .font(.caption2.weight(.semibold))
                        Spacer()
                        Image(systemName: showChunkGrid ? "chevron.up" : "chevron.down")
                            .font(.caption2)
                    }
                    .foregroundStyle(tokens.textSecondary)
                }

                if showChunkGrid {
                    ChunkGridView(chunks: item.chunks, tokens: tokens)
                }
            } else if item.kind == .torrent {
                Button(action: onInspectTorrent) {
                    HStack {
                        Text("Inspect Files, Priorities & Peers")
                            .font(.caption2.weight(.semibold))
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption2)
                    }
                    .foregroundStyle(tokens.accent)
                }
            }
        }
        .padding(14)
        .boltCard(tokens)
    }

    private func statusPill(_ tokens: BoltThemeTokens) -> some View {
        let color: Color = {
            switch item.state {
            case .downloading: return tokens.accent
            case .completed: return tokens.success
            case .failed: return tokens.danger
            case .paused, .queued: return tokens.warning
            case .verifying: return tokens.cellularAccent
            }
        }()
        let label = (item.kind == .hlsVideo && item.state == .verifying) ? "CONVERTING" : item.state.rawValue.uppercased()
        return Text(label)
            .font(.system(size: 9, weight: .bold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.16))
            .foregroundStyle(color)
            .clipShape(Capsule())
    }
}

private struct ChunkGridView: View {
    let chunks: [ChunkProgressRecord]
    let tokens: BoltThemeTokens

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 3), count: 16)

    var body: some View {
        LazyVGrid(columns: columns, spacing: 3) {
            ForEach(chunks) { chunk in
                RoundedRectangle(cornerRadius: 2)
                    .fill(color(for: chunk.state))
                    .frame(height: 8)
            }
        }
        .padding(8)
        .boltCard(tokens, elevated: true)
    }

    private func color(for state: ChunkLaneState) -> Color {
        switch state {
        case .pending: return tokens.textSecondary.opacity(0.22)
        case .wifiActive: return tokens.wifiAccent
        case .cellularActive: return tokens.cellularAccent
        case .completed: return tokens.success
        case .failed: return tokens.danger
        }
    }
}

private struct MarqueeText: View {
    let text: String
    let font: Font
    let color: Color

    @State private var containerWidth: CGFloat = 0
    @State private var textWidth: CGFloat = 0
    @State private var startDate = Date()

    private let gap: CGFloat = 36
    private let speed: CGFloat = 28
    private let pauseDuration: Double = 1.2

    private var shouldScroll: Bool {
        containerWidth > 0 && textWidth > containerWidth + 2
    }

    var body: some View {
        Text(text)
            .font(font)
            .foregroundStyle(color)
            .lineLimit(1)
            .truncationMode(.tail)
            .opacity(shouldScroll ? 0 : 1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                GeometryReader { geo in
                    Color.clear
                        .onAppear { containerWidth = geo.size.width }
                        .onChange(of: geo.size.width) { _, w in containerWidth = w }
                }
            )
            .overlay(alignment: .leading) {
                Text(text)
                    .font(font)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .hidden()
                    .allowsHitTesting(false)
                    .background(
                        GeometryReader { tGeo in
                            Color.clear
                                .onAppear { textWidth = tGeo.size.width }
                                .onChange(of: tGeo.size.width) { _, w in textWidth = w }
                        }
                    )
            }
            .overlay(alignment: .leading) {
                if shouldScroll {
                    TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
                        let offset = currentOffset(at: context.date)
                        HStack(spacing: gap) {
                            Text(text)
                                .font(font)
                                .foregroundStyle(color)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                            Text(text)
                                .font(font)
                                .foregroundStyle(color)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        .offset(x: offset)
                    }
                    .allowsHitTesting(false)
                }
            }
            .clipped()
            .onChange(of: text) { _, _ in
                startDate = Date()
            }
    }

    private func currentOffset(at date: Date) -> CGFloat {
        let cycleDistance = textWidth + gap
        guard cycleDistance > 0 else { return 0 }
        let moveDuration = Double(cycleDistance / speed)
        let totalCycle = pauseDuration + moveDuration
        let elapsed = max(0, date.timeIntervalSince(startDate)).truncatingRemainder(dividingBy: totalCycle)
        if elapsed < pauseDuration {
            return 0
        }
        let progress = (elapsed - pauseDuration) / moveDuration
        return -CGFloat(progress) * cycleDistance
    }
}
