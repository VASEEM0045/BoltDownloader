import SwiftUI

enum BoltTab: String, CaseIterable, Identifiable {
    case transfers = "Transfers"
    case browser = "Browser"
    case vault = "Vault"
    case studio = "Studio"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .transfers: return "bolt.horizontal.circle.fill"
        case .browser: return "safari.fill"
        case .vault: return "externaldrive.fill"
        case .studio: return "paintpalette.fill"
        }
    }
}

struct RootTabView: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @EnvironmentObject private var coordinator: DownloadCoordinator
    @State private var selectedTab: BoltTab = .transfers

    var body: some View {
        let tokens = themeManager.tokens

        ZStack(alignment: .bottom) {
            tokens.background.ignoresSafeArea()

            ZStack {
                TransfersView(onOpenBrowserForRefresh: {
                    selectedTab = .browser
                })
                .opacity(selectedTab == .transfers ? 1 : 0)
                .allowsHitTesting(selectedTab == .transfers)
                .zIndex(selectedTab == .transfers ? 1 : 0)

                BrowserView(onTransferQueued: {
                    selectedTab = .transfers
                })
                .opacity(selectedTab == .browser ? 1 : 0)
                .allowsHitTesting(selectedTab == .browser)
                .zIndex(selectedTab == .browser ? 1 : 0)

                VaultView()
                    .opacity(selectedTab == .vault ? 1 : 0)
                    .allowsHitTesting(selectedTab == .vault)
                    .zIndex(selectedTab == .vault ? 1 : 0)

                SettingsView()
                    .opacity(selectedTab == .studio ? 1 : 0)
                    .allowsHitTesting(selectedTab == .studio)
                    .zIndex(selectedTab == .studio ? 1 : 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.bottom, 74)

            // Custom Studio Dock
            VStack(spacing: 8) {
                if let banner = coordinator.bannerMessage {
                    HStack(spacing: 8) {
                        Image(systemName: "info.circle.fill")
                            .foregroundStyle(tokens.accent)
                        Text(banner)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(tokens.textPrimary)
                            .lineLimit(2)
                        Spacer()
                        Button {
                            coordinator.bannerMessage = nil
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption2.bold())
                                .foregroundStyle(tokens.textSecondary)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .boltCard(tokens, elevated: true)
                    .padding(.horizontal, 16)
                }

                HStack(spacing: 6) {
                    ForEach(BoltTab.allCases) { tab in
                        let isSelected = selectedTab == tab
                        Button {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                                selectedTab = tab
                            }
                        } label: {
                            VStack(spacing: 4) {
                                Image(systemName: tab.icon)
                                    .font(.system(size: 18, weight: .semibold))
                                Text(tab.rawValue)
                                    .font(.system(size: 10, weight: .semibold))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .foregroundStyle(isSelected ? (tokens.isLight ? Color.white : Color.black) : tokens.textSecondary)
                            .background(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(isSelected ? tokens.accent : Color.clear)
                            )
                        }
                    }
                }
                .padding(6)
                .background(tokens.surface)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(tokens.border, lineWidth: 1)
                )
                .padding(.horizontal, 14)
                .padding(.bottom, 6)
            }
        }
        .tint(tokens.accent)
        .sheet(item: $coordinator.pendingTorrentPreview) { preview in
            TorrentPreviewSheet(preview: preview)
        }
        .onChange(of: coordinator.refreshingLinkForItemID) { _, newID in
            if newID != nil {
                selectedTab = .browser
            }
        }
    }
}
