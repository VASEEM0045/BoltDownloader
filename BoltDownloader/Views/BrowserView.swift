import SwiftUI
import UIKit
import UniformTypeIdentifiers
import WebKit

struct BrowserView: View {
    let onTransferQueued: () -> Void

    @EnvironmentObject private var themeManager: ThemeManager
    @EnvironmentObject private var coordinator: DownloadCoordinator
    @EnvironmentObject private var settings: AppSettings
    @StateObject private var browser = BoltBrowserStore.shared
    @State private var showingTabsSheet = false
    @State private var showingLibrarySheet = false
    @State private var showingMediaSheet = false
    @State private var showingAdvancedSheet = false
    @State private var showingFileGrabberSheet = false

    var body: some View {
        let tokens = themeManager.tokens
        let currentURL = browser.activeTab?.urlString ?? ""
        let currentTitle = browser.activeTab?.title ?? ""
        let isStarred = browser.isBookmarked(currentURL)
        let mediaCount = browser.activeDetectedMedia.count

        let activeUA = settings.effectiveUserAgent(desktopMode: browser.desktopModeEnabled)
        let uaScript = settings.navigatorSpoofScript(desktopMode: browser.desktopModeEnabled)

        NavigationStack {
            ZStack {
                tokens.background.ignoresSafeArea()

                VStack(spacing: 0) {
                    if let refreshingID = coordinator.refreshingLinkForItemID,
                       let item = coordinator.items.first(where: { $0.id == refreshingID }) {
                        HStack(spacing: 8) {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .foregroundStyle(tokens.warning)
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Link Refresh Mode")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(tokens.textPrimary)
                                Text("Tap the fresh download link for \(item.title)")
                                    .font(.caption2)
                                    .foregroundStyle(tokens.textSecondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Button("Cancel") {
                                coordinator.cancelBrowserLinkRefresh()
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(tokens.danger)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(tokens.warning.opacity(0.14))
                    }

                    // Main Page Stage (Screenshot-style Homepage OR Live WebView)
                    ZStack {
                        ForEach(browser.tabs) { tab in
                            BoltWebViewContainer(
                                tabID: tab.id,
                                initialURLString: tab.urlString,
                                adGuardEnabled: settings.adGuardEnabled,
                                desktopMode: browser.desktopModeEnabled,
                                customUserAgent: settings.strictUserAgentEnforcement ? activeUA : nil,
                                navigatorSpoofScript: settings.strictUserAgentEnforcement ? uaScript : nil,
                                store: browser,
                                onCompletedRefresh: onTransferQueued
                            )
                            .opacity((tab.id == browser.activeTabID && !browser.isShowingHomePage) ? 1 : 0)
                            .allowsHitTesting(tab.id == browser.activeTabID && !browser.isShowingHomePage)
                            .zIndex(tab.id == browser.activeTabID ? 1 : 0)
                        }

                        if browser.isShowingHomePage {
                            BoltBrowserHomeView(
                                browser: browser,
                                tokens: tokens,
                                adGuardEnabled: settings.adGuardEnabled,
                                onToggleAdBlock: {
                                    settings.adGuardEnabled.toggle()
                                }
                            )
                            .zIndex(2)
                        }

                        if !browser.isShowingHomePage && browser.isToolbarCollapsed {
                            VStack {
                                Spacer()
                                HStack {
                                    Spacer()
                                    Button {
                                        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                                            browser.isToolbarCollapsed = false
                                        }
                                    } label: {
                                        HStack(spacing: 6) {
                                            Image(systemName: "chevron.up")
                                                .font(.system(size: 11, weight: .bold))
                                            if let host = URL(string: currentURL)?.host, !host.isEmpty {
                                                Text(host)
                                                    .font(tokens.telemetryFont(size: 10, weight: .semibold))
                                                    .lineLimit(1)
                                            }
                                            if mediaCount > 0 {
                                                Circle()
                                                    .fill(tokens.accent)
                                                    .frame(width: 6, height: 6)
                                            }
                                        }
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 7)
                                        .background(.ultraThinMaterial)
                                        .foregroundStyle(tokens.textPrimary)
                                        .clipShape(Capsule(style: .continuous))
                                        .overlay(
                                            Capsule(style: .continuous)
                                                .strokeBorder(tokens.border, lineWidth: 1)
                                        )
                                        .shadow(color: .black.opacity(0.28), radius: 8, y: 3)
                                    }
                                    .padding(.trailing, 14)
                                    .padding(.bottom, 10)
                                }
                            }
                            .zIndex(3)
                            .transition(.opacity.combined(with: .scale(scale: 0.92)))
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    if browser.isLoading && !browser.isShowingHomePage {
                        ProgressView(value: browser.loadProgress)
                            .tint(tokens.accent)
                            .padding(.horizontal, 16)
                            .padding(.bottom, 4)
                    }

                    // Bottom Omnibar + Nav & Tab Bar (Smart Auto-Hide on Scroll for Full Page View)
                    if browser.isShowingHomePage || !browser.isToolbarCollapsed {
                        VStack(spacing: 8) {
                        // Row 1: Pill URL / Search Bar
                        HStack(spacing: 8) {
                            Image(systemName: "globe")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(tokens.textSecondary)

                            SelectableURLTextField(
                                text: $browser.addressText,
                                placeholder: "Search or enter address",
                                textColor: UIColor(tokens.textPrimary),
                                placeholderColor: UIColor(tokens.textSecondary),
                                tintColor: UIColor(tokens.accent),
                                focusTrigger: browser.focusAddressBarTrigger,
                                onSubmit: {
                                    browser.navigate(to: browser.addressText)
                                },
                                onShare: { url in
                                    browser.shareSheetURL = url
                                }
                            )
                            .frame(height: 22)

                            if mediaCount > 0 {
                                Button {
                                    showingMediaSheet = true
                                } label: {
                                    HStack(spacing: 3) {
                                        Image(systemName: "play.fill")
                                            .font(.system(size: 9, weight: .bold))
                                        Text("\(mediaCount)")
                                            .font(tokens.telemetryFont(size: 10, weight: .bold))
                                    }
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 4)
                                    .background(tokens.accent)
                                    .foregroundStyle(tokens.isLight ? Color.white : Color.black)
                                    .clipShape(Capsule())
                                }
                            } else {
                                Button {
                                    showingMediaSheet = true
                                } label: {
                                    Image(systemName: "play.square.stack")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(tokens.textSecondary)
                                }
                            }

                            if !browser.isShowingHomePage {
                                Button {
                                    browser.toggleBookmark(title: currentTitle, urlString: currentURL)
                                } label: {
                                    Image(systemName: isStarred ? "star.fill" : "star")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(isStarred ? tokens.warning : tokens.textSecondary)
                                }

                                Button {
                                    if browser.isLoading {
                                        browser.webViews[browser.activeTabID]?.stopLoading()
                                    } else {
                                        browser.webViews[browser.activeTabID]?.reload()
                                    }
                                } label: {
                                    Image(systemName: browser.isLoading ? "xmark" : "arrow.clockwise")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(tokens.textSecondary)
                                }
                            }

                            Button {
                                showingLibrarySheet = true
                            } label: {
                                Image(systemName: "book.closed")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(tokens.textSecondary)
                            }

                            Button {
                                showingAdvancedSheet = true
                            } label: {
                                Image(systemName: "ellipsis.circle")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(tokens.textPrimary)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(tokens.surfaceElevated)
                        .clipShape(Capsule(style: .continuous))
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(tokens.border, lineWidth: 1)
                        )

                        // Row 2: Slim 4-Slot Nav & Tab Pill (<  >  +  ❐ N)
                        HStack(spacing: 0) {
                            Button {
                                browser.webViews[browser.activeTabID]?.goBack()
                            } label: {
                                Image(systemName: "chevron.left")
                                    .frame(maxWidth: .infinity, minHeight: 36)
                            }
                            .disabled(!browser.canGoBack)
                            .opacity(browser.canGoBack ? 1.0 : 0.4)

                            Button {
                                browser.webViews[browser.activeTabID]?.goForward()
                            } label: {
                                Image(systemName: "chevron.right")
                                    .frame(maxWidth: .infinity, minHeight: 36)
                            }
                            .disabled(!browser.canGoForward)
                            .opacity(browser.canGoForward ? 1.0 : 0.4)

                            Button {
                                browser.addTab(urlString: BoltBrowserStore.homeURLString)
                            } label: {
                                Image(systemName: "plus.circle")
                                    .frame(maxWidth: .infinity, minHeight: 36)
                            }

                            Button {
                                showingTabsSheet = true
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "square.on.square")
                                    Text("\(browser.tabs.count)")
                                        .font(tokens.telemetryFont(size: 12, weight: .bold))
                                }
                                .frame(maxWidth: .infinity, minHeight: 36)
                            }
                        }
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(tokens.textPrimary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(tokens.surface)
                        .clipShape(Capsule(style: .continuous))
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(tokens.border, lineWidth: 1)
                        )
                        }
                        .padding(.horizontal, 14)
                        .padding(.top, 6)
                        .padding(.bottom, 8)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .onChange(of: coordinator.requestedBrowserNavigationURL) { _, targetURL in
                if let targetURL {
                    coordinator.requestedBrowserNavigationURL = nil
                    browser.navigate(to: targetURL)
                }
            }
            .onAppear {
                if let targetURL = coordinator.requestedBrowserNavigationURL {
                    coordinator.requestedBrowserNavigationURL = nil
                    browser.navigate(to: targetURL)
                }
            }
            .sheet(isPresented: $showingTabsSheet) {
                BrowserTabsSheet(browser: browser)
            }
            .sheet(isPresented: $showingLibrarySheet) {
                BrowserLibrarySheet(browser: browser)
            }
            .sheet(isPresented: $showingMediaSheet) {
                DetectedMediaSheet(
                    browser: browser,
                    onPlayMedia: { media in
                        showingMediaSheet = false
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 200_000_000)
                            browser.openInCustomPlayer(
                                urlString: media.urlString,
                                title: media.title,
                                isHLS: media.isHLS,
                                isAudio: media.isAudio,
                                referrer: media.referrerURL
                            )
                        }
                    },
                    onDownloadMedia: { media in
                        coordinator.addInput(
                            media.urlString,
                            expectedSHA256: nil,
                            boostEnabled: settings.dualBoostByDefault,
                            customFilename: media.isHLS ? "\(media.title).mp4" : nil,
                            referrerURL: media.referrerURL
                        )
                        showingMediaSheet = false
                        onTransferQueued()
                    }
                )
            }
            .sheet(item: $browser.activePlayerSource) { mediaSource in
                CustomMediaPlayerSheet(
                    source: mediaSource,
                    onGoToDownloads: onTransferQueued
                )
            }
            .sheet(isPresented: $showingAdvancedSheet) {
                BrowserAdvancedSheet(
                    browser: browser,
                    onOpenFileGrabber: {
                        showingAdvancedSheet = false
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 300_000_000)
                            showingFileGrabberSheet = true
                        }
                    }
                )
            }
            .sheet(isPresented: $showingFileGrabberSheet) {
                FileGrabberSheet(
                    browser: browser,
                    onQueueLinks: { selected in
                        for item in selected {
                            coordinator.addInput(
                                item.urlString,
                                expectedSHA256: nil,
                                boostEnabled: settings.dualBoostByDefault,
                                customFilename: item.filename,
                                referrerURL: item.referrerURL
                            )
                        }
                        showingFileGrabberSheet = false
                        onTransferQueued()
                    }
                )
            }
            .sheet(item: $browser.pendingPrompt) { prompt in
                DownloadConfirmSheet(
                    initialPrompt: prompt,
                    onConfirm: { latestPrompt, finalFilename, boostEnabled in
                        coordinator.addInput(
                            latestPrompt.urlString,
                            expectedSHA256: nil,
                            boostEnabled: boostEnabled,
                            customFilename: finalFilename,
                            knownSize: latestPrompt.totalBytes,
                            supportsByteRanges: latestPrompt.supportsByteRanges,
                            referrerURL: latestPrompt.referrerURL,
                            cookieHeader: latestPrompt.cookieHeader,
                            userAgent: latestPrompt.userAgent ?? settings.effectiveUserAgent(desktopMode: browser.desktopModeEnabled)
                        )
                        browser.pendingPrompt = nil
                        onTransferQueued()
                    },
                    onCancel: {
                        browser.pendingPrompt = nil
                    }
                )
            }
            .sheet(item: Binding(
                get: { browser.shareSheetURL.map { IdentifiableURL(url: $0) } },
                set: { browser.shareSheetURL = $0?.url }
            )) { wrapped in
                ShareActivitySheet(url: wrapped.url)
            }
        }
    }
}

