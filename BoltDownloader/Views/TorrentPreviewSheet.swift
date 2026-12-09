import SwiftUI

struct TorrentPreviewSheet: View {
    let preview: PendingTorrentPreview

    @EnvironmentObject private var themeManager: ThemeManager
    @EnvironmentObject private var coordinator: DownloadCoordinator
    @State private var selectedIndices: Set<Int> = []
    @State private var didInitializeSelection = false

    private var currentPreview: PendingTorrentPreview {
        coordinator.pendingTorrentPreview ?? preview
    }

    private var allSelected: Bool {
        let files = currentPreview.files
        return !files.isEmpty && selectedIndices.count == files.count
    }

    private var selectedTotalBytes: Int64 {
        currentPreview.files
            .filter { selectedIndices.contains($0.id) }
            .reduce(Int64(0)) { $0 + $1.size }
    }

    var body: some View {
        let tokens = themeManager.tokens
        let active = currentPreview

        NavigationStack {
            ZStack {
                tokens.background.ignoresSafeArea()

                VStack(spacing: 12) {
                    // Torrent Summary Header
                    VStack(alignment: .leading, spacing: 6) {
                        Text(active.title)
                            .font(.headline)
                            .foregroundStyle(tokens.textPrimary)
                            .lineLimit(2)

                        HStack {
                            Text("InfoHash: \(active.infoHash.prefix(16))...")
                                .font(tokens.telemetryFont(size: 11, weight: .medium))
                                .foregroundStyle(tokens.textSecondary)
                            Spacer()
                            Text(active.totalBytes > 0 ? ByteCountFormatter.string(fromByteCount: active.totalBytes, countStyle: .file) : "Size pending")
                                .font(tokens.telemetryFont(size: 12, weight: .bold))
                                .foregroundStyle(tokens.accent)
                        }
                    }
                    .padding(14)
                    .boltCard(tokens)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)

                    if !active.isMetadataReady || active.files.isEmpty {
                        Spacer()
                        VStack(spacing: 12) {
                            ProgressView()
                                .scaleEffect(1.2)
                                .tint(tokens.accent)
                            Text("Fetching torrent contents from peers & DHT...")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(tokens.textPrimary)
                            Text("Connected peers: \(active.peersConnected) · No file data is downloaded until you choose files.")
                                .font(.caption)
                                .multilineTextAlignment(.center)
                                .foregroundStyle(tokens.textSecondary)
                        }
                        .padding(24)
                        Spacer()
                    } else {
                        // Select All / Summary Bar
                        HStack {
                            Button {
                                if allSelected {
                                    selectedIndices.removeAll()
                                } else {
                                    selectedIndices = Set(active.files.map { $0.id })
                                }
                            } label: {
                                Label(
                                    allSelected ? "Deselect All" : "Select All (\(active.files.count))",
                                    systemImage: allSelected ? "checkmark.square.fill" : "square"
                                )
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(tokens.accent)
                            }

                            Spacer()

                            Text("\(selectedIndices.count)/\(active.files.count) · \(ByteCountFormatter.string(fromByteCount: selectedTotalBytes, countStyle: .file))")
                                .font(tokens.telemetryFont(size: 11, weight: .semibold))
                                .foregroundStyle(tokens.textSecondary)
                        }
                        .padding(.horizontal, 18)

                        // File Checkmark List
                        ScrollView {
                            LazyVStack(spacing: 8) {
                                ForEach(active.files) { file in
                                    let isChecked = selectedIndices.contains(file.id)
                                    let desc = FileTypeHelper.describe(filename: file.path)
                                    Button {
                                        if isChecked {
                                            selectedIndices.remove(file.id)
                                        } else {
                                            selectedIndices.insert(file.id)
                                        }
                                    } label: {
                                        HStack(spacing: 10) {
                                            Image(systemName: isChecked ? "checkmark.circle.fill" : "circle")
                                                .font(.title3)
                                                .foregroundStyle(isChecked ? tokens.accent : tokens.textSecondary)

                                            Image(systemName: desc.systemImage)
                                                .font(.subheadline)
                                                .foregroundStyle(desc.tint)
                                                .frame(width: 24)

                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(file.path)
                                                    .font(.caption.weight(.semibold))
                                                    .foregroundStyle(tokens.textPrimary)
                                                    .multilineTextAlignment(.leading)
                                                    .lineLimit(2)
                                                Text("\(desc.extLabel) · \(ByteCountFormatter.string(fromByteCount: file.size, countStyle: .file))")
                                                    .font(tokens.telemetryFont(size: 10, weight: .medium))
                                                    .foregroundStyle(tokens.textSecondary)
                                            }
                                            Spacer()
                                        }
                                        .padding(11)
                                        .boltCard(tokens, elevated: isChecked)
                                    }
                                }
                            }
                            .padding(.horizontal, 16)
                        }

                        Button {
                            coordinator.confirmTorrentPreview(selectedIndices: Array(selectedIndices).sorted())
                        } label: {
                            HStack {
                                Image(systemName: "arrow.down.circle.fill")
                                Text("Download Now (\(selectedIndices.count) \(selectedIndices.count == 1 ? "file" : "files"))")
                                    .fontWeight(.bold)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(selectedIndices.isEmpty ? tokens.textSecondary.opacity(0.3) : tokens.accent)
                            .foregroundStyle(tokens.isLight ? .white : .black)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .disabled(selectedIndices.isEmpty)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 12)
                    }
                }
            }
            .navigationTitle("Select Torrent Files")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        coordinator.cancelTorrentPreview()
                    }
                }
            }
            .onAppear {
                if !didInitializeSelection && !active.files.isEmpty {
                    selectedIndices = Set(active.files.map { $0.id })
                    didInitializeSelection = true
                }
            }
            .onChange(of: currentPreview.files.count) { _, newCount in
                if !didInitializeSelection && newCount > 0 {
                    selectedIndices = Set(currentPreview.files.map { $0.id })
                    didInitializeSelection = true
                }
            }
        }
        .interactiveDismissDisabled()
    }
}
