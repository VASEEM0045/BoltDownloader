import SwiftUI

struct TorrentDetailSheet: View {
    let itemID: UUID

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var themeManager: ThemeManager
    @EnvironmentObject private var coordinator: DownloadCoordinator
    @EnvironmentObject private var settings: AppSettings

    private var item: DownloadItem? {
        coordinator.items.first(where: { $0.id == itemID })
    }

    var body: some View {
        let tokens = themeManager.tokens

        NavigationStack {
            ZStack {
                tokens.background.ignoresSafeArea()

                if let item, let stats = item.torrentStats {
                    ScrollView {
                        VStack(spacing: 14) {
                            // Telemetry Grid
                            VStack(spacing: 10) {
                                HStack {
                                    statCell(title: "Download", value: settings.speedUnit.format(bytesPerSec: item.wifiBytesPerSec), color: tokens.wifiAccent, tokens: tokens)
                                    statCell(title: "Upload", value: settings.speedUnit.format(bytesPerSec: stats.uploadBytesPerSec), color: tokens.cellularAccent, tokens: tokens)
                                }
                                HStack {
                                    statCell(title: "Peers / Seeds", value: "\(stats.peersConnected) / \(stats.seedsConnected)", color: tokens.textPrimary, tokens: tokens)
                                    statCell(title: "State", value: stats.stateString, color: tokens.accent, tokens: tokens)
                                }
                                if settings.disableTorrentSeedingPermanently {
                                    Label("Seeding Disabled Permanently (Download-Only Rule Active)", systemImage: "shield.checkmark.fill")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(tokens.success)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                Text("InfoHash: \(stats.infoHash)")
                                    .font(tokens.telemetryFont(size: 11, weight: .regular))
                                    .foregroundStyle(tokens.textSecondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(14)
                            .boltCard(tokens)

                            // Files & Selective Priorities
                            VStack(alignment: .leading, spacing: 10) {
                                Text("Torrent Files (\(stats.files.count))")
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(tokens.textPrimary)

                                if stats.files.isEmpty {
                                    Text("Waiting for torrent metadata from peers/DHT...")
                                        .font(.caption)
                                        .foregroundStyle(tokens.textSecondary)
                                        .padding(.vertical, 12)
                                } else {
                                    ForEach(stats.files) { file in
                                        VStack(alignment: .leading, spacing: 6) {
                                            HStack {
                                                Text(file.path)
                                                    .font(.caption.weight(.semibold))
                                                    .foregroundStyle(tokens.textPrimary)
                                                    .lineLimit(2)
                                                Spacer()
                                                Picker("Priority", selection: Binding(
                                                    get: { file.priority },
                                                    set: { newPrio in
                                                        coordinator.setTorrentFilePriority(id: item.id, fileIndex: file.id, priority: newPrio)
                                                    }
                                                )) {
                                                    Text("Skip").tag(0)
                                                    Text("Low").tag(1)
                                                    Text("Normal").tag(4)
                                                    Text("High").tag(7)
                                                }
                                                .pickerStyle(.menu)
                                                .tint(tokens.accent)
                                            }

                                            ProgressView(value: file.progress)
                                                .tint(file.priority == 0 ? tokens.textSecondary : tokens.accent)

                                            HStack {
                                                Text(ByteCountFormatter.string(fromByteCount: file.downloaded, countStyle: .file))
                                                Text("/")
                                                Text(ByteCountFormatter.string(fromByteCount: file.size, countStyle: .file))
                                                Spacer()
                                                Text("\(Int(file.progress * 100))%")
                                            }
                                            .font(tokens.telemetryFont(size: 10, weight: .medium))
                                            .foregroundStyle(tokens.textSecondary)
                                        }
                                        .padding(10)
                                        .boltCard(tokens, elevated: true)
                                    }
                                }
                            }
                            .padding(14)
                            .boltCard(tokens)
                        }
                        .padding(16)
                    }
                } else {
                    Text("Transfer unavailable")
                        .foregroundStyle(tokens.textSecondary)
                }
            }
            .navigationTitle(item?.title ?? "Torrent Details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func statCell(title: String, value: String, color: Color, tokens: BoltThemeTokens) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(tokens.textSecondary)
            Text(value)
                .font(tokens.telemetryFont(size: 14, weight: .bold))
                .foregroundStyle(color)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .boltCard(tokens, elevated: true)
    }
}