private struct BoltBrowserHomeView: View {
    @ObservedObject var browser: BoltBrowserStore
    let tokens: BoltThemeTokens
    let adGuardEnabled: Bool
    let onToggleAdBlock: () -> Void

    private let quickLinks: [(title: String, url: String, icon: String, tint: Color)] = [
        ("DuckDuckGo", "https://duckduckgo.com", "magnifyingglass.circle.fill", Color(hex: 0xF59E0B)),
        ("Google", "https://www.google.com", "globe", Color(hex: 0x3B82F6)),
        ("Archive.org", "https://archive.org", "books.vertical.fill", Color(hex: 0x06B6D4)),
        ("GitHub", "https://github.com", "chevron.left.forwardslash.chevron.right", Color(hex: 0x10B981))
    ]

    private let columns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                Spacer(minLength: 28)

                // Top Globe Icon Tile
                Image(systemName: "globe")
                    .font(.system(size: 28, weight: .medium))
                    .foregroundStyle(tokens.accent)
                    .frame(width: 58, height: 58)
                    .background(tokens.accent.opacity(0.14))
                    .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))

                VStack(spacing: 6) {
                    Text("Bolt Browser")
                        .font(.title2.weight(.bold))
                        .foregroundStyle(tokens.textPrimary)

                    Text("Search with DuckDuckGo or enter any website address.")
                        .font(.caption)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(tokens.textSecondary)
                        .padding(.horizontal, 24)
                }

                // Primary Accent Pill CTA
                Button {
                    browser.focusAddressBarTrigger += 1
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.subheadline.weight(.semibold))
                        Text("Search or Enter Address")
                            .font(.subheadline.weight(.bold))
                    }
                    .padding(.horizontal, 22)
                    .padding(.vertical, 12)
                    .background(tokens.accent)
                    .foregroundStyle(tokens.isLight ? Color.white : Color.black)
                    .clipShape(Capsule(style: .continuous))
                }

                // 2x2 Quick Access Tiles (DuckDuckGo, Google, Archive.org, GitHub)
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(quickLinks, id: \.title) { link in
                        Button {
                            browser.navigate(to: link.url)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: link.icon)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(link.tint)
                                    .frame(width: 32, height: 32)
                                    .background(link.tint.opacity(0.16))
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                                Text(link.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(tokens.textPrimary)
                                    .lineLimit(1)

                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 11)
                            .background(tokens.surfaceElevated)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(tokens.border, lineWidth: 1)
                            )
                        }
                    }
                }
                .padding(.horizontal, 22)

                // AdBlocker Status Pill
                Button(action: onToggleAdBlock) {
                    HStack(spacing: 6) {
                        Image(systemName: adGuardEnabled ? "shield.lefthalf.filled" : "shield.slash")
                            .font(.caption.weight(.semibold))
                        Text(adGuardEnabled ? "AdBlocker Blocking Active" : "AdBlocker Disabled (Tap to Enable)")
                            .font(.caption.weight(.medium))
                    }
                    .foregroundStyle(adGuardEnabled ? tokens.textSecondary : tokens.warning)
                    .padding(.top, 4)
                }

                Spacer(minLength: 16)
            }
            .frame(maxWidth: .infinity)
        }
        .background(tokens.background)
    }
}

