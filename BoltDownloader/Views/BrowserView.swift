import SwiftUI
import UIKit
import WebKit

struct BrowserView: View {
    let onTransferQueued: () -> Void

    @EnvironmentObject private var themeManager: ThemeManager
    @EnvironmentObject private var coordinator: DownloadCoordinator
    @EnvironmentObject private var settings: AppSettings
    @StateObject private var browser = BoltBrowserStore.shared
    @State private var showingTabsSheet = false
    @State private var showingLibrarySheet = false

    var body: some View {
        let tokens = themeManager.tokens
        let currentURL = browser.activeTab?.urlString ?? ""
        let currentTitle = browser.activeTab?.title ?? ""
        let isStarred = browser.isBookmarked(currentURL)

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

                    // Address & AdGuard Bar
                    HStack(spacing: 8) {
                        Button {
                            settings.adGuardEnabled.toggle()
                        } label: {
                            Image(systemName: settings.adGuardEnabled ? "shield.checkered" : "shield.slash")
                                .foregroundStyle(settings.adGuardEnabled ? tokens.success : tokens.textSecondary)
                        }

                        TextField("Search or enter URL...", text: $browser.addressText)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                            .submitLabel(.go)
                            .font(tokens.telemetryFont(size: 13, weight: .medium))
                            .foregroundStyle(tokens.textPrimary)
                            .onSubmit {
                                browser.navigate(to: browser.addressText)
                            }

                        Button {
                            browser.toggleBookmark(title: currentTitle, urlString: currentURL)
                        } label: {
                            Image(systemName: isStarred ? "star.fill" : "star")
                                .font(.caption.bold())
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
                                .font(.caption.bold())
                                .foregroundStyle(tokens.textSecondary)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .boltCard(tokens, elevated: true)
                    .padding(.horizontal, 12)
                    .padding(.top, 8)

                    if browser.isLoading {
                        ProgressView(value: browser.loadProgress)
                            .tint(tokens.accent)
                            .padding(.horizontal, 12)
                            .padding(.top, 4)
                    }

                    BoltWebViewContainer(
                        tabID: browser.activeTabID,
                        initialURLString: browser.activeTab?.urlString ?? "https://duckduckgo.com",
                        adGuardEnabled: settings.adGuardEnabled,
                        store: browser,
                        onCompletedRefresh: onTransferQueued
                    )
                    .padding(.top, 6)

                    // Bottom navigation toolbar
                    HStack(spacing: 20) {
                        Button {
                            browser.webViews[browser.activeTabID]?.goBack()
                        } label: {
                            Image(systemName: "chevron.left")
                        }
                        .disabled(!browser.canGoBack)

                        Button {
                            browser.webViews[browser.activeTabID]?.goForward()
                        } label: {
                            Image(systemName: "chevron.right")
                        }
                        .disabled(!browser.canGoForward)

                        Spacer()

                        Button {
                            showingLibrarySheet = true
                        } label: {
                            Image(systemName: "book.closed.fill")
                        }

                        Button {
                            showingTabsSheet = true
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "square.on.square")
                                Text("\(browser.tabs.count)")
                                    .font(tokens.telemetryFont(size: 12, weight: .bold))
                            }
                        }

                        Button {
                            browser.addTab()
                        } label: {
                            Image(systemName: "plus.square")
                        }
                    }
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(tokens.textPrimary)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .background(tokens.surface)
                }
            }
            .navigationTitle("AdGuard Browser")
            .navigationBarTitleDisplayMode(.inline)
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
            .sheet(item: $browser.pendingPrompt) { prompt in
                DownloadConfirmSheet(
                    initialPrompt: prompt,
                    onConfirm: { latestPrompt, finalFilename, expectedSHA, boostEnabled in
                        coordinator.addInput(
                            latestPrompt.urlString,
                            expectedSHA256: expectedSHA,
                            boostEnabled: boostEnabled,
                            customFilename: finalFilename,
                            knownSize: latestPrompt.totalBytes,
                            supportsByteRanges: latestPrompt.supportsByteRanges,
                            referrerURL: latestPrompt.referrerURL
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

// MARK: - Normal Pre-Download Info Popup (Req #3, #6, #7)

private struct DownloadConfirmSheet: View {
    let initialPrompt: InterceptedDownloadPrompt
    let onConfirm: (InterceptedDownloadPrompt, String, String?, Bool) -> Void
    let onCancel: () -> Void

    @EnvironmentObject private var themeManager: ThemeManager
    @EnvironmentObject private var settings: AppSettings
    @StateObject private var browser = BoltBrowserStore.shared

    @State private var filename: String
    @State private var expectedSHA256: String = ""
    @State private var boostEnabled: Bool = true

    init(
        initialPrompt: InterceptedDownloadPrompt,
        onConfirm: @escaping (InterceptedDownloadPrompt, String, String?, Bool) -> Void,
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

                        // Metadata details
                        VStack(spacing: 10) {
                            infoRow(
                                label: "File Size",
                                value: prompt.isProbing
                                    ? "Checking server..."
                                    : (prompt.totalBytes > 0 ? ByteCountFormatter.string(fromByteCount: prompt.totalBytes, countStyle: .file) : "Unknown"),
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

                            TextField("Optional expected SHA-256 checksum", text: $expectedSHA256)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .font(tokens.telemetryFont(size: 11, weight: .regular))
                                .foregroundStyle(tokens.textPrimary)
                                .padding(10)
                                .boltCard(tokens, elevated: true)
                        }
                        .padding(14)
                        .boltCard(tokens)

                        Button {
                            onConfirm(prompt, filename, expectedSHA256.isEmpty ? nil : expectedSHA256, boostEnabled)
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

// MARK: - Bookmarks & History Library Sheet (Req #11)

private struct BrowserLibrarySheet: View {
    @ObservedObject var browser: BoltBrowserStore
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var themeManager: ThemeManager

    @State private var section = 0 // 0 = Bookmarks, 1 = History
    @State private var query = ""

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
                if section == 1 && !browser.history.isEmpty {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Clear", role: .destructive) {
                            browser.clearHistory()
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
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

// MARK: - WKWebView Container + Long-Press Link Context Menu (Req #12)

private struct BoltWebViewContainer: UIViewRepresentable {
    let tabID: UUID
    let initialURLString: String
    let adGuardEnabled: Bool
    @ObservedObject var store: BoltBrowserStore
    let onCompletedRefresh: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(store: store, onCompletedRefresh: onCompletedRefresh)
    }

    func makeUIView(context: Context) -> WKWebView {
        if let existing = store.webViews[tabID] {
            existing.navigationDelegate = context.coordinator
            existing.uiDelegate = context.coordinator
            context.coordinator.tabID = tabID
            return existing
        }

        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.allowsLinkPreview = true
        context.coordinator.tabID = tabID
        context.coordinator.appliedAdGuardState = adGuardEnabled
        store.webViews[tabID] = webView

        Task {
            if adGuardEnabled, let list = await AdGuardRuleCompiler.shared.loadRuleList() {
                webView.configuration.userContentController.add(list)
            }
            if let url = URL(string: initialURLString) {
                webView.load(URLRequest(url: url))
            }
        }
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        if context.coordinator.tabID != tabID {
            context.coordinator.tabID = tabID
            if let existing = store.webViews[tabID], existing !== uiView {
                if let url = URL(string: initialURLString) {
                    uiView.load(URLRequest(url: url))
                }
            } else if let url = URL(string: initialURLString), uiView.url == nil {
                uiView.load(URLRequest(url: url))
            }
        }

        if context.coordinator.appliedAdGuardState != adGuardEnabled {
            context.coordinator.appliedAdGuardState = adGuardEnabled
            Task {
                let controller = uiView.configuration.userContentController
                controller.removeAllContentRuleLists()
                if adGuardEnabled, let list = await AdGuardRuleCompiler.shared.loadRuleList() {
                    controller.add(list)
                }
            }
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        let store: BoltBrowserStore
        let onCompletedRefresh: () -> Void
        var tabID: UUID = UUID()
        var appliedAdGuardState: Bool?

        init(store: BoltBrowserStore, onCompletedRefresh: @escaping () -> Void) {
            self.store = store
            self.onCompletedRefresh = onCompletedRefresh
        }

        // Open target="_blank" links in active WebView cleanly
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
                webView.load(URLRequest(url: url))
            }
            return nil
        }

        // Long-press link menu (Copy Link, Open in New Tab, Download Link, Bookmark, Share)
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

            if navigationAction.navigationType == .linkActivated, BoltBrowserStore.looksLikeDownloadableFile(url: url) {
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
            if let url = navigationResponse.response.url,
               (!navigationResponse.canShowMIMEType || BoltBrowserStore.looksLikeDownloadableMIME(navigationResponse.response.mimeType)) {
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
