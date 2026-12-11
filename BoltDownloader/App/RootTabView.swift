import SwiftUI

enum BoltTab: String, CaseIterable, Identifiable {
    case transfers = "Transfers"
    case browser = "Browser"
    case studio = "Studio"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .transfers: return "bolt.horizontal.circle.fill"
        case .browser: return "safari.fill"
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

                SettingsView()
                    .opacity(selectedTab == .studio ? 1 : 0)
                    .allowsHitTesting(selectedTab == .studio)
                    .zIndex(selectedTab == .studio ? 1 : 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.bottom, 56)

            // Ultra-Compact Slim Icon-Only Glassmorphism Pill Dock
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
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                                selectedTab = tab
                            }
                        } label: {
                            Image(systemName: tab.icon)
                                .font(.system(size: 16, weight: .semibold))
                                .frame(width: 48, height: 34)
                                .foregroundStyle(isSelected ? (tokens.isLight ? Color.white : Color.black) : tokens.textSecondary)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(isSelected ? tokens.accent : Color.clear)
                                )
                        }
                        .accessibilityLabel(tab.rawValue)
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 5)
                .background(
                    ZStack {
                        Capsule(style: .continuous)
                            .fill(.ultraThinMaterial)
                        Capsule(style: .continuous)
                            .fill(tokens.surface.opacity(tokens.isLight ? 0.55 : 0.42))
                    }
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(Color.white.opacity(tokens.isLight ? 0.55 : 0.16), lineWidth: 0.8)
                )
                .shadow(color: Color.black.opacity(0.32), radius: 14, y: 6)
                .padding(.bottom, 4)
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
        .onChange(of: coordinator.requestedBrowserNavigationURL) { _, newURL in
            if newURL != nil {
                selectedTab = .browser
            }
        }
    }
}