private struct IdentifiableURL: Identifiable {
    let id = UUID()
    let url: URL
}

private struct ShareActivitySheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

// MARK: - Caught Music / Video / HLS Media Sheet (Req #2)

private struct DetectedMediaSheet: View {
    @ObservedObject var browser: BoltBrowserStore
    let onPlayMedia: (DetectedMediaItem) -> Void
    let onDownloadMedia: (DetectedMediaItem) -> Void

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var themeManager: ThemeManager
    @State private var isRefreshing = false

    var body: some View {
        let tokens = themeManager.tokens
        let items = browser.activeDetectedMedia

        NavigationStack {
            ZStack {
                tokens.background.ignoresSafeArea()

                if items.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "play.slash.fill")
                            .font(.system(size: 38))
                            .foregroundStyle(tokens.textSecondary)
                        Text("No Media Streams Caught Yet")
                            .font(.headline)
                            .foregroundStyle(tokens.textPrimary)
                        Text("Play a video or audio track on the webpage — Bolt automatically detects HLS (.m3u8), MP4, and audio links and converts HLS to MP4.")
                            .font(.caption)
                            .multilineTextAlignment(.center)
                            .foregroundStyle(tokens.textSecondary)

                        Button {
                            triggerRefresh()
                        } label: {
                            Label(isRefreshing ? "Scanning..." : "Refresh & Scan Page", systemImage: "arrow.clockwise")
                                .font(.caption.weight(.bold))
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(tokens.accent)
                        .disabled(isRefreshing)
                        .padding(.top, 4)
                    }
                    .padding(28)
                } else {
                    ScrollView {
                        VStack(spacing: 10) {
                            ForEach(items) { media in
                                let desc = FileTypeHelper.describe(
                                    filename: media.isHLS ? "\(media.title).mp4" : media.urlString
                                )
                                VStack(alignment: .leading, spacing: 8) {
                                    HStack(spacing: 10) {
                                        Image(systemName: media.isAudio ? "music.note" : desc.systemImage)
                                            .font(.title3)
                                            .foregroundStyle(media.isAudio ? Color(hex: 0xEC4899) : desc.tint)
                                            .frame(width: 34, height: 34)
                                            .background((media.isAudio ? Color(hex: 0xEC4899) : desc.tint).opacity(0.15))
                                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(media.title)
                                                .font(.subheadline.weight(.bold))
                                                .foregroundStyle(tokens.textPrimary)
                                                .lineLimit(2)

                                            HStack(spacing: 6) {
                                                Text(media.isHLS ? "HLS → MP4" : (media.isAudio ? "AUDIO" : "VIDEO"))
                                                    .font(.system(size: 9, weight: .black))
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 2)
                                                    .background(tokens.accent.opacity(0.18))
                                                    .foregroundStyle(tokens.accent)
                                                    .clipShape(Capsule())

                                                Text(URL(string: media.urlString)?.host ?? "")
                                                    .font(.caption2)
                                                    .foregroundStyle(tokens.textSecondary)
                                                    .lineLimit(1)
                                            }
                                        }
                                        Spacer()
                                    }

                                    Text(media.urlString)
                                        .font(tokens.telemetryFont(size: 10, weight: .regular))
                                        .foregroundStyle(tokens.textSecondary)
                                        .lineLimit(2)

                                    HStack(spacing: 8) {
                                        Button {
                                            UIPasteboard.general.string = media.urlString
                                        } label: {
                                            Label("Copy", systemImage: "doc.on.doc")
                                                .font(.caption.weight(.semibold))
                                        }
                                        .buttonStyle(.bordered)

                                        Spacer()

                                        Button {
                                            onPlayMedia(media)
                                        } label: {
                                            Label("Play", systemImage: "play.fill")
                                                .font(.caption.weight(.bold))
                                        }
                                        .buttonStyle(.bordered)
                                        .tint(tokens.accent)

                                        Button {
                                            onDownloadMedia(media)
                                        } label: {
                                            Label(media.isHLS ? "Download MP4" : "Download", systemImage: "arrow.down.circle.fill")
                                                .font(.caption.weight(.bold))
                                        }
                                        .buttonStyle(.borderedProminent)
                                        .tint(tokens.accent)
                                    }
                                }
                                .padding(12)
                                .boltCard(tokens)
                            }
                        }
                        .padding(16)
                    }
                }
            }
            .navigationTitle("Detected Media (\(items.count))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        triggerRefresh()
                    } label: {
                        if isRefreshing {
                            ProgressView().scaleEffect(0.8)
                        } else {
                            Label("Refresh", systemImage: "arrow.clockwise")
                        }
                    }
                    .disabled(isRefreshing)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func triggerRefresh() {
        guard !isRefreshing else { return }
        isRefreshing = true
        Task {
            await browser.rescanActivePageMedia()
            try? await Task.sleep(nanoseconds: 250_000_000)
            isRefreshing = false
        }
    }
}

// MARK: - Browser Advanced Options Sheet (Req #1, #3)

private struct BrowserAdvancedSheet: View {
    @ObservedObject var browser: BoltBrowserStore
    let onOpenFileGrabber: () -> Void

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var themeManager: ThemeManager
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        let tokens = themeManager.tokens

