import SwiftUI
import WebKit

struct BrowserView: View {
    let onTransferQueued: () -> Void

    @EnvironmentObject private var themeManager: ThemeManager
    @EnvironmentObject private var coordinator: DownloadCoordinator
    @EnvironmentObject private var settings: AppSettings
    @StateObject private var browser = BoltBrowserStore.shared
    @State private var showingTabsSheet = false

    var body: some View {
        let tokens = themeManager.tokens

        NavigationStack {
            ZStack {
                tokens.background.ignoresSafeArea()

                VStack(spacing: 0) {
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
                        store: browser
                    )
                    .padding(.top, 6)

                    // Bottom navigation toolbar
                    HStack(spacing: 24) {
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
            .sheet(isPresented: $showingTabsSheet) {
                BrowserTabsSheet(browser: browser)
            }
            .confirmationDialog(
                "Download Intercepted",
                isPresented: Binding(
                    get: { browser.pendingPrompt != nil },
                    set: { if !$0 { browser.pendingPrompt = nil } }
                ),
                titleVisibility: .visible
            ) {
                if let prompt = browser.pendingPrompt {
                    if prompt.isMagnet {
                        Button("Start Magnet Torrent") {
                            coordinator.addMagnet(prompt.urlString)
                            browser.pendingPrompt = nil
                            onTransferQueued()
                        }
                    } else {
                        Button("Download with Wi-Fi + Cellular Boost") {
                            coordinator.addInput(prompt.urlString, expectedSHA256: nil, boostEnabled: true)
                            browser.pendingPrompt = nil
                            onTransferQueued()
                        }
                        Button("Standard Single-Path Download") {
                            coordinator.addInput(prompt.urlString, expectedSHA256: nil, boostEnabled: false)
                            browser.pendingPrompt = nil
                            onTransferQueued()
                        }
                    }
                    Button("Cancel", role: .cancel) {
                        browser.pendingPrompt = nil
                    }
                }
            } message: {
                if let prompt = browser.pendingPrompt {
                    Text(prompt.filename)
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

private struct BoltWebViewContainer: UIViewRepresentable {
    let tabID: UUID
    let initialURLString: String
    let adGuardEnabled: Bool
    @ObservedObject var store: BoltBrowserStore

    func makeCoordinator() -> Coordinator {
        Coordinator(store: store)
    }

    func makeUIView(context: Context) -> WKWebView {
        if let existing = store.webViews[tabID] {
            existing.navigationDelegate = context.coordinator
            context.coordinator.tabID = tabID
            return existing
        }

        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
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

    final class Coordinator: NSObject, WKNavigationDelegate {
        let store: BoltBrowserStore
        var tabID: UUID = UUID()
        var appliedAdGuardState: Bool?

        init(store: BoltBrowserStore) {
            self.store = store
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let url = navigationAction.request.url else {
                decisionHandler(.allow)
                return
            }

            if url.scheme?.lowercased() == "magnet" {
                Task { @MainActor in
                    self.store.pendingPrompt = InterceptedDownloadPrompt(
                        urlString: url.absoluteString,
                        filename: "Magnet Link",
                        isMagnet: true,
                        isTorrentFile: false
                    )
                }
                decisionHandler(.cancel)
                return
            }

            if navigationAction.navigationType == .linkActivated, BoltBrowserStore.looksLikeDownloadableFile(url: url) {
                Task { @MainActor in
                    self.store.pendingPrompt = InterceptedDownloadPrompt(
                        urlString: url.absoluteString,
                        filename: url.lastPathComponent.isEmpty ? url.absoluteString : url.lastPathComponent,
                        isMagnet: false,
                        isTorrentFile: url.pathExtension.lowercased() == "torrent"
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
                    self.store.pendingPrompt = InterceptedDownloadPrompt(
                        urlString: url.absoluteString,
                        filename: navigationResponse.response.suggestedFilename ?? url.lastPathComponent,
                        isMagnet: false,
                        isTorrentFile: url.pathExtension.lowercased() == "torrent"
                    )
                }
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            Task { @MainActor in
                self.store.updateTabState(id: self.tabID, title: webView.title, url: webView.url?.absoluteString, wv: webView)
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            Task { @MainActor in
                self.store.updateTabState(id: self.tabID, title: webView.title, url: webView.url?.absoluteString, wv: webView)
            }
        }
    }
}
