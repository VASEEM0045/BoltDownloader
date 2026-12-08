import SwiftUI

private enum TransferFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case active = "Active"
    case torrents = "Torrents"
    case completed = "Done"
    var id: String { rawValue }
}

struct TransfersView: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @EnvironmentObject private var coordinator: DownloadCoordinator
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var interfaceMonitor: InterfaceAvailabilityMonitor

    @State private var filter: TransferFilter = .all
    @State private var showingAddSheet = false
    @State private var selectedTorrentID: UUID?
    @State private var expiredLinkTarget: DownloadItem?
    @State private var expiredLinkInput: String = ""

    private var filteredItems: [DownloadItem] {
        switch filter {
        case .all: return coordinator.items
        case .active: return coordinator.items.filter { $0.state == .downloading || $0.state == .queued || $0.state == .verifying }
        case .torrents: return coordinator.items.filter { $0.kind == .torrent }
        case .completed: return coordinator.items.filter { $0.state == .completed }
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
                        filterStrip(tokens)

                        if filteredItems.isEmpty {
                            emptyState(tokens)
                        } else {
                            ForEach(filteredItems) { item in
                                TransferCardView(
                                    item: item,
                                    onInspectTorrent: { selectedTorrentID = item.id },
                                    onUpdateExpiredLink: {
                                        expiredLinkTarget = item
                                        expiredLinkInput = item.sourceURL
                                    }
                                )
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 24)
                }
            }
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
            .alert("Update Expired Link", isPresented: Binding(
                get: { expiredLinkTarget != nil },
                set: { if !$0 { expiredLinkTarget = nil } }
            )) {
                TextField("https://...", text: $expiredLinkInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Resume with New URL") {
                    if let target = expiredLinkTarget {
                        coordinator.updateExpiredLink(id: target.id, newURL: expiredLinkInput)
                    }
                    expiredLinkTarget = nil
                }
                Button("Cancel", role: .cancel) { expiredLinkTarget = nil }
            } message: {
                Text("Saved chunks on disk will be preserved.")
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
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(settings.speedUnit.format(bytesPerSec: totalWifiSpeed + totalCellSpeed))
                                .font(tokens.telemetryFont(size: 24, weight: .bold))
                                .foregroundStyle(tokens.textPrimary)
                            Text("tap to switch unit")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(tokens.textSecondary)
                        }
                    }
                }
                Spacer()
                HStack(spacing: 8) {
                    radioBadge(label: "Wi-Fi", active: interfaceMonitor.wifiAvailable, color: tokens.wifiAccent, tokens: tokens)
                    radioBadge(label: "Cell", active: interfaceMonitor.cellularAvailable, color: tokens.cellularAccent, tokens: tokens)
                }
            }

            HStack(spacing: 12) {
                Label("Wi-Fi \(settings.speedUnit.format(bytesPerSec: totalWifiSpeed))", systemImage: "wifi")
                    .font(tokens.telemetryFont(size: 11, weight: .semibold))
                    .foregroundStyle(tokens.wifiAccent)
                Spacer()
                Label("Cell \(settings.speedUnit.format(bytesPerSec: totalCellSpeed))", systemImage: "antenna.radiowaves.left.and.right")
                    .font(tokens.telemetryFont(size: 11, weight: .semibold))
                    .foregroundStyle(tokens.cellularAccent)
            }
        }
        .padding(14)
        .boltCard(tokens)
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

    private func filterStrip(_ tokens: BoltThemeTokens) -> some View {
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
    let onUpdateExpiredLink: () -> Void

    @EnvironmentObject private var themeManager: ThemeManager
    @EnvironmentObject private var coordinator: DownloadCoordinator
    @EnvironmentObject private var settings: AppSettings
    @State private var showChunkGrid = false

    var body: some View {
        let tokens = themeManager.tokens

        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: item.kind == .torrent ? "point.3.connected.trianglepath.dotted" : (item.boostEnabled ? "bolt.fill" : "arrow.down.circle.fill"))
                    .font(.title3)
                    .foregroundStyle(item.kind == .torrent ? tokens.cellularAccent : tokens.accent)
                    .frame(width: 28, height: 28)

                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(tokens.textPrimary)
                        .lineLimit(2)

                    HStack(spacing: 6) {
                        statusPill(tokens)
                        if item.kind == .httpBoost && item.boostEnabled {
                            Text("BOOST")
                                .font(.system(size: 9, weight: .black))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(tokens.accent.opacity(0.18))
                                .foregroundStyle(tokens.accent)
                                .clipShape(Capsule())
                        }
                        if let shaBadge = item.sha256Status.displayBadge {
                            Text(shaBadge)
                                .font(.system(size: 9, weight: .bold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(tokens.success.opacity(0.16))
                                .foregroundStyle(tokens.success)
                                .clipShape(Capsule())
                        }
                    }
                }

                Spacer()

                Menu {
                    if item.state == .downloading || item.state == .queued {
                        Button { coordinator.pause(id: item.id) } label: {
                            Label("Pause", systemImage: "pause.fill")
                        }
                    } else if item.state == .paused || item.state == .failed {
                        Button { coordinator.resume(id: item.id) } label: {
                            Label("Resume", systemImage: "play.fill")
                        }
                    }
                    if item.kind == .httpBoost && (item.state == .paused || item.state == .failed) {
                        Button(action: onUpdateExpiredLink) {
                            Label("Update Expired Link", systemImage: "link.badge.plus")
                        }
                    }
                    if item.kind == .torrent {
                        Button(action: onInspectTorrent) {
                            Label("Files & Peers", systemImage: "list.bullet.rectangle")
                        }
                    }
                    Button(role: .destructive) {
                        coordinator.delete(id: item.id, removeFiles: true)
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.title3)
                        .foregroundStyle(tokens.textSecondary)
                }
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
                    .font(tokens.telemetryFont(size: 11, weight: .medium))
                    .foregroundStyle(tokens.textSecondary)

                Spacer()

                if item.state == .downloading {
                    if item.kind == .httpBoost {
                        Text("W \(settings.speedUnit.format(bytesPerSec: item.wifiBytesPerSec)) · C \(settings.speedUnit.format(bytesPerSec: item.cellularBytesPerSec))")
                            .font(tokens.telemetryFont(size: 11, weight: .bold))
                            .foregroundStyle(tokens.accent)
                    } else if let st = item.torrentStats {
                        Text("\(settings.speedUnit.format(bytesPerSec: item.wifiBytesPerSec)) · \(st.peersConnected)p/\(st.seedsConnected)s")
                            .font(tokens.telemetryFont(size: 11, weight: .bold))
                            .foregroundStyle(tokens.cellularAccent)
                    }
                } else {
                    Text("\(Int(item.progress * 100))%")
                        .font(tokens.telemetryFont(size: 11, weight: .bold))
                        .foregroundStyle(tokens.textPrimary)
                }
            }

            if let err = item.errorMessage {
                Text(err)
                    .font(.caption2)
                    .foregroundStyle(tokens.danger)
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
        return Text(item.state.rawValue.uppercased())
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