        NavigationStack {
            ZStack {
                tokens.background.ignoresSafeArea()

                ScrollView {
                    VStack(spacing: 14) {
                        // File Grabber Card
                        Button(action: onOpenFileGrabber) {
                            HStack(spacing: 12) {
                                Image(systemName: "tray.and.arrow.down.fill")
                                    .font(.title2)
                                    .foregroundStyle(tokens.accent)
                                    .frame(width: 42, height: 42)
                                    .background(tokens.accent.opacity(0.15))
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("File Grabber")
                                        .font(.subheadline.weight(.bold))
                                        .foregroundStyle(tokens.textPrimary)
                                    Text("Scan current page or any URL for videos, audio, archives, apps, and documents")
                                        .font(.caption)
                                        .foregroundStyle(tokens.textSecondary)
                                        .multilineTextAlignment(.leading)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .foregroundStyle(tokens.textSecondary)
                            }
                            .padding(14)
                            .boltCard(tokens)
                        }

                        // AdBlocker Control Card
                        VStack(alignment: .leading, spacing: 10) {
                            Toggle(isOn: $settings.adGuardEnabled) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Label("Powerful AdBlocker & Popup Shield", systemImage: "shield.checkered")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(tokens.textPrimary)
                                    Text(settings.adGuardEnabled
                                         ? "Active · Blocked \(browser.activeBlockedAdsCount) popups/ads on this tab"
                                         : "Off · Browsing as normal standard browser")
                                        .font(.caption)
                                        .foregroundStyle(tokens.textSecondary)
                                }
                            }
                            .tint(tokens.success)
                            .onChange(of: settings.adGuardEnabled) { _, _ in
                                Task { @MainActor in
                                    try? await Task.sleep(nanoseconds: 150_000_000)
                                    browser.webViews[browser.activeTabID]?.reload()
                                }
                            }

                            Divider().overlay(tokens.border)

                            Toggle(isOn: $browser.desktopModeEnabled) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Label("Request Desktop Site", systemImage: "desktopcomputer")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(tokens.textPrimary)
                                    Text("Use macOS Safari user-agent for desktop download links")
                                        .font(.caption)
                                        .foregroundStyle(tokens.textSecondary)
                                }
                            }
                            .tint(tokens.accent)
                            .onChange(of: browser.desktopModeEnabled) { _, _ in
                                Task { @MainActor in
                                    try? await Task.sleep(nanoseconds: 150_000_000)
                                    browser.webViews[browser.activeTabID]?.reload()
                                }
                            }

                            Divider().overlay(tokens.border)

                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Label("User-Agent Profile", systemImage: "person.text.rectangle")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(tokens.textPrimary)
                                    Spacer()
                                    Picker("UA", selection: $settings.userAgentPreset) {
                                        ForEach(BrowserUserAgentPreset.allCases) { preset in
                                            Text(preset.rawValue).tag(preset)
                                        }
                                    }
                                    .pickerStyle(.menu)
                                }
                                Text(settings.effectiveUserAgent(desktopMode: browser.desktopModeEnabled))
                                    .font(tokens.telemetryFont(size: 10, weight: .regular))
                                    .foregroundStyle(tokens.textSecondary)
                                    .lineLimit(2)
                            }
                            .onChange(of: settings.userAgentPreset) { _, _ in
                                Task { @MainActor in
                                    try? await Task.sleep(nanoseconds: 150_000_000)
                                    browser.webViews[browser.activeTabID]?.reload()
                                }
                            }

                            Divider().overlay(tokens.border)

                            Toggle(isOn: $browser.autoOpenVideoInCustomPlayer) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Label("Tap Video for Custom Player", systemImage: "play.rectangle.fill")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(tokens.textPrimary)
                                    Text("Videos stay playing on the page while scrolling; tap a video to open Bolt's fullscreen player & download button")
                                        .font(.caption)
                                        .foregroundStyle(tokens.textSecondary)
                                }
                            }
                            .tint(tokens.accent)
                        }
                        .padding(14)
                        .boltCard(tokens)

                        // Tab & Cache Actions
                        VStack(spacing: 10) {
                            Button {
                                browser.addTab()
                                dismiss()
                            } label: {
                                Label("Open New Tab", systemImage: "plus.square")
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.bordered)

                            Button(role: .destructive) {
                                let types = WKWebsiteDataStore.allWebsiteDataTypes()
                                WKWebsiteDataStore.default().removeData(ofTypes: types, modifiedSince: .distantPast) {
                                    Task { @MainActor in
                                        browser.webViews[browser.activeTabID]?.reload()
                                    }
                                }
                                dismiss()
                            } label: {
                                Label("Clear Browser Cache & Cookies", systemImage: "trash")
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.bordered)
                        }
                        .padding(14)
                        .boltCard(tokens)
                    }
                    .padding(16)
                }
            }
            .navigationTitle("Advanced Options")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

// MARK: - File Grabber Sheet (Req #3)

private enum GrabberFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case media = "Media"
    case appsArchives = "Apps/Zip"
    case docs = "Docs"
    case images = "Images"
    case torrents = "Torrents"
    var id: String { rawValue }
}

private struct FileGrabberSheet: View {
    @ObservedObject var browser: BoltBrowserStore
    let onQueueLinks: ([GrabbedPageLink]) -> Void

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var themeManager: ThemeManager

    @State private var scanURLInput: String = ""
    @State private var grabbed: [GrabbedPageLink] = []
    @State private var selectedIDs: Set<UUID> = []
    @State private var filter: GrabberFilter = .all
    @State private var searchQuery: String = ""
    @State private var isScanning = true

    private var visibleLinks: [GrabbedPageLink] {
        let byCat = grabbed.filter { item in
            switch filter {
            case .all: return true
            case .media: return item.category == .video || item.category == .music || item.isHLS
            case .appsArchives: return item.category == .apps || item.category == .archives || item.category == .diskImages
            case .docs: return item.category == .documents
            case .images: return item.category == .images
            case .torrents: return item.category == .torrents
            }
        }
        if searchQuery.isEmpty { return byCat }
        return byCat.filter {
            $0.filename.localizedCaseInsensitiveContains(searchQuery) ||
            $0.urlString.localizedCaseInsensitiveContains(searchQuery)
        }
    }

