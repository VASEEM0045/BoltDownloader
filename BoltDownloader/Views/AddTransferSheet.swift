import SwiftUI
import UniformTypeIdentifiers

struct AddTransferSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var themeManager: ThemeManager
    @EnvironmentObject private var coordinator: DownloadCoordinator
    @EnvironmentObject private var settings: AppSettings

    @State private var inputURL: String = ""
    @State private var referrerURL: String = ""
    @State private var expectedSHA256: String = ""
    @State private var boostEnabled: Bool = true
    @State private var showingTorrentPicker = false

    var body: some View {
        let tokens = themeManager.tokens

        NavigationStack {
            ZStack {
                tokens.background.ignoresSafeArea()

                ScrollView {
                    VStack(spacing: 16) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("URL or Magnet Link")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(tokens.textSecondary)

                            TextField("https://... or magnet:?xt=...", text: $inputURL, axis: .vertical)
                                .lineLimit(2...4)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .font(tokens.telemetryFont(size: 14, weight: .medium))
                                .foregroundStyle(tokens.textPrimary)
                                .padding(12)
                                .boltCard(tokens, elevated: true)

                            HStack {
                                Button {
                                    if let clip = UIPasteboard.general.string {
                                        inputURL = clip
                                    }
                                } label: {
                                    Label("Paste Clipboard", systemImage: "doc.on.clipboard")
                                        .font(.caption.weight(.semibold))
                                }
                                .buttonStyle(.bordered)

                                Spacer()

                                Button {
                                    showingTorrentPicker = true
                                } label: {
                                    Label("Import .torrent", systemImage: "doc.badge.plus")
                                        .font(.caption.weight(.semibold))
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                        .padding(14)
                        .boltCard(tokens)

                        if !inputURL.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix("magnet:") {
                            VStack(alignment: .leading, spacing: 12) {
                                Toggle(isOn: $boostEnabled) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Label("Dual-Radio Boost (\(settings.downloadPartsCount) parts)", systemImage: "antenna.radiowaves.left.and.right")
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(tokens.textPrimary)
                                        Text("Bond Wi-Fi + Cellular range streams simultaneously")
                                            .font(.caption)
                                            .foregroundStyle(tokens.textSecondary)
                                    }
                                }
                                .tint(tokens.accent)

                                Divider().overlay(tokens.border)

                                VStack(alignment: .leading, spacing: 6) {
                                    Text("Referrer Page URL (Optional, for Expired Link Refresh)")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(tokens.textSecondary)
                                    TextField("https://source-page.example/...", text: $referrerURL)
                                        .textInputAutocapitalization(.never)
                                        .autocorrectionDisabled()
                                        .font(tokens.telemetryFont(size: 11, weight: .regular))
                                        .foregroundStyle(tokens.textPrimary)
                                        .padding(10)
                                        .boltCard(tokens, elevated: true)
                                }

                                VStack(alignment: .leading, spacing: 6) {
                                    Text("Expected SHA-256 (Optional)")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(tokens.textSecondary)
                                    TextField("64-character hex or .sha256 line", text: $expectedSHA256)
                                        .textInputAutocapitalization(.never)
                                        .autocorrectionDisabled()
                                        .font(tokens.telemetryFont(size: 12, weight: .regular))
                                        .foregroundStyle(tokens.textPrimary)
                                        .padding(10)
                                        .boltCard(tokens, elevated: true)
                                }
                            }
                            .padding(14)
                            .boltCard(tokens)
                        }

                        Button {
                            let cleanInput = inputURL.trimmingCharacters(in: .whitespacesAndNewlines)
                            let isMagnet = cleanInput.lowercased().hasPrefix("magnet:")
                            let sha = expectedSHA256.isEmpty ? nil : expectedSHA256
                            let ref = referrerURL.isEmpty ? nil : referrerURL
                            let boost = boostEnabled
                            dismiss()
                            if isMagnet {
                                Task { @MainActor in
                                    try? await Task.sleep(nanoseconds: 350_000_000)
                                    coordinator.addInput(cleanInput, expectedSHA256: sha, boostEnabled: boost, referrerURL: ref)
                                }
                            } else {
                                coordinator.addInput(cleanInput, expectedSHA256: sha, boostEnabled: boost, referrerURL: ref)
                            }
                        } label: {
                            HStack {
                                Image(systemName: "bolt.fill")
                                Text(inputURL.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix("magnet:") ? "Inspect Magnet Contents" : "Start Transfer")
                                    .fontWeight(.bold)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(tokens.accent)
                            .foregroundStyle(tokens.isLight ? .white : .black)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .disabled(inputURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    .padding(16)
                }
            }
            .navigationTitle("New Transfer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .onAppear {
                boostEnabled = settings.dualBoostByDefault
            }
            .fileImporter(
                isPresented: $showingTorrentPicker,
                allowedContentTypes: [
                    UTType(filenameExtension: "torrent"),
                    UTType("org.bittorrent.torrent"),
                    .data,
                    .item
                ].compactMap { $0 },
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    if let first = urls.first {
                        coordinator.beginTorrentFilePreview(url: first, presentDelaySeconds: 0.35)
                        dismiss()
                    }
                case .failure(let error):
                    coordinator.bannerMessage = "Could not open file: \(error.localizedDescription)"
                }
            }
        }
    }
}
