import Foundation
import WebKit

public struct BrowserTab: Identifiable, Codable, Equatable {
    public let id: UUID
    public var title: String
    public var urlString: String

    public init(id: UUID = UUID(), title: String = "New Tab", urlString: String = BoltBrowserStore.homeURLString) {
        self.id = id
        self.title = title
        self.urlString = urlString
    }
}

public struct BrowserBookmark: Identifiable, Codable, Equatable {
    public let id: UUID
    public var title: String
    public var urlString: String
    public let createdAt: Date

    public init(id: UUID = UUID(), title: String, urlString: String, createdAt: Date = Date()) {
        self.id = id
        self.title = title
        self.urlString = urlString
        self.createdAt = createdAt
    }
}

public struct BrowserHistoryEntry: Identifiable, Codable, Equatable {
    public let id: UUID
    public var title: String
    public var urlString: String
    public let visitedAt: Date

    public init(id: UUID = UUID(), title: String, urlString: String, visitedAt: Date = Date()) {
        self.id = id
        self.title = title
        self.urlString = urlString
        self.visitedAt = visitedAt
    }
}

public struct DetectedMediaItem: Identifiable, Equatable {
    public let id = UUID()
    public let urlString: String
    public let title: String
    public let isHLS: Bool
    public let isAudio: Bool
    public let referrerURL: String?
    public let detectedAt: Date
}

public struct GrabbedPageLink: Identifiable, Equatable {
    public let id = UUID()
    public let urlString: String
    public let filename: String
    public let category: BoltFileCategory
    public let isHLS: Bool
    public let referrerURL: String?
}

public struct BoltBrowserBackup: Codable {
    public var version: Int = 1
    public var exportedAt: Date = Date()
    public var bookmarks: [BrowserBookmark]
    public var history: [BrowserHistoryEntry]

    public init(
        version: Int = 1,
        exportedAt: Date = Date(),
        bookmarks: [BrowserBookmark],
        history: [BrowserHistoryEntry]
    ) {
        self.version = version
        self.exportedAt = exportedAt
        self.bookmarks = bookmarks
        self.history = history
    }
}

private struct BrowserPersistedState: Codable {
    var tabs: [BrowserTab]
    var bookmarks: [BrowserBookmark]
    var history: [BrowserHistoryEntry]
}

public struct InterceptedDownloadPrompt: Identifiable {
    public let id = UUID()
    public var urlString: String
    public var referrerURL: String?
    public var cookieHeader: String?
    public var userAgent: String?
    public var filename: String
    public var isMagnet: Bool
    public var isTorrentFile: Bool
    public var isProbing: Bool
    public var totalBytes: Int64
    public var supportsByteRanges: Bool
    public var mimeType: String?
}

@MainActor
public final class BoltBrowserStore: ObservableObject {
    public static let shared = BoltBrowserStore()
    public static let homeURLString = "bolt://home"

    @Published public var tabs: [BrowserTab] = []
    @Published public var activeTabID: UUID
    @Published public var bookmarks: [BrowserBookmark] = []
    @Published public var history: [BrowserHistoryEntry] = []

    @Published public var addressText: String = ""
    @Published public var isLoading: Bool = false
    @Published public var loadProgress: Double = 0
    @Published public var canGoBack: Bool = false
    @Published public var canGoForward: Bool = false
    @Published public var pendingPrompt: InterceptedDownloadPrompt?
    @Published public var shareSheetURL: URL?

    @Published public var detectedMediaByTab: [UUID: [DetectedMediaItem]] = [:]
    @Published public var blockedAdsCountByTab: [UUID: Int] = [:]
    @Published public var desktopModeEnabled: Bool = false
    @Published public var autoOpenVideoInCustomPlayer: Bool = true
    @Published public var activePlayerSource: PlayableMediaSource?
    @Published public var focusAddressBarTrigger: Int = 0
    @Published public var isToolbarCollapsed: Bool = false

    public var webViews: [UUID: WKWebView] = [:]
    private let legacyTabsURL: URL
    private let stateURL: URL
    private var lastInterceptedURL: String?
    private var lastInterceptedAt: Date?
    private var lastAutoPlayerURL: String?
    private var lastAutoPlayerAt: Date?