    var body: some View {
        let tokens = themeManager.tokens

        NavigationStack {
            ZStack {
                tokens.background.ignoresSafeArea()

                VStack(spacing: 10) {
                    // Custom URL scan bar
                    HStack(spacing: 8) {
                        TextField("Scan current page or paste URL...", text: $scanURLInput)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(tokens.telemetryFont(size: 12, weight: .regular))
                            .foregroundStyle(tokens.textPrimary)
                            .padding(9)
                            .boltCard(tokens, elevated: true)

                        Button("Scan") {
                            Task { await scanRemote(scanURLInput) }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(tokens.accent)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(GrabberFilter.allCases) { f in
                                let active = filter == f
                                Button {
                                    filter = f
                                } label: {
                                    Text(f.rawValue)
                                        .font(.caption2.weight(.bold))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(active ? tokens.accent : tokens.surface)
                                        .foregroundStyle(active ? (tokens.isLight ? .white : .black) : tokens.textSecondary)
                                        .clipShape(Capsule())
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                    }

                    if isScanning {
                        Spacer()
                        ProgressView("Scanning page for downloadable files & media...")
                            .tint(tokens.accent)
                        Spacer()
                    } else if visibleLinks.isEmpty {
                        Spacer()
                        VStack(spacing: 8) {
                            Image(systemName: "magnifyingglass")
                                .font(.title)
                                .foregroundStyle(tokens.textSecondary)
                            Text("No matching files found")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(tokens.textPrimary)
                        }
                        Spacer()
                    } else {
                        HStack {
                            let allVisibleSelected = visibleLinks.allSatisfy { selectedIDs.contains($0.id) }
                            Button {
                                if allVisibleSelected {
                                    for item in visibleLinks { selectedIDs.remove(item.id) }
                                } else {
                                    for item in visibleLinks { selectedIDs.insert(item.id) }
                                }
                            } label: {
                                Label(allVisibleSelected ? "Deselect Visible" : "Select All (\(visibleLinks.count))",
                                      systemImage: allVisibleSelected ? "checkmark.square.fill" : "square")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(tokens.accent)
                            }
                            Spacer()
                            Text("\(selectedIDs.count) selected")
                                .font(tokens.telemetryFont(size: 11, weight: .semibold))
                                .foregroundStyle(tokens.textSecondary)
                        }
                        .padding(.horizontal, 18)

                        ScrollView {
                            LazyVStack(spacing: 8) {
                                ForEach(visibleLinks) { link in
                                    let checked = selectedIDs.contains(link.id)
                                    let desc = FileTypeHelper.describe(filename: link.filename, isTorrent: link.category == .torrents)
                                    Button {
                                        if checked { selectedIDs.remove(link.id) } else { selectedIDs.insert(link.id) }
                                    } label: {
                                        HStack(spacing: 10) {
                                            Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                                                .foregroundStyle(checked ? tokens.accent : tokens.textSecondary)

                                            Image(systemName: desc.systemImage)
                                                .foregroundStyle(desc.tint)
                                                .frame(width: 24)

                                            VStack(alignment: .leading, spacing: 2) {
                                                HStack(spacing: 5) {
                                                    Text(link.filename)
                                                        .font(.caption.weight(.bold))
                                                        .foregroundStyle(tokens.textPrimary)
                                                        .lineLimit(1)
                                                    if link.isHLS {
                                                        Text("HLS→MP4")
                                                            .font(.system(size: 8, weight: .black))
                                                            .padding(.horizontal, 5)
                                                            .padding(.vertical, 1)
                                                            .background(tokens.accent.opacity(0.2))
                                                            .foregroundStyle(tokens.accent)
                                                            .clipShape(Capsule())
                                                    }
                                                }
                                                Text(link.urlString)
                                                    .font(tokens.telemetryFont(size: 10, weight: .regular))
                                                    .foregroundStyle(tokens.textSecondary)
                                                    .lineLimit(1)
                                            }
                                            Spacer()
                                        }
                                        .padding(10)
                                        .boltCard(tokens, elevated: checked)
                                    }
                                }
                            }
                            .padding(.horizontal, 16)
                        }

                        Button {
                            let chosen = grabbed.filter { selectedIDs.contains($0.id) }
                            onQueueLinks(chosen)
                        } label: {
                            HStack {
                                Image(systemName: "arrow.down.circle.fill")
                                Text("Queue Selected (\(selectedIDs.count))")
                                    .fontWeight(.bold)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(selectedIDs.isEmpty ? tokens.textSecondary.opacity(0.3) : tokens.accent)
                            .foregroundStyle(tokens.isLight ? .white : .black)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .disabled(selectedIDs.isEmpty)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 12)
                    }
                }
            }
            .searchable(text: $searchQuery, prompt: "Filter grabbed files")
            .navigationTitle("File Grabber")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .task {
                scanURLInput = browser.activeTab?.urlString ?? ""
                await scanActiveTab()
            }
        }
    }

    private func scanActiveTab() async {
        isScanning = true
        grabbed = await browser.grabLinksFromActivePage()
        selectedIDs.removeAll()
        isScanning = false
    }

    private func scanRemote(_ urlString: String) async {
        isScanning = true
        grabbed = await browser.grabLinksFromRemoteURL(urlString)
        selectedIDs.removeAll()
        isScanning = false
    }
}

// MARK: - Normal Pre-Download Info Popup

private struct DownloadConfirmSheet: View {
    let initialPrompt: InterceptedDownloadPrompt
    let onConfirm: (InterceptedDownloadPrompt, String, Bool) -> Void
    let onCancel: () -> Void

    @EnvironmentObject private var themeManager: ThemeManager
    @EnvironmentObject private var settings: AppSettings
    @StateObject private var browser = BoltBrowserStore.shared

    @State private var filename: String
    @State private var boostEnabled: Bool = true

    init(
        initialPrompt: InterceptedDownloadPrompt,
        onConfirm: @escaping (InterceptedDownloadPrompt, String, Bool) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.initialPrompt = initialPrompt
        self.onConfirm = onConfirm
        self.onCancel = onCancel
        _filename = State(initialValue: initialPrompt.filename)
    }

    private var currentPrompt: InterceptedDownloadPrompt {
        browser.pendingPrompt ?? initialPrompt
    }

    var body: some View {
        let tokens = themeManager.tokens
        let prompt = currentPrompt
        let desc = FileTypeHelper.describe(filename: filename)

        NavigationStack {
            ZStack {
                tokens.background.ignoresSafeArea()

                ScrollView {
                    VStack(spacing: 14) {
                        HStack(spacing: 12) {
                            Image(systemName: desc.systemImage)
                                .font(.system(size: 28))
                                .foregroundStyle(desc.tint)
                                .frame(width: 48, height: 48)
                                .background(desc.tint.opacity(0.15))
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                            VStack(alignment: .leading, spacing: 4) {
                                Text("File Name")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(tokens.textSecondary)
                                TextField("Filename", text: $filename)
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(tokens.textPrimary)
                            }
                        }
                        .padding(14)
                        .boltCard(tokens)

                        VStack(spacing: 10) {
                            infoRow(
                                label: "File Size",
                                value: prompt.isProbing
                                    ? "Checking server..."
                                    : (prompt.totalBytes > 0 ? ByteCountFormatter.string(fromByteCount: prompt.totalBytes, countStyle: .file) : "Stream / Unknown"),
                                tokens: tokens
                            )
                            infoRow(
                                label: "Type / Extension",
                                value: "\(desc.category.rawValue) (\(desc.extLabel))",
                                tokens: tokens
                            )
                            HStack {
                                Text("Resumable")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(tokens.textSecondary)
                                Spacer()
                                if prompt.isProbing {
                                    ProgressView().scaleEffect(0.75)
                                } else {
                                    Text(prompt.supportsByteRanges ? "Yes" : "No")
                                        .font(.caption.weight(.bold))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background((prompt.supportsByteRanges ? tokens.success : tokens.warning).opacity(0.18))
                                        .foregroundStyle(prompt.supportsByteRanges ? tokens.success : tokens.warning)
                                        .clipShape(Capsule())
                                }
                            }
                            if let ref = prompt.referrerURL, !ref.isEmpty {
                                infoRow(label: "Referrer Page", value: ref, tokens: tokens)
                            }
                            infoRow(label: "Download URL", value: prompt.urlString, tokens: tokens)
                        }
                        .padding(14)
                        .boltCard(tokens)

                        VStack(alignment: .leading, spacing: 10) {
                            Toggle(isOn: $boostEnabled) {
                                Label("Dual-Radio Boost (\(settings.downloadPartsCount) parts)", systemImage: "bolt.fill")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(tokens.textPrimary)
                            }
                            .tint(tokens.accent)
                        }
                        .padding(14)
                        .boltCard(tokens)

                        Button {
                            onConfirm(prompt, filename, boostEnabled)
                        } label: {
                            HStack {
                                Image(systemName: "arrow.down.circle.fill")
                                Text("Download Now")
                                    .fontWeight(.bold)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(tokens.accent)
                            .foregroundStyle(tokens.isLight ? .white : .black)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                    }
                    .padding(16)
                }
            }
            .navigationTitle("Download Details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onCancel)
                }
            }
            .onAppear {
                boostEnabled = settings.dualBoostByDefault
            }
            .onChange(of: currentPrompt.filename) { _, updatedName in
                if !updatedName.isEmpty {
                    filename = updatedName
                }
            }
        }
    }

    private func infoRow(label: String, value: String, tokens: BoltThemeTokens) -> some View {
        HStack(alignment: .top) {
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(tokens.textSecondary)
            Spacer(minLength: 12)
            Text(value)
                .font(tokens.telemetryFont(size: 12, weight: .medium))
                .foregroundStyle(tokens.textPrimary)
                .multilineTextAlignment(.trailing)
                .lineLimit(2)
        }
    }
}

// MARK: - Bookmarks & History Library Sheet

private struct BrowserLibrarySheet: View {
    @ObservedObject var browser: BoltBrowserStore
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var themeManager: ThemeManager

    @State private var section = 0
    @State private var query = ""
    @State private var showingBackupExporter = false
    @State private var showingBackupImporter = false
    @State private var backupDocument = BoltJSONBackupDocument()
    @State private var backupAlertTitle = "Browser Backup"
    @State private var backupAlertMessage: String?

    var body: some View {
        let tokens = themeManager.tokens

        NavigationStack {
            ZStack {
                tokens.background.ignoresSafeArea()

                VStack(spacing: 10) {
                    Picker("Library", selection: $section) {
                        Text("Bookmarks (\(browser.bookmarks.count))").tag(0)
                        Text("History (\(browser.history.count))").tag(1)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)

                    if section == 0 {
                        let filtered = browser.bookmarks.filter {
                            query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) || $0.urlString.localizedCaseInsensitiveContains(query)
                        }
                        List {
                            ForEach(filtered) { bm in
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(bm.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(tokens.textPrimary)
                                    Text(bm.urlString)
                                        .font(.caption2)
                                        .foregroundStyle(tokens.textSecondary)
                                        .lineLimit(1)
                                }
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    browser.navigate(to: bm.urlString)
                                    dismiss()
                                }
                                .contextMenu {
                                    Button("Open in New Tab") {
                                        browser.addTab(urlString: bm.urlString)
                                        dismiss()
                                    }
                                    Button("Delete", role: .destructive) {
                                        browser.removeBookmark(id: bm.id)
                                    }
                                }
                                .listRowBackground(tokens.surface)
                            }
                            .onDelete { offsets in
                                for idx in offsets {
                                    browser.removeBookmark(id: filtered[idx].id)
                                }
                            }
                        }
                        .scrollContentBackground(.hidden)
                    } else {
                        let filtered = browser.history.filter {
                            query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) || $0.urlString.localizedCaseInsensitiveContains(query)
                        }
                        List {
                            ForEach(filtered) { entry in
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(entry.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(tokens.textPrimary)
                                        .lineLimit(1)
                                    HStack {
                                        Text(entry.urlString)
                                            .lineLimit(1)
                                        Spacer()
                                        Text(entry.visitedAt, style: .time)
                                    }
                                    .font(.caption2)
                                    .foregroundStyle(tokens.textSecondary)
                                }
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    browser.navigate(to: entry.urlString)
                                    dismiss()
                                }
                                .contextMenu {
                                    Button("Open in New Tab") {
                                        browser.addTab(urlString: entry.urlString)
                                        dismiss()
                                    }
                                    Button("Add Bookmark") {
                                        browser.addBookmark(title: entry.title, urlString: entry.urlString)
                                    }
                                    Button("Delete", role: .destructive) {
                                        browser.removeHistoryEntry(id: entry.id)
                                    }
                                }
                                .listRowBackground(tokens.surface)
                            }
                            .onDelete { offsets in
                                for idx in offsets {
                                    browser.removeHistoryEntry(id: filtered[idx].id)
                                }
                            }
                        }
                        .scrollContentBackground(.hidden)
                    }
                }
            }
            .searchable(text: $query, prompt: "Filter URLs or titles")
            .navigationTitle(section == 0 ? "Bookmarks" : "History")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Button {
                            if let data = browser.makeBrowserBackupData() {
                                backupDocument = BoltJSONBackupDocument(data: data)
                                showingBackupExporter = true
                            }
                        } label: {
                            Label("Export Bookmarks & History", systemImage: "square.and.arrow.up")
                        }

                        Button {
                            showingBackupImporter = true
                        } label: {
                            Label("Restore from Files App", systemImage: "square.and.arrow.down")
                        }

                        if section == 1 && !browser.history.isEmpty {
                            Divider()
                            Button(role: .destructive) {
                                browser.clearHistory()
                            } label: {
                                Label("Clear History", systemImage: "trash")
                            }
                        }
                    } label: {
                        Image(systemName: "arrow.up.arrow.down.circle")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .fileExporter(
                isPresented: $showingBackupExporter,
                document: backupDocument,
                contentType: .json,
                defaultFilename: "BoltBrowserBackup-\(Self.backupDateString())"
            ) { result in
                switch result {
                case .success:
                    backupAlertTitle = "Export Complete"
                    backupAlertMessage = "Saved \(browser.bookmarks.count) bookmarks and \(browser.history.count) history entries to Files app."
                case .failure(let error):
                    backupAlertTitle = "Export Failed"
                    backupAlertMessage = error.localizedDescription
                }
            }
            .fileImporter(
                isPresented: $showingBackupImporter,
                allowedContentTypes: [.json],
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    guard let fileURL = urls.first else { return }
                    do {
                        let counts = try browser.restoreBrowserBackup(from: fileURL)
                        backupAlertTitle = "Restore Complete"
                        backupAlertMessage = "Restored \(counts.bookmarksAdded) new bookmarks and \(counts.historyAdded) new history entries."
                    } catch {
                        backupAlertTitle = "Restore Failed"
                        backupAlertMessage = error.localizedDescription
                    }
                case .failure(let error):
                    backupAlertTitle = "Restore Failed"
                    backupAlertMessage = error.localizedDescription
                }
            }
            .alert(backupAlertTitle, isPresented: Binding(
                get: { backupAlertMessage != nil },
                set: { if !$0 { backupAlertMessage = nil } }
            )) {
                Button("OK", role: .cancel) { backupAlertMessage = nil }
            } message: {
                Text(backupAlertMessage ?? "")
            }
        }
    }

