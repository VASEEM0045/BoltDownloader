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

public struct InterceptedDownloadPrompt: Identifiable {
    public let id = UUID()
    public let urlString: String
    public let filename: String
    public let isMagnet: Bool
    public let isTorrentFile: Bool
}

@MainActor
public final class BoltBrowserStore: ObservableObject {
    public static let shared = BoltBrowserStore()

    @Published public var tabs: [BrowserTab] = []
    @Published public var activeTabID: UUID
    @Published public var addressText: String = ""
    @Published public var isLoading: Bool = false
    @Published public var loadProgress: Double = 0
    @Published public var canGoBack: Bool = false
    @Published public var canGoForward: Bool = false
    @Published public var pendingPrompt: InterceptedDownloadPrompt?

    public var webViews: [UUID: WKWebView] = [:]
    private let persistenceURL: URL

    private init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: appSupport, withIntermediateDirectories: true)
        self.persistenceURL = appSupport.appendingPathComponent("BoltTabs.json")

        if let data = try? Data(contentsOf: persistenceURL),
           let decoded = try? JSONDecoder().decode([BrowserTab].self, from: data),
           !decoded.isEmpty {
            self.tabs = decoded
            self.activeTabID = decoded[0].id
            self.addressText = decoded[0].urlString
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

    public func saveTabs() {
        if let data = try? JSONEncoder().encode(tabs) {
            try? data.write(to: persistenceURL, options: .atomic)
        }
    }

    public func addTab(urlString: String = "https://duckduckgo.com") {
        let tab = BrowserTab(title: "New Tab", urlString: urlString)
        tabs.append(tab)
        activeTabID = tab.id
        addressText = urlString
        saveTabs()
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
        saveTabs()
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
            pendingPrompt = InterceptedDownloadPrompt(
                urlString: trimmed,
                filename: "Magnet Link",
                isMagnet: true,
                isTorrentFile: false
            )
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
            saveTabs()
        }
        webViews[activeTabID]?.load(URLRequest(url: url))
    }

    public func updateTabState(id: UUID, title: String?, url: String?, wv: WKWebView) {
        if let idx = tabs.firstIndex(where: { $0.id == id }) {
            if let title, !title.isEmpty { tabs[idx].title = title }
            if let url, !url.isEmpty { tabs[idx].urlString = url }
            saveTabs()
        }
        if id == activeTabID {
            if let url, !url.isEmpty { addressText = url }
            canGoBack = wv.canGoBack
            canGoForward = wv.canGoForward
            isLoading = wv.isLoading
            loadProgress = wv.estimatedProgress
        }
    }

    public static func looksLikeDownloadableFile(url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        let downloadableExts: Set<String> = [
            "zip", "rar", "7z", "tar", "gz", "bz2", "xz",
            "ipa", "apk", "dmg", "pkg", "exe", "msi", "iso", "img",
            "mp4", "mkv", "mov", "avi", "webm", "mp3", "flac", "wav",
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