    private init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: appSupport, withIntermediateDirectories: true)
        self.legacyTabsURL = appSupport.appendingPathComponent("BoltTabs.json")
        self.stateURL = appSupport.appendingPathComponent("BoltBrowserData.json")

        if let data = try? Data(contentsOf: stateURL),
           let decoded = try? JSONDecoder().decode(BrowserPersistedState.self, from: data) {
            let loadedTabs = decoded.tabs.isEmpty ? [BrowserTab()] : decoded.tabs
            self.tabs = loadedTabs
            self.activeTabID = loadedTabs[0].id
            self.addressText = Self.displayAddress(for: loadedTabs[0].urlString)
            self.bookmarks = decoded.bookmarks
            self.history = decoded.history
        } else if let data = try? Data(contentsOf: legacyTabsURL),
                  let decodedTabs = try? JSONDecoder().decode([BrowserTab].self, from: data),
                  !decodedTabs.isEmpty {
            self.tabs = decodedTabs
            self.activeTabID = decodedTabs[0].id
            self.addressText = Self.displayAddress(for: decodedTabs[0].urlString)
        } else {
            let initial = BrowserTab()
            self.tabs = [initial]
            self.activeTabID = initial.id
            self.addressText = ""
        }
    }

    public static func displayAddress(for rawURL: String) -> String {
        (rawURL == homeURLString || rawURL == "about:blank") ? "" : rawURL
    }

    public var isShowingHomePage: Bool {
        let raw = activeTab?.urlString ?? Self.homeURLString
        return raw == Self.homeURLString
    }

    public var activeTab: BrowserTab? {
        tabs.first(where: { $0.id == activeTabID })
    }

    public var activeDetectedMedia: [DetectedMediaItem] {
        detectedMediaByTab[activeTabID] ?? []
    }

    public var activeBlockedAdsCount: Int {
        blockedAdsCountByTab[activeTabID] ?? 0
    }

    public func saveState() {
        let state = BrowserPersistedState(tabs: tabs, bookmarks: bookmarks, history: history)
        if let data = try? JSONEncoder().encode(state) {
            try? data.write(to: stateURL, options: .atomic)
        }
    }

    public func addTab(urlString: String = BoltBrowserStore.homeURLString) {
        let tab = BrowserTab(title: "New Tab", urlString: urlString)
        tabs.append(tab)
        activeTabID = tab.id
        addressText = Self.displayAddress(for: urlString)
        isToolbarCollapsed = false
        saveState()
    }

    public func closeTab(id: UUID) {
        webViews.removeValue(forKey: id)
        detectedMediaByTab.removeValue(forKey: id)
        blockedAdsCountByTab.removeValue(forKey: id)
        tabs.removeAll(where: { $0.id == id })
        if tabs.isEmpty {
            let fresh = BrowserTab()
            tabs = [fresh]
            activeTabID = fresh.id
            addressText = ""
        } else if activeTabID == id, let first = tabs.first {
            activeTabID = first.id
            addressText = Self.displayAddress(for: first.urlString)
        }
        saveState()
    }

    public func selectTab(id: UUID) {
        activeTabID = id
        isToolbarCollapsed = false
        if let tab = tabs.first(where: { $0.id == id }) {
            addressText = Self.displayAddress(for: tab.urlString)
        }
        if let wv = webViews[id] {
            canGoBack = wv.canGoBack
            canGoForward = wv.canGoForward
            isLoading = wv.isLoading
            loadProgress = wv.estimatedProgress
        }
    }

    public func navigate(to input: String) {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isToolbarCollapsed = false

        if trimmed == Self.homeURLString || trimmed == "about:blank" {
            if let idx = tabs.firstIndex(where: { $0.id == activeTabID }) {
                tabs[idx].urlString = Self.homeURLString
                tabs[idx].title = "New Tab"
                addressText = ""
                saveState()
            }
            detectedMediaByTab[activeTabID] = []
            blockedAdsCountByTab[activeTabID] = 0
            if let blank = URL(string: "about:blank") {
                webViews[activeTabID]?.load(URLRequest(url: blank))
            }
            return
        }

        if trimmed.lowercased().hasPrefix("magnet:") {
            DownloadCoordinator.shared.beginMagnetPreview(trimmed)
            return
        }

        let targetURL: URL?
        if trimmed.contains("://") {
            targetURL = URL(string: trimmed)
        } else if trimmed.contains(".") && !trimmed.contains(" ") {
            targetURL = URL(string: "https://\(trimmed)")
        } else {
            let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? trimmed
            targetURL = URL(string: "https://duckduckgo.com/?q=\(encoded)")
        }

        guard let url = targetURL else { return }
        if let idx = tabs.firstIndex(where: { $0.id == activeTabID }) {
            tabs[idx].urlString = url.absoluteString
            addressText = url.absoluteString
            saveState()
        }
        detectedMediaByTab[activeTabID] = []
        blockedAdsCountByTab[activeTabID] = 0
        webViews[activeTabID]?.load(URLRequest(url: url))
    }

    public func updateTabState(id: UUID, title: String?, url: String?, wv: WKWebView, recordHistory: Bool = false) {
        let currentSavedURL = tabs.first(where: { $0.id == id })?.urlString ?? Self.homeURLString
        let resolvedURL: String? = {
            guard let url, !url.isEmpty else { return nil }
            if url == "about:blank" {
                // Never overwrite an active website URL with about:blank (prevents bouncing back to Homepage on download/popup cancellation)
                return currentSavedURL == Self.homeURLString ? Self.homeURLString : nil
            }
            return url
        }()

        if let idx = tabs.firstIndex(where: { $0.id == id }) {
            if let title, !title.isEmpty, resolvedURL != Self.homeURLString {
                tabs[idx].title = title
            }
            if let resolvedURL {
                tabs[idx].urlString = resolvedURL
            }
            saveState()
        }
        if id == activeTabID {
            if let resolvedURL {
                addressText = Self.displayAddress(for: resolvedURL)
            }
            canGoBack = wv.canGoBack
            canGoForward = wv.canGoForward
            isLoading = wv.isLoading
            loadProgress = wv.estimatedProgress
        }
        if recordHistory, let resolvedURL, resolvedURL.hasPrefix("http") {
            self.recordHistory(title: (title?.isEmpty == false) ? title! : resolvedURL, urlString: resolvedURL)
        }
    }

    // MARK: - Media Sniffer & Ad Counter

    public func recordDetectedMedia(tabID: UUID, urlString: String, title: String?, isHLS: Bool, isAudio: Bool, referrer: String?) {
        let clean = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.hasPrefix("http") else { return }
        // Ignore raw segment URLs (.ts / .m4s) if playlist or media already captured
        let lowerPath = (URL(string: clean)?.path ?? clean).lowercased()
        if lowerPath.hasSuffix(".ts") || lowerPath.hasSuffix(".m4s") { return }

        var list = detectedMediaByTab[tabID] ?? []
        if list.contains(where: { $0.urlString == clean }) { return }

        let fallbackTitle = URL(string: clean)?.lastPathComponent.nilIfEmpty ?? (isHLS ? "HLS Video Stream" : "Media File")
        let displayTitle = (title?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty) ?? fallbackTitle
        list.insert(
            DetectedMediaItem(
                urlString: clean,
                title: displayTitle,
                isHLS: isHLS || lowerPath.contains(".m3u8"),
                isAudio: isAudio,
                referrerURL: referrer,
                detectedAt: Date()
            ),
            at: 0
        )
        detectedMediaByTab[tabID] = list
    }

    public func rescanActivePageMedia() async {
        let tabID = activeTabID
        guard let wv = webViews[tabID] else { return }
        let currentURL = wv.url?.absoluteString ?? activeTab?.urlString
        let js = """
        (function() {
          const found = [];
          const seen = new Set();
          const mediaRe = /\\.(m3u8|mp4|m4a|mp3|aac|webm|mkv|mov|ogg|wav|flac)(\\?|#|$)/i;
          function push(url, isAudioHint) {
            if (!url || typeof url !== 'string') return;
            try {
              const abs = new URL(url, location.href).href;
              if (!abs.startsWith('http') || seen.has(abs)) return;
              const lower = abs.toLowerCase();
              if (lower.endsWith('.ts') || lower.endsWith('.m4s')) return;
              if (!mediaRe.test(abs) && !lower.includes('.m3u8')) return;
              seen.add(abs);
              const isHLS = lower.includes('.m3u8');
              const isAudio = !!isAudioHint || /\\.(mp3|m4a|aac|ogg|wav|flac)(\\?|#|$)/i.test(abs);
              found.push({ url: abs, isHLS: isHLS, isAudio: isAudio, title: document.title || '' });
            } catch (e) {}
          }
          document.querySelectorAll('video, audio, source').forEach(el => {
            const tag = el.tagName.toLowerCase();
            if (el.closest('a[href]') && el.muted && el.loop) return;
            push(el.currentSrc || el.src || el.getAttribute('src'), tag === 'audio');
          });
          if (window.performance && performance.getEntriesByType) {
            performance.getEntriesByType('resource').forEach(r => push(r.name, false));
          }
          return found;
        })();
        """
        guard let rawList = try? await wv.evaluateJavaScript(js) as? [[String: Any]] else { return }
        for entry in rawList {
            guard let urlStr = entry["url"] as? String else { continue }
            let isHLS = entry["isHLS"] as? Bool ?? false
            let isAudio = entry["isAudio"] as? Bool ?? false
            let title = entry["title"] as? String
            recordDetectedMedia(
                tabID: tabID,
                urlString: urlStr,
                title: title,
                isHLS: isHLS,
                isAudio: isAudio,
                referrer: currentURL
            )
        }
    }

    public func recordBlockedAd(tabID: UUID) {
        blockedAdsCountByTab[tabID, default: 0] += 1
    }

    public func openInCustomPlayer(
        urlString: String,
        title: String?,
        isHLS: Bool,
        isAudio: Bool,
        referrer: String?,
        isAutoTrigger: Bool = false
    ) {
        guard let url = URL(string: urlString), urlString.hasPrefix("http") else { return }
        if isAutoTrigger {
            guard autoOpenVideoInCustomPlayer,
                  activePlayerSource == nil,
                  pendingPrompt == nil,
                  DownloadCoordinator.shared.pendingTorrentPreview == nil else { return }
            let now = Date()
            if lastAutoPlayerURL == urlString, let at = lastAutoPlayerAt, now.timeIntervalSince(at) < 4.0 {
                return
            }
            lastAutoPlayerURL = urlString
            lastAutoPlayerAt = now
        }
        let cleanTitle = (title?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty)
            ?? (url.lastPathComponent.nilIfEmpty ?? "Video Stream")
        activePlayerSource = PlayableMediaSource(
            url: url,
            title: cleanTitle,
            isHLS: isHLS || url.path.lowercased().contains(".m3u8"),
            isAudio: isAudio,
            referrerURL: referrer
        )
    }

    // MARK: - File Grabber (DOM + Sniffed Streams + Custom URL Scan)

    public func grabLinksFromActivePage() async -> [GrabbedPageLink] {
        var results: [GrabbedPageLink] = []
        var seen: Set<String> = []
        let pageURL = webViews[activeTabID]?.url?.absoluteString ?? activeTab?.urlString

        // 1. Include all sniffed HLS / media streams from this tab
        for media in activeDetectedMedia {
            if seen.insert(media.urlString).inserted {
                let name = media.isHLS ? "\(StoragePaths.sanitizedFilename(media.title, fallback: "stream")).mp4" : StoragePaths.sanitizedFilename(media.title, fallback: "media.mp4")
                results.append(GrabbedPageLink(
                    urlString: media.urlString,
                    filename: name,
                    category: media.isAudio ? .music : .video,
                    isHLS: media.isHLS,
                    referrerURL: media.referrerURL ?? pageURL
                ))
            }
        }

        // 2. Scan active DOM for all links, video/audio sources, and high-res images
        if let wv = webViews[activeTabID],
           let raw = try? await wv.evaluateJavaScript(Self.fileGrabberJSSource) as? [[String: String]] {
            for entry in raw {
                guard let urlStr = entry["url"], !urlStr.isEmpty, seen.insert(urlStr).inserted,
                      let url = URL(string: urlStr) else { continue }
                let label = entry["name"]?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
                let lastComp = url.lastPathComponent.nilIfEmpty ?? (url.host ?? "file")
                let filename = StoragePaths.sanitizedFilename(label ?? lastComp, fallback: lastComp)
                let isHLS = url.path.lowercased().contains(".m3u8")
                let isTorrent = url.scheme?.lowercased() == "magnet" || url.pathExtension.lowercased() == "torrent"
                let desc = FileTypeHelper.describe(filename: url.pathExtension.isEmpty ? filename : url.lastPathComponent, isTorrent: isTorrent)
                results.append(GrabbedPageLink(
                    urlString: urlStr,
                    filename: isHLS ? "\((filename as NSString).deletingPathExtension).mp4" : filename,
                    category: desc.category,
                    isHLS: isHLS,
                    referrerURL: pageURL
                ))
            }
        }

        return results
    }

    public func grabLinksFromRemoteURL(_ urlString: String) async -> [GrabbedPageLink] {
        guard let targetURL = URL(string: urlString.trimmingCharacters(in: .whitespacesAndNewlines)),
              let (data, _) = try? await URLSession.shared.data(from: targetURL),
              let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .ascii) else {
            return []
        }

        var results: [GrabbedPageLink] = []
        var seen: Set<String> = []
        let pattern = #"(?:href|src)=["']([^"'#]+)["']"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return [] }
        let matches = regex.matches(in: html, range: NSRange(html.startIndex..., in: html))
        for m in matches {
            guard let r = Range(m.range(at: 1), in: html) else { continue }
            let rawLink = String(html[r])
            let resolved: URL? = rawLink.lowercased().hasPrefix("magnet:")
                ? URL(string: rawLink)
                : URL(string: rawLink, relativeTo: targetURL)?.absoluteURL
            guard let finalURL = resolved else { continue }
            let abs = finalURL.absoluteString
            let isMediaOrDownload = Self.looksLikeDownloadableFile(url: finalURL)
                || finalURL.scheme?.lowercased() == "magnet"
                || finalURL.path.lowercased().contains(".m3u8")
            guard isMediaOrDownload, seen.insert(abs).inserted else { continue }

            let isHLS = finalURL.path.lowercased().contains(".m3u8")
            let isTorrent = finalURL.scheme?.lowercased() == "magnet" || finalURL.pathExtension.lowercased() == "torrent"
            let filename = StoragePaths.sanitizedFilename(finalURL.lastPathComponent, fallback: isTorrent ? "torrent" : "file")
            let desc = FileTypeHelper.describe(filename: filename, isTorrent: isTorrent)
            results.append(GrabbedPageLink(
                urlString: abs,
                filename: isHLS ? "\((filename as NSString).deletingPathExtension).mp4" : filename,
                category: desc.category,
                isHLS: isHLS,
                referrerURL: urlString
            ))
        }
        return results
    }

    // MARK: - Bookmarks & History

    public func isBookmarked(_ urlString: String) -> Bool {
        bookmarks.contains { $0.urlString == urlString }
    }

    public func toggleBookmark(title: String, urlString: String) {
        guard !urlString.isEmpty else { return }
        if let idx = bookmarks.firstIndex(where: { $0.urlString == urlString }) {
            bookmarks.remove(at: idx)
        } else {
            let cleanTitle = title.isEmpty ? urlString : title
            bookmarks.insert(BrowserBookmark(title: cleanTitle, urlString: urlString), at: 0)
        }
        saveState()
    }

    public func addBookmark(title: String, urlString: String) {
        guard !urlString.isEmpty, !isBookmarked(urlString) else { return }
        bookmarks.insert(BrowserBookmark(title: title.isEmpty ? urlString : title, urlString: urlString), at: 0)
        saveState()
    }

    public func removeBookmark(id: UUID) {
        bookmarks.removeAll { $0.id == id }
        saveState()
    }

    public func recordHistory(title: String, urlString: String) {
        if let first = history.first, first.urlString == urlString {
            history[0].title = title
            saveState()
            return
        }
        history.insert(BrowserHistoryEntry(title: title, urlString: urlString), at: 0)
        if history.count > 500 {
            history.removeLast(history.count - 500)
        }
        saveState()
    }

    public func removeHistoryEntry(id: UUID) {
        history.removeAll { $0.id == id }
        saveState()
    }

    public func clearHistory() {
        history.removeAll()
        saveState()
    }

    public func makeBrowserBackupData() -> Data? {
        let payload = BoltBrowserBackup(bookmarks: bookmarks, history: history)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try? encoder.encode(payload)
    }

    public func restoreBrowserBackup(from fileURL: URL) throws -> (bookmarksAdded: Int, historyAdded: Int) {
        let accessed = fileURL.startAccessingSecurityScopedResource()
        defer {
            if accessed { fileURL.stopAccessingSecurityScopedResource() }
        }
        let data = try Data(contentsOf: fileURL)

        let isoDecoder = JSONDecoder()
        isoDecoder.dateDecodingStrategy = .iso8601
        let defaultDecoder = JSONDecoder()

        let incomingBookmarks: [BrowserBookmark]
        let incomingHistory: [BrowserHistoryEntry]

        if let backup = (try? isoDecoder.decode(BoltBrowserBackup.self, from: data))
            ?? (try? defaultDecoder.decode(BoltBrowserBackup.self, from: data)) {
            incomingBookmarks = backup.bookmarks
            incomingHistory = backup.history
        } else if let persisted = (try? defaultDecoder.decode(BrowserPersistedState.self, from: data))
            ?? (try? isoDecoder.decode(BrowserPersistedState.self, from: data)) {
            incomingBookmarks = persisted.bookmarks
            incomingHistory = persisted.history
        } else {
            throw NSError(
                domain: "BoltBrowserBackup",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Invalid backup JSON file. Choose a Bolt browser backup .json file."]
            )
        }

        var seenBookmarkURLs = Set(bookmarks.map { $0.urlString })
        var bookmarksAdded = 0
        for bm in incomingBookmarks {
            guard !bm.urlString.isEmpty, seenBookmarkURLs.insert(bm.urlString).inserted else { continue }
            bookmarks.append(bm)
            bookmarksAdded += 1
        }
        bookmarks.sort { $0.createdAt > $1.createdAt }

        var seenHistoryKeys = Set(history.map { "\($0.urlString)#\(Int($0.visitedAt.timeIntervalSince1970))" })
        var historyAdded = 0
        for entry in incomingHistory {
            let key = "\(entry.urlString)#\(Int(entry.visitedAt.timeIntervalSince1970))"
            guard !entry.urlString.isEmpty, seenHistoryKeys.insert(key).inserted else { continue }
            history.append(entry)
            historyAdded += 1
        }
        history.sort { $0.visitedAt > $1.visitedAt }
        if history.count > 500 {
            history = Array(history.prefix(500))
        }

        saveState()
        return (bookmarksAdded: bookmarksAdded, historyAdded: historyAdded)
    }

    // MARK: - Download & Link Refresh Interception

    public func handleInterceptedDownload(
        url: URL,
        suggestedFilename: String?,
        mimeType: String?,
        onCompletedRefresh: @escaping () -> Void
    ) {
        let urlStr = url.absoluteString
        let now = Date()

        if pendingPrompt != nil || DownloadCoordinator.shared.pendingTorrentPreview != nil {
            return
        }
        if let prevURL = lastInterceptedURL, prevURL == urlStr,
           let prevAt = lastInterceptedAt, now.timeIntervalSince(prevAt) < 2.5 {
            return
        }
        lastInterceptedURL = urlStr
        lastInterceptedAt = now

        let currentPageURL = webViews[activeTabID]?.url?.absoluteString ?? activeTab?.urlString

        if url.scheme?.lowercased() == "magnet" {
            DownloadCoordinator.shared.beginMagnetPreview(urlStr)
            return
        }

        if DownloadCoordinator.shared.refreshingLinkForItemID != nil {
            DownloadCoordinator.shared.completeBrowserLinkRefresh(newURL: urlStr, newReferrer: currentPageURL)
            onCompletedRefresh()
            return
        }

        if url.pathExtension.lowercased() == "torrent" || (mimeType?.lowercased().contains("bittorrent") == true) {
            Task {
                do {
                    let (localURL, _) = try await URLSession.shared.download(from: url)
                    let renamed = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).torrent")
                    try? FileManager.default.removeItem(at: renamed)
                    try FileManager.default.moveItem(at: localURL, to: renamed)
                    await MainActor.run {
                        DownloadCoordinator.shared.beginTorrentFilePreview(url: renamed)
                    }
                } catch {
                    await MainActor.run {
                        DownloadCoordinator.shared.bannerMessage = "Failed to fetch .torrent: \(error.localizedDescription)"
                    }
                }
            }
            return
        }

        let isHLS = url.path.lowercased().contains(".m3u8") || (mimeType?.lowercased().contains("mpegurl") == true)
        let initialName = (suggestedFilename?.isEmpty == false)
            ? StoragePaths.sanitizedFilename(suggestedFilename!)
            : StoragePaths.sanitizedFilename(url.lastPathComponent, fallback: isHLS ? "stream.mp4" : (url.host ?? "download.bin"))

        let activeUA = AppSettings.shared.effectiveUserAgent(desktopMode: desktopModeEnabled)
        let prompt = InterceptedDownloadPrompt(
            urlString: urlStr,
            referrerURL: currentPageURL,
            cookieHeader: nil,
            userAgent: activeUA,
            filename: isHLS ? "\((initialName as NSString).deletingPathExtension).mp4" : initialName,
            isMagnet: false,
            isTorrentFile: false,
            isProbing: !isHLS,
            totalBytes: 0,
            supportsByteRanges: false,
            mimeType: isHLS ? "application/vnd.apple.mpegurl" : mimeType
        )
        let promptID = prompt.id
        self.pendingPrompt = prompt

        guard !isHLS else { return }

        Task {
            let cookieHeader = await Self.extractCookieHeader(for: url)
            await MainActor.run {
                if var cur = self.pendingPrompt, cur.id == promptID {
                    cur.cookieHeader = cookieHeader
                    self.pendingPrompt = cur
                }
            }
            let probe = try? await RemoteFileProbeResult.inspect(
                url: url,
                userAgent: activeUA,
                referrerURL: currentPageURL,
                cookieHeader: cookieHeader
            )
            await MainActor.run {
                guard var current = self.pendingPrompt, current.id == promptID else { return }
                current.isProbing = false
                if let probe {
                    current.urlString = probe.resolvedURL.absoluteString
                    if !probe.filename.isEmpty { current.filename = probe.filename }
                    current.totalBytes = probe.totalBytes
                    current.supportsByteRanges = probe.supportsByteRanges
                    current.mimeType = probe.mimeType ?? current.mimeType
                }
                self.pendingPrompt = current
            }
        }
    }

    private static func extractCookieHeader(for url: URL) async -> String? {
        let host = (url.host ?? "").lowercased()
        guard !host.isEmpty else { return nil }
        let path = url.path.isEmpty ? "/" : url.path
        let allCookies = await WKWebsiteDataStore.default().httpCookieStore.allCookies()
        let matching = allCookies.filter { cookie in
            let domain = cookie.domain.lowercased()
            let domainMatch = domain.hasPrefix(".")
                ? (host == String(domain.dropFirst()) || host.hasSuffix(domain))
                : (host == domain || host.hasSuffix("." + domain))
            let pathMatch = path.hasPrefix(cookie.path)
            let secureOk = !cookie.isSecure || url.scheme?.lowercased() == "https"
            return domainMatch && pathMatch && secureOk
        }
        guard !matching.isEmpty else { return nil }
        return matching.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
    }

    public static func looksLikeDownloadableFile(url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        let downloadableExts: Set<String> = [
            "zip", "rar", "7z", "tar", "gz", "bz2", "xz", "zst", "tgz",
            "ipa", "tipa", "apk", "apks", "xapk", "dmg", "pkg", "exe", "msi", "iso", "img",
            "mp4", "mkv", "mov", "avi", "webm", "m4v", "mp3", "flac", "wav", "aac", "m4a",
            "pdf", "epub", "torrent", "bin", "deb", "m3u8"
        ]
        return downloadableExts.contains(ext)
    }

    public static func looksLikeDownloadableMIME(_ mime: String?) -> Bool {
        guard let mime = mime?.lowercased() else { return false }
        if mime.contains("bittorrent") || mime.contains("mpegurl") { return true }
        if mime.contains("octet-stream") || mime.contains("zip") || mime.contains("x-rar") || mime.contains("x-7z") {
            return true
        }
        if mime.hasPrefix("video/") || mime.hasPrefix("audio/") {
            return true
        }
        return false
    }

    // MARK: - Injected Media Sniffer & DOM Grabber JS

    public static let mediaSnifferScriptSource: String = """
    (function() {
      if (window.__boltMediaSnifferInstalled) return;
      window.__boltMediaSnifferInstalled = true;

      const mediaPattern = /\\.(m3u8|mp4|m4a|mp3|aac|webm|mkv|mov|ogg|wav|flac)(\\?|#|$)/i;
      const seen = new Set();
      let latestHLS = null;
      let latestMedia = null;

      function isFeedOrThumbnailVideo(el) {
        if (!el) return true;
        try {
          if (el.closest('a[href]')) return true;
          if (el.closest('ytm-rich-item-renderer, ytm-video-with-context-renderer, ytm-compact-video-renderer, ytm-grid-video-renderer, ytm-reel-item-renderer, [class*="thumbnail"], [class*="preview-"], [class*="feed-item"]')) return true;
          if (el.muted && el.loop) return true;
          const r = el.getBoundingClientRect();
          if (r.width < 180 || r.height < 100) return true;
        } catch (e) {}
        return false;
      }

      function reportMedia(url, kind, title) {
        if (!url || typeof url !== 'string') return;
        try {
          const abs = new URL(url, location.href).href;
          if (!abs.startsWith('http')) return;
          const lower = abs.toLowerCase();
          if (lower.endsWith('.ts') || lower.endsWith('.m4s') || lower.includes('storyboard') || lower.includes('ptracking') || lower.includes('log_event')) return;
          if (!mediaPattern.test(abs) && kind !== 'video' && kind !== 'audio' && !lower.includes('m3u8')) return;
          const isHLS = lower.includes('.m3u8');
          const isAudio = kind === 'audio' || /\\.(mp3|m4a|aac|ogg|wav|flac)(\\?|#|$)/i.test(abs);
          if (isHLS) latestHLS = abs;
          latestMedia = abs;
          if (seen.has(abs)) return;
          seen.add(abs);
          window.webkit?.messageHandlers?.boltMediaSniffer?.postMessage({
            event: 'detected',
            url: abs,
            isHLS: isHLS,
            isAudio: isAudio,
            title: title || document.title || ''
          });
        } catch (e) {}
      }

      const origFetch = window.fetch;
      if (origFetch) {
        window.fetch = function(input) {
          try {
            const url = (typeof input === 'string') ? input : (input && input.url);
            reportMedia(url, 'fetch', document.title);
          } catch (e) {}
          return origFetch.apply(this, arguments);
        };
      }

      const origOpen = XMLHttpRequest.prototype.open;
      XMLHttpRequest.prototype.open = function(method, url) {
        try { reportMedia(url, 'xhr', document.title); } catch (e) {}
        return origOpen.apply(this, arguments);
      };

      // Videos stay playing inline on the page. Never auto-open Custom Player during scroll or autoplay.
      // Only open Custom Player when user explicitly taps an active player video (not a feed preview card).
      let tapStart = null;
      document.addEventListener('touchstart', function(e) {
        if (e.touches && e.touches.length === 1) {
          tapStart = { x: e.touches[0].clientX, y: e.touches[0].clientY, t: Date.now(), moved: false };
        } else {
          tapStart = null;
        }
      }, { passive: true, capture: true });

      document.addEventListener('touchmove', function(e) {
        if (!tapStart || !e.touches || !e.touches[0]) return;
        const dx = Math.abs(e.touches[0].clientX - tapStart.x);
        const dy = Math.abs(e.touches[0].clientY - tapStart.y);
        if (dx > 10 || dy > 10) tapStart.moved = true;
      }, { passive: true, capture: true });

      function findTappedPlayerVideo(e) {
        const targetEl = e.target;
        if (targetEl && targetEl.closest && targetEl.closest('button, a[href], input, select, [role="button"], .ytp-button, .icon-button')) {
          return null;
        }
        if (targetEl && targetEl.tagName && targetEl.tagName.toLowerCase() === 'video') {
          return isFeedOrThumbnailVideo(targetEl) ? null : targetEl;
        }
        const x = e.clientX;
        const y = e.clientY;
        if (typeof x !== 'number' || typeof y !== 'number') return null;
        const videos = document.querySelectorAll('video');
        for (const v of videos) {
          if (isFeedOrThumbnailVideo(v)) continue;
          const r = v.getBoundingClientRect();
          if (x >= r.left && x <= r.right && y >= r.top && y <= r.bottom) {
            return v;
          }
        }
        return null;
      }

      document.addEventListener('click', function(e) {
        try {
          if (tapStart && (tapStart.moved || (Date.now() - tapStart.t) > 450)) {
            tapStart = null;
            return;
          }
          tapStart = null;
          const el = findTappedPlayerVideo(e);
          if (!el) return;
          const raw = el.currentSrc || el.src || '';
          let target = (raw && raw.startsWith('http')) ? raw : (latestHLS || latestMedia);
          if (!target || !target.startsWith('http')) return;
          const lower = target.toLowerCase();
          const isHLS = lower.includes('.m3u8');
          const isAudio = /\\.(mp3|m4a|aac|ogg|wav|flac)(\\?|#|$)/i.test(lower);
          el.pause();
          setTimeout(() => { try { el.pause(); } catch (_) {} }, 120);
          window.webkit?.messageHandlers?.boltMediaSniffer?.postMessage({
            event: 'playInCustomPlayer',
            url: target,
            isHLS: isHLS,
            isAudio: isAudio,
            title: document.title || ''
          });
        } catch (err) {}
      }, true);

      function scanElements() {
        document.querySelectorAll('video, audio, source').forEach(el => {
          const tag = el.tagName.toLowerCase();
          if (tag === 'video' && isFeedOrThumbnailVideo(el)) return;
          const src = el.currentSrc || el.src || el.getAttribute('src');
          const kind = tag === 'audio' ? 'audio' : 'video';
          if (src) reportMedia(src, kind, document.title);
        });
      }

      document.addEventListener('DOMContentLoaded', scanElements);
      const obs = new MutationObserver(scanElements);
      obs.observe(document.documentElement, { childList: true, subtree: true, attributes: true, attributeFilter: ['src'] });
      setInterval(scanElements, 2500);
    })();
    """

    public static let fileGrabberJSSource: String = """
    (function() {
      const out = [];
      const seen = new Set();
      const exts = /\\.(mp4|mkv|mov|avi|webm|m4v|m3u8|mp3|flac|wav|aac|m4a|zip|rar|7z|tar|gz|bz2|xz|ipa|tipa|apk|dmg|pkg|exe|msi|iso|pdf|epub|torrent|jpg|jpeg|png|webp|gif)(\\?|#|$)/i;
      function push(url, name) {
        if (!url || typeof url !== 'string') return;
        try {
          if (url.startsWith('magnet:')) {
            if (!seen.has(url)) { seen.add(url); out.push({ url: url, name: name || 'Magnet Link' }); }
            return;
          }
          const abs = new URL(url, location.href).href;
          if (!abs.startsWith('http') || seen.has(abs)) return;
          seen.add(abs);
          out.push({ url: abs, name: name || '' });
        } catch (e) {}
      }
      document.querySelectorAll('a[href]').forEach(a => {
        const href = a.getAttribute('href') || a.href;
        if (href && (href.startsWith('magnet:') || exts.test(href) || a.hasAttribute('download'))) {
          push(href, (a.getAttribute('download') || a.innerText || '').trim());
        }
      });
      document.querySelectorAll('video, audio, source').forEach(m => {
        push(m.currentSrc || m.src || m.getAttribute('src'), document.title);
      });
      document.querySelectorAll('img[src]').forEach(img => {
        const s = img.currentSrc || img.src;
        if (s && (img.naturalWidth >= 250 || exts.test(s))) push(s, img.alt || '');
      });
      return out;
    })();
    """
}

private extension String {
    var nilIfEmpty: String? {
        let t = trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }
}