    private static func backupDateString() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date())
    }
}

private struct BrowserTabsSheet: View {
    @ObservedObject var browser: BoltBrowserStore
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var themeManager: ThemeManager

    var body: some View {
        let tokens = themeManager.tokens
        NavigationStack {
            ZStack {
                tokens.background.ignoresSafeArea()
                List {
                    ForEach(browser.tabs) { tab in
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(tab.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(tokens.textPrimary)
                                Text(tab.urlString)
                                    .font(.caption2)
                                    .foregroundStyle(tokens.textSecondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            if tab.id == browser.activeTabID {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(tokens.accent)
                            }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture {
                            browser.selectTab(id: tab.id)
                            dismiss()
                        }
                        .listRowBackground(tokens.surface)
                    }
                    .onDelete { offsets in
                        for idx in offsets {
                            browser.closeTab(id: browser.tabs[idx].id)
                        }
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("Tabs (\(browser.tabs.count))")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("New Tab") {
                        browser.addTab()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Weak WKScriptMessageHandler Wrapper

private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    weak var delegate: WKScriptMessageHandler?
    init(delegate: WKScriptMessageHandler) {
        self.delegate = delegate
    }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        delegate?.userContentController(userContentController, didReceive: message)
    }
}

// MARK: - WKWebView Container (AdBlock Switch, Media Sniffer, Link Context Menu)

private struct BoltWebViewContainer: UIViewRepresentable {
    let tabID: UUID
    let initialURLString: String
    let adGuardEnabled: Bool
    let desktopMode: Bool
    let customUserAgent: String?
    let navigatorSpoofScript: String?
    @ObservedObject var store: BoltBrowserStore
    let onCompletedRefresh: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(store: store, onCompletedRefresh: onCompletedRefresh)
    }

    func makeUIView(context: Context) -> WKWebView {
        if let existing = store.webViews[tabID] {
            existing.navigationDelegate = context.coordinator
            existing.uiDelegate = context.coordinator
            existing.scrollView.delegate = context.coordinator
            context.coordinator.tabID = tabID
            return existing
        }

        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        let ucc = config.userContentController
        let weakHandler = WeakScriptMessageHandler(delegate: context.coordinator)
        ucc.add(weakHandler, name: "boltMediaSniffer")
        ucc.add(weakHandler, name: "boltAdBlock")

        installUserScripts(on: ucc)

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.scrollView.delegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.allowsLinkPreview = true
        webView.customUserAgent = customUserAgent

        context.coordinator.tabID = tabID
        context.coordinator.appliedAdGuardState = adGuardEnabled
        context.coordinator.appliedDesktopMode = desktopMode
        context.coordinator.appliedUserAgent = customUserAgent
        context.coordinator.adGuardEnabled = adGuardEnabled
        store.webViews[tabID] = webView

        Task {
            if adGuardEnabled, let list = await AdGuardRuleCompiler.shared.loadRuleList() {
                webView.configuration.userContentController.add(list)
            }
            if initialURLString != BoltBrowserStore.homeURLString, let url = URL(string: initialURLString) {
                webView.load(URLRequest(url: url))
            }
        }
        return webView
    }

    private func installUserScripts(on ucc: WKUserContentController) {
        if let navigatorSpoofScript {
            ucc.addUserScript(WKUserScript(
                source: navigatorSpoofScript,
                injectionTime: .atDocumentStart,
                forMainFrameOnly: false
            ))
        }
        ucc.addUserScript(WKUserScript(
            source: BoltBrowserStore.mediaSnifferScriptSource,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        ))
        if adGuardEnabled {
            ucc.addUserScript(WKUserScript(
                source: AdGuardRuleCompiler.antiPopupScriptSource,
                injectionTime: .atDocumentStart,
                forMainFrameOnly: false
            ))
        }
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        context.coordinator.adGuardEnabled = adGuardEnabled

        let needsUAUpdate = (context.coordinator.appliedDesktopMode != desktopMode)
            || (context.coordinator.appliedUserAgent != customUserAgent)
        let needsScriptRebuild = needsUAUpdate || (context.coordinator.appliedAdGuardState != adGuardEnabled)

        if needsUAUpdate {
            context.coordinator.appliedDesktopMode = desktopMode
            context.coordinator.appliedUserAgent = customUserAgent
            uiView.customUserAgent = customUserAgent
        }

        if needsScriptRebuild {
            context.coordinator.appliedAdGuardState = adGuardEnabled
            let ucc = uiView.configuration.userContentController
            ucc.removeAllUserScripts()
            ucc.removeAllContentRuleLists()
            installUserScripts(on: ucc)

            if adGuardEnabled {
                Task {
                    if let list = await AdGuardRuleCompiler.shared.loadRuleList() {
                        ucc.add(list)
                    }
                }
            }
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler, UIScrollViewDelegate {
        let store: BoltBrowserStore
        let onCompletedRefresh: () -> Void
        var tabID: UUID = UUID()
        var appliedAdGuardState: Bool?
        var appliedDesktopMode: Bool?
        var appliedUserAgent: String?
        var adGuardEnabled: Bool = true
        private var lastScrollOffsetY: CGFloat = 0

        init(store: BoltBrowserStore, onCompletedRefresh: @escaping () -> Void) {
            self.store = store
            self.onCompletedRefresh = onCompletedRefresh
        }

        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
            lastScrollOffsetY = scrollView.contentOffset.y
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            let y = scrollView.contentOffset.y
            let delta = y - lastScrollOffsetY
            let contentHeight = scrollView.contentSize.height
            let frameHeight = scrollView.bounds.height

            guard contentHeight > frameHeight + 80 else {
                lastScrollOffsetY = y
                return
            }

            if y <= 10 {
                Task { @MainActor in
                    guard !self.store.isShowingHomePage, self.store.isToolbarCollapsed else { return }
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                        self.store.isToolbarCollapsed = false
                    }
                }
            } else if scrollView.isDragging || scrollView.isTracking {
                if delta > 14 && y > 44 {
                    Task { @MainActor in
                        guard !self.store.isShowingHomePage, !self.store.isToolbarCollapsed else { return }
                        withAnimation(.easeInOut(duration: 0.22)) {
                            self.store.isToolbarCollapsed = true
                        }
                    }
                } else if delta < -10 {
                    Task { @MainActor in
                        guard !self.store.isShowingHomePage, self.store.isToolbarCollapsed else { return }
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                            self.store.isToolbarCollapsed = false
                        }
                    }
                }
            }
            lastScrollOffsetY = y
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any] else { return }
            if message.name == "boltAdBlock" {
                Task { @MainActor in
                    self.store.recordBlockedAd(tabID: self.tabID)
                }
            } else if message.name == "boltMediaSniffer", let urlStr = body["url"] as? String {
                let event = body["event"] as? String ?? "detected"
                let isHLS = body["isHLS"] as? Bool ?? false
                let isAudio = body["isAudio"] as? Bool ?? false
                let title = body["title"] as? String
                Task { @MainActor in
                    let ref = self.store.webViews[self.tabID]?.url?.absoluteString
                    self.store.recordDetectedMedia(
                        tabID: self.tabID,
                        urlString: urlStr,
                        title: title,
                        isHLS: isHLS,
                        isAudio: isAudio,
                        referrer: ref
                    )
                    if event == "playInCustomPlayer" {
                        self.store.openInCustomPlayer(
                            urlString: urlStr,
                            title: title,
                            isHLS: isHLS,
                            isAudio: isAudio,
                            referrer: ref,
                            isAutoTrigger: true
                        )
                    }
                }
            }
        }

        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            guard navigationAction.targetFrame == nil, let url = navigationAction.request.url else {
                return nil
            }
            let scheme = url.scheme?.lowercased() ?? ""
            guard scheme == "http" || scheme == "https" || scheme == "magnet" else {
                // Ignore transient about:blank windows so current page never blanks back to Homepage
                return nil
            }
            if scheme == "magnet" || navigationAction.shouldPerformDownload || BoltBrowserStore.looksLikeDownloadableFile(url: url) {
                Task { @MainActor in
                    self.store.handleInterceptedDownload(
                        url: url,
                        suggestedFilename: url.lastPathComponent,
                        mimeType: nil,
                        onCompletedRefresh: self.onCompletedRefresh
                    )
                }
                return nil
            }
            let lower = url.absoluteString.lowercased()
            let looksLikeDownloadRoute = lower.contains("/download") || lower.contains("/dl/") || lower.contains("getfile") || lower.contains("attachment")
            let isUserActivated = (navigationAction.navigationType == .linkActivated || navigationAction.shouldPerformDownload)
            if adGuardEnabled {
                let currentHost = webView.url?.host?.lowercased()
                let targetHost = url.host?.lowercased()
                let isDifferentHost = (currentHost != nil && targetHost != nil && currentHost != targetHost)
                if AdGuardRuleCompiler.isLikelyAdURL(url) || (!isUserActivated && !looksLikeDownloadRoute && isDifferentHost) {
                    Task { @MainActor in
                        self.store.recordBlockedAd(tabID: self.tabID)
                    }
                    return nil
                }
            }
            webView.load(URLRequest(url: url))
            return nil
        }

        func webView(
            _ webView: WKWebView,
            contextMenuConfigurationForElement elementInfo: WKContextMenuElementInfo,
            completionHandler: @escaping (UIContextMenuConfiguration?) -> Void
        ) {
            guard let linkURL = elementInfo.linkURL else {
                completionHandler(nil)
                return
            }

            let config = UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                let openAction = UIAction(title: "Open Link", image: UIImage(systemName: "safari")) { _ in
                    webView.load(URLRequest(url: linkURL))
                }
                let newTabAction = UIAction(title: "Open in New Tab", image: UIImage(systemName: "plus.square.on.square")) { _ in
                    Task { @MainActor in
                        self?.store.addTab(urlString: linkURL.absoluteString)
                    }
                }
                let downloadAction = UIAction(title: "Download with Bolt", image: UIImage(systemName: "arrow.down.circle")) { _ in
                    Task { @MainActor in
                        guard let self else { return }
                        self.store.handleInterceptedDownload(
                            url: linkURL,
                            suggestedFilename: linkURL.lastPathComponent,
                            mimeType: nil,
                            onCompletedRefresh: self.onCompletedRefresh
                        )
                    }
                }
                let copyAction = UIAction(title: "Copy Link", image: UIImage(systemName: "doc.on.doc")) { _ in
                    UIPasteboard.general.string = linkURL.absoluteString
                }
                let bookmarkAction = UIAction(title: "Bookmark Link", image: UIImage(systemName: "star")) { _ in
                    Task { @MainActor in
                        self?.store.addBookmark(title: linkURL.host ?? linkURL.absoluteString, urlString: linkURL.absoluteString)
                    }
                }
                let shareAction = UIAction(title: "Share Link", image: UIImage(systemName: "square.and.arrow.up")) { _ in
                    Task { @MainActor in
                        self?.store.shareSheetURL = linkURL
                    }
                }
                return UIMenu(
                    title: linkURL.absoluteString,
                    children: [openAction, newTabAction, downloadAction, copyAction, bookmarkAction, shareAction]
                )
            }
            completionHandler(config)
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let url = navigationAction.request.url else {
                decisionHandler(.allow)
                return
            }

            if adGuardEnabled && navigationAction.targetFrame?.isMainFrame == true && AdGuardRuleCompiler.isLikelyAdURL(url) {
                Task { @MainActor in
                    self.store.recordBlockedAd(tabID: self.tabID)
                }
                decisionHandler(.cancel)
                return
            }

            if url.scheme?.lowercased() == "magnet" {
                Task { @MainActor in
                    self.store.handleInterceptedDownload(
                        url: url,
                        suggestedFilename: "Magnet Link",
                        mimeType: nil,
                        onCompletedRefresh: self.onCompletedRefresh
                    )
                }
                decisionHandler(.cancel)
                return
            }

            let isDirectDownloadTap = navigationAction.shouldPerformDownload
                || (navigationAction.navigationType == .linkActivated && BoltBrowserStore.looksLikeDownloadableFile(url: url))
                || (navigationAction.targetFrame?.isMainFrame == true && BoltBrowserStore.looksLikeDownloadableFile(url: url))
            if isDirectDownloadTap {
                Task { @MainActor in
                    self.store.handleInterceptedDownload(
                        url: url,
                        suggestedFilename: url.lastPathComponent,
                        mimeType: nil,
                        onCompletedRefresh: self.onCompletedRefresh
                    )
                }
                decisionHandler(.cancel)
                return
            }

            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
            let httpResp = navigationResponse.response as? HTTPURLResponse
            let contentDisp = (httpResp?.value(forHTTPHeaderField: "Content-Disposition") ?? "").lowercased()
            let isAttachment = contentDisp.contains("attachment")
            let mime = navigationResponse.response.mimeType?.lowercased() ?? ""
            let hasFileDisposition = contentDisp.contains("filename=") && !mime.contains("html")

            if let url = navigationResponse.response.url,
               (!navigationResponse.canShowMIMEType || BoltBrowserStore.looksLikeDownloadableMIME(navigationResponse.response.mimeType) || isAttachment || hasFileDisposition) {
                Task { @MainActor in
                    self.store.handleInterceptedDownload(
                        url: url,
                        suggestedFilename: navigationResponse.response.suggestedFilename,
                        mimeType: navigationResponse.response.mimeType,
                        onCompletedRefresh: self.onCompletedRefresh
                    )
                }
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            Task { @MainActor in
                self.store.updateTabState(id: self.tabID, title: webView.title, url: webView.url?.absoluteString, wv: webView, recordHistory: false)
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            Task { @MainActor in
                self.store.updateTabState(id: self.tabID, title: webView.title, url: webView.url?.absoluteString, wv: webView, recordHistory: true)
            }
        }
    }
}

// MARK: - Auto-Selecting URL TextField with Cut/Copy/Paste/Share Edit Menu

private struct SelectableURLTextField: UIViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let textColor: UIColor
    let placeholderColor: UIColor
    let tintColor: UIColor
    let focusTrigger: Int
    let onSubmit: () -> Void
    let onShare: (URL) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> UITextField {
        let tf = UITextField(frame: .zero)
        tf.delegate = context.coordinator
        tf.font = .monospacedSystemFont(ofSize: 13, weight: .medium)
        tf.autocapitalizationType = .none
        tf.autocorrectionType = .no
        tf.spellCheckingType = .no
        tf.keyboardType = .webSearch
        tf.returnKeyType = .go
        tf.clearButtonMode = .whileEditing
        tf.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        tf.addTarget(context.coordinator, action: #selector(Coordinator.textChanged(_:)), for: .editingChanged)

        let interaction = UIEditMenuInteraction(delegate: context.coordinator)
        tf.addInteraction(interaction)
        context.coordinator.editMenuInteraction = interaction

        applyAppearance(tf)
        tf.text = text
        return tf
    }

    func updateUIView(_ uiView: UITextField, context: Context) {
        context.coordinator.parent = self
        if !uiView.isFirstResponder && uiView.text != text {
            uiView.text = text
        }
        if context.coordinator.lastFocusTrigger != focusTrigger {
            context.coordinator.lastFocusTrigger = focusTrigger
            DispatchQueue.main.async {
                uiView.becomeFirstResponder()
            }
        }
        applyAppearance(uiView)
    }

    private func applyAppearance(_ tf: UITextField) {
        tf.textColor = textColor
        tf.tintColor = tintColor
        tf.attributedPlaceholder = NSAttributedString(
            string: placeholder,
            attributes: [.foregroundColor: placeholderColor]
        )
    }

    final class Coordinator: NSObject, UITextFieldDelegate, UIEditMenuInteractionDelegate {
        var parent: SelectableURLTextField
        var editMenuInteraction: UIEditMenuInteraction?
        var lastFocusTrigger: Int = 0

        init(parent: SelectableURLTextField) {
            self.parent = parent
        }

        @objc func textChanged(_ sender: UITextField) {
            parent.text = sender.text ?? ""
        }

        func textFieldDidBeginEditing(_ textField: UITextField) {
            DispatchQueue.main.async {
                textField.selectAll(nil)
                if let current = textField.text, !current.isEmpty,
                   let interaction = self.editMenuInteraction {
                    let config = UIEditMenuConfiguration(
                        identifier: nil,
                        sourcePoint: CGPoint(x: textField.bounds.midX, y: textField.bounds.minY)
                    )
                    interaction.presentEditMenu(with: config)
                }
            }
        }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            textField.resignFirstResponder()
            parent.onSubmit()
            return true
        }

        func textField(
            _ textField: UITextField,
            editMenuForCharactersIn range: NSRange,
            suggestedActions: [UIMenuElement]
        ) -> UIMenu? {
            let shareAction = UIAction(title: "Share", image: UIImage(systemName: "square.and.arrow.up")) { [weak self] _ in
                guard let raw = textField.text?.trimmingCharacters(in: .whitespacesAndNewlines),
                      let url = URL(string: raw.contains("://") ? raw : "https://\(raw)") else { return }
                textField.resignFirstResponder()
                self?.parent.onShare(url)
            }
            return UIMenu(children: suggestedActions + [shareAction])
        }

        func editMenuInteraction(
            _ interaction: UIEditMenuInteraction,
            menuFor configuration: UIEditMenuConfiguration,
            suggestedActions: [UIMenuElement]
        ) -> UIMenu? {
            guard let tf = interaction.view as? UITextField else { return nil }
            let cutAction = UIAction(title: "Cut", image: UIImage(systemName: "scissors")) { _ in
                if let text = tf.text, !text.isEmpty {
                    UIPasteboard.general.string = text
                    tf.text = ""
                    self.parent.text = ""
                }
            }
            let copyAction = UIAction(title: "Copy", image: UIImage(systemName: "doc.on.doc")) { _ in
                if let text = tf.text, !text.isEmpty {
                    UIPasteboard.general.string = text
                }
            }
            let pasteAction = UIAction(title: "Paste", image: UIImage(systemName: "doc.on.clipboard")) { _ in
                if let clip = UIPasteboard.general.string {
                    tf.text = clip
                    self.parent.text = clip
                }
            }
            let shareAction = UIAction(title: "Share", image: UIImage(systemName: "square.and.arrow.up")) { _ in
                guard let raw = tf.text?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty,
                      let url = URL(string: raw.contains("://") ? raw : "https://\(raw)") else { return }
                tf.resignFirstResponder()
                self.parent.onShare(url)
            }
            var actions: [UIMenuElement] = []
            if let text = tf.text, !text.isEmpty {
                actions.append(contentsOf: [cutAction, copyAction])
            }
            if UIPasteboard.general.hasStrings {
                actions.append(pasteAction)
            }
            if let text = tf.text, !text.isEmpty {
                actions.append(shareAction)
            }
            return actions.isEmpty ? nil : UIMenu(children: actions)
        }
    }
}
