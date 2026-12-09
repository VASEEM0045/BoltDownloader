import Foundation
import WebKit

public struct BrowserTab: Identifiable, Codable, Equatable {
    public let id: UUID
    public var title: String
    public var urlString: String

    public init(id: UUID = UUID(), title: String = "New Tab", urlString: String = "https://duckduckgo.com") {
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

private struct BrowserPersistedState: Codable {
    var tabs: [BrowserTab]
    var bookmarks: [BrowserBookmark]
    var history: [BrowserHistoryEntry]
}

public struct InterceptedDownloadPrompt: Identifiable {
    public let id = UUID()
    public var urlString: String
    public var referrerURL: String?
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

    public var webViews: [UUID: WKWebView] = [:]
    private let legacyTabsURL: URL
    private let stateURL: URL
    private var lastInterceptedURL: String?
    private var lastInterceptedAt: Date?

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
            self.addressText = loadedTabs[0].urlString
            self.bookmarks = decoded.bookmarks
            self.history = decoded.history
        } else if let data = try? Data(contentsOf: legacyTabsURL),
                  let decodedTabs = try? JSONDecoder().decode([BrowserTab].self, from: data),
                  !decodedTabs.isEmpty {
            self.tabs = decodedTabs
            self.activeTabID = decodedTabs[0].id
            self.addressText = decodedTabs[0].urlString
        } else {
            let initial = BrowserTab()
            self.tabs = [initial]
            self.activeTabID = initial.id
            self.addressText = initial.urlString
        }
    }

    public var activeTab: BrowserTab? {
        tabs.first(where: { $0.id == activeTabID })
    }

    public func saveState() {
        let state = BrowserPersistedState(tabs: tabs, bookmarks: bookmarks, history: history)
        if let data = try? JSONEncoder().encode(state) {
            try? data.write(to: stateURL, options: .atomic)
        }
    }

    public func addTab(urlString: String = "https://duckduckgo.com") {
        let tab = BrowserTab(title: "New Tab", urlString: urlString)
        tabs.append(tab)
        activeTabID = tab.id
        addressText = urlString
        saveState()
    }

    public func closeTab(id: UUID) {
        webViews.removeValue(forKey: id)
        tabs.removeAll(where: { $0.id == id })
        if tabs.isEmpty {
            let fresh = BrowserTab()
            tabs = [fresh]
            activeTabID = fresh.id
            addressText = fresh.urlString
        } else if activeTabID == id, let first = tabs.first {
            activeTabID = first.id
            addressText = first.urlString
        }
        saveState()
    }

    public func selectTab(id: UUID) {
        activeTabID = id
        if let tab = tabs.first(where: { $0.id == id }) {
            addressText = tab.urlString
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
        webViews[activeTabID]?.load(URLRequest(url: url))
    }

    public func updateTabState(id: UUID, title: String?, url: String?, wv: WKWebView, recordHistory: Bool = false) {
        if let idx = tabs.firstIndex(where: { $0.id == id }) {
            if let title, !title.isEmpty { tabs[idx].title = title }
            if let url, !url.isEmpty { tabs[idx].urlString = url }
            saveState()
        }
        if id == activeTabID {
            if let url, !url.isEmpty { addressText = url }
            canGoBack = wv.canGoBack
            canGoForward = wv.canGoForward
            isLoading = wv.isLoading
            loadProgress = wv.estimatedProgress
        }
        if recordHistory, let url, !url.isEmpty, url.hasPrefix("http") {
            self.recordHistory(title: (title?.isEmpty == false) ? title! : url, urlString: url)
        }
    }

    // MARK: - Bookmarks & History (Req #11)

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

    // MARK: - Download & Link Refresh Interception (Req #2, #3, #10)

    public func handleInterceptedDownload(
        url: URL,
        suggestedFilename: String?,
        mimeType: String?,
        onCompletedRefresh: @escaping () -> Void
    ) {
        let urlStr = url.absoluteString
        let now = Date()

        // Never re-open or start duplicate popups if one is already open or just fired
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

        let initialName = (suggestedFilename?.isEmpty == false)
            ? StoragePaths.sanitizedFilename(suggestedFilename!)
            : StoragePaths.sanitizedFilename(url.lastPathComponent, fallback: url.host ?? "download.bin")

        let prompt = InterceptedDownloadPrompt(
            urlString: urlStr,
            referrerURL: currentPageURL,
            filename: initialName,
            isMagnet: false,
            isTorrentFile: false,
            isProbing: true,
            totalBytes: 0,
            supportsByteRanges: false,
            mimeType: mimeType
        )
        let promptID = prompt.id
        self.pendingPrompt = prompt

        Task {
            let probe = try? await RemoteFileProbeResult.inspect(url: url)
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

    public static func looksLikeDownloadableFile(url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        let downloadableExts: Set<String> = [
            "zip", "rar", "7z", "tar", "gz", "bz2", "xz", "zst", "tgz",
            "ipa", "tipa", "apk", "apks", "xapk", "dmg", "pkg", "exe", "msi", "iso", "img",
            "mp4", "mkv", "mov", "avi", "webm", "m4v", "mp3", "flac", "wav", "aac", "m4a",
            "pdf", "epub", "torrent", "bin", "deb"
        ]
        return downloadableExts.contains(ext)
    }

    public static func looksLikeDownloadableMIME(_ mime: String?) -> Bool {
        guard let mime = mime?.lowercased() else { return false }
        if mime.contains("bittorrent") { return true }
        if mime.contains("octet-stream") || mime.contains("zip") || mime.contains("x-rar") || mime.contains("x-7z") {
            return true
        }
        if mime.hasPrefix("video/") || mime.hasPrefix("audio/") {
            return true
        }
        return false
    }
}
