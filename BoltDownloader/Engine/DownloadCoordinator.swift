import Foundation
import SwiftUI
import UIKit
import WebKit

@MainActor
public final class DownloadCoordinator: ObservableObject {
    public static let shared = DownloadCoordinator()

    @Published public private(set) var items: [DownloadItem] = []
    @Published public var exportProgressByID: [UUID: Double] = [:]
    @Published public var bannerMessage: String?
    @Published public var pendingTorrentPreview: PendingTorrentPreview?
    @Published public var refreshingLinkForItemID: UUID?
    @Published public var requestedBrowserNavigationURL: String?
    @Published public private(set) var isBackupInProgress = false

    private let torrentManager = TorrentManager()
    private var activeBoostJobs: [UUID: DualBoostJob] = [:]
    private var activeBoostTasks: [UUID: Task<Void, Never>] = [:]
    private var activeHLSJobs: [UUID: HLSDownloadAndMP4Job] = [:]
    private var activeHLSTasks: [UUID: Task<Void, Never>] = [:]
    private let persistenceURL: URL

    private init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: appSupport, withIntermediateDirectories: true)
        self.persistenceURL = appSupport.appendingPathComponent("BoltDownloads.json")
        StoragePaths.migrateLegacyStagingIfNeeded()
        loadPersistedItems()

        torrentManager.onStatusesUpdated = { [weak self] statuses in
            self?.applyTorrentStatuses(statuses)
        }

        BackgroundKeepAliveManager.shared.configure { [weak self] in
            guard let self else { return false }
            return self.items.contains { $0.state == .downloading || $0.state == .verifying } || self.pendingTorrentPreview != nil
        }

        restoreTorrents()
        consumeSharedHandoffs()
        scheduleQueuedHTTPDownloads()
    }

    public func scheduleBackgroundWorkResume() {
        var changed = false
        for idx in items.indices where items[idx].kind == .hlsVideo && items[idx].state == .paused {
            let metaURL = StoragePaths.stagingDirectory
                .appendingPathComponent("hls_\(items[idx].id.uuidString)", isDirectory: true)
                .appendingPathComponent("hls_meta.json")
            if FileManager.default.fileExists(atPath: metaURL.path) {
                items[idx].state = .queued
                changed = true
            }
        }
        if changed { savePersistedItems() }
        scheduleQueuedHTTPDownloads()
    }

    // MARK: - Persistence

    private func loadPersistedItems() {
        guard let data = try? Data(contentsOf: persistenceURL),
              let decoded = try? JSONDecoder().decode([DownloadItem].self, from: data) else {
            return
        }
        self.items = decoded.map { item in
            var copy = item
            if (copy.kind == .httpBoost || copy.kind == .hlsVideo) && (copy.state == .downloading || copy.state == .verifying) {
                // Close any prior elapsed run window cleanly
                if let started = copy.activeRunStartedAt {
                    copy.accumulatedElapsedSeconds += max(0, copy.updatedAt.timeIntervalSince(started))
                    copy.activeRunStartedAt = nil
                }
                let hlsMeta = StoragePaths.stagingDirectory
                    .appendingPathComponent("hls_\(copy.id.uuidString)", isDirectory: true)
                    .appendingPathComponent("hls_meta.json")
                // Auto-resume interrupted HLS conversion on relaunch if segments already finished downloading
                copy.state = (copy.kind == .hlsVideo && FileManager.default.fileExists(atPath: hlsMeta.path)) ? .queued : .paused
                copy.conversionProgress = nil
                copy.wifiBytesPerSec = 0
                copy.cellularBytesPerSec = 0
                copy.activeWifiConnections = 0
                copy.activeCellularConnections = 0
            }
            return copy
        }
    }

    private func savePersistedItems() {
        if let data = try? JSONEncoder().encode(items) {
            try? data.write(to: persistenceURL, options: .atomic)
        }
        BackgroundKeepAliveManager.shared.updateDemand()
    }

    private func restoreTorrents() {
        for item in items where item.kind == .torrent {
            if let hash = item.torrentStats?.infoHash, !hash.isEmpty {
                torrentManager.restoreSavedTorrent(infoHash: hash, id: item.id)
            } else if item.sourceURL.lowercased().hasPrefix("magnet:") {
                _ = try? torrentManager.startMagnetMetadataPreview(item.sourceURL, id: item.id)
            }
        }
    }

    // MARK: - Background / App-Switch Checkpoint Flushing

    public func flushActiveCheckpointsOnResign() {
        BackgroundKeepAliveManager.shared.holdImmediateAssertionIfNeeded()
        for job in activeBoostJobs.values {
            Task { await job.flushCheckpoint() }
        }
        saveTorrentCheckpoints()
        savePersistedItems()
        pushActiveNotificationsOnBackground()
    }

    public func pushActiveNotificationsOnBackground() {
        for item in items where item.state == .downloading || item.state == .verifying {
            if item.kind == .hlsVideo && item.state == .verifying {
                NotificationManager.shared.updateBackgroundProgress(
                    id: item.id,
                    title: item.title,
                    status: item.hlsStatusText ?? "Converting to MP4...",
                    progress: item.conversionProgress ?? 0,
                    phaseKey: "convert",
                    force: true
                )
            } else {
                NotificationManager.shared.updateBackgroundProgress(
                    id: item.id,
                    title: item.title,
                    status: item.hlsStatusText ?? "Downloading...",
                    progress: item.totalBytes > 0 ? item.progress : nil,
                    phaseKey: "download",
                    force: true
                )
            }
        }
    }

    // MARK: - Share Extension & URL Scheme Handoffs

    public func consumeSharedHandoffs() {
        let pending = SharedQueueHandoff.dequeueAll()
        for entry in pending {
            if let relPath = entry.torrentRelativePath,
               let dir = SharedQueueHandoff.sharedTorrentsDirectory {
                let fileURL = dir.appendingPathComponent(relPath)
                if FileManager.default.fileExists(atPath: fileURL.path) {
                    beginTorrentFilePreview(url: fileURL)
                    try? FileManager.default.removeItem(at: fileURL)
                    continue
                }
            }
            addInput(entry.urlOrMagnet, expectedSHA256: nil, boostEnabled: entry.useBoost, referrerURL: nil)
        }
    }

    public func handleIncomingURL(_ url: URL) {
        if url.scheme?.lowercased() == "magnet" {
            beginMagnetPreview(url.absoluteString)
            return
        }
        if url.isFileURL && url.pathExtension.lowercased() == "torrent" {
            beginTorrentFilePreview(url: url)
            return
        }
        guard url.scheme?.lowercased() == BoltConstants.urlScheme else { return }

        let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let queryMap: [String: String] = Dictionary(
            (comps?.queryItems ?? []).compactMap { item in
                guard let val = item.value else { return nil }
                return (item.name.lowercased(), val)
            },
            uniquingKeysWith: { first, _ in first }
        )

        let action = (url.host ?? url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))).lowercased()

        switch action {
        case "download", "add":
            if let rawTarget = queryMap["url"], !rawTarget.isEmpty {
                let filename = queryMap["filename"]?.nilIfBlank
                let ref = queryMap["referrer"]?.nilIfBlank
                let boostFlag: Bool = {
                    if let b = queryMap["boost"]?.lowercased() {
                        return b == "1" || b == "true" || b == "yes"
                    }
                    return AppSettings.shared.dualBoostByDefault
                }()
                addInput(
                    rawTarget,
                    expectedSHA256: nil,
                    boostEnabled: boostFlag,
                    customFilename: filename,
                    referrerURL: ref
                )
                bannerMessage = "Shortcut queued download."
            }
        case "magnet", "torrent":
            if let magnetOrTorrent = (queryMap["uri"] ?? queryMap["url"])?.nilIfBlank {
                if magnetOrTorrent.lowercased().hasPrefix("magnet:") {
                    beginMagnetPreview(magnetOrTorrent)
                } else {
                    addInput(magnetOrTorrent, expectedSHA256: nil, boostEnabled: AppSettings.shared.dualBoostByDefault)
                }
            }
        case "browser", "open":
            if let target = queryMap["url"]?.nilIfBlank {
                requestedBrowserNavigationURL = target
            }
        case "pause-all", "pauseall":
            pauseAllActive()
            bannerMessage = "Paused all active transfers via Shortcuts."
        case "resume-all", "resumeall":
            resumeAllPaused()
            bannerMessage = "Resumed paused transfers via Shortcuts."
        default:
            if let target = queryMap["url"]?.nilIfBlank {
                addInput(target, expectedSHA256: nil, boostEnabled: AppSettings.shared.dualBoostByDefault, referrerURL: queryMap["referrer"]?.nilIfBlank)
            } else {
                consumeSharedHandoffs()
            }
        }

        if let xSuccess = queryMap["x-success"]?.nilIfBlank, let callbackURL = URL(string: xSuccess) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                UIApplication.shared.open(callbackURL)
            }
        }
    }

    public func pauseAllActive() {
        let targets = items.filter { $0.state == .downloading || $0.state == .queued || $0.state == .verifying }
        for item in targets {
            pause(id: item.id)
        }
    }

    public func resumeAllPaused() {
        let targets = items.filter { $0.state == .paused }
        for item in targets {
            resume(id: item.id)
        }
    }

    // MARK: - Pre-Download Torrent Inspection (Req #2)

    public func beginMagnetPreview(_ magnetURI: String) {
        let id = UUID()
        let fallbackName = extractDisplayName(fromMagnet: magnetURI) ?? "Magnet Transfer"
        do {
            let hash = try torrentManager.startMagnetMetadataPreview(magnetURI, id: id)
            pendingTorrentPreview = PendingTorrentPreview(
                id: id,
                isMagnet: true,
                sourceString: magnetURI,
                copiedTorrentURL: nil,
                infoHash: hash,
                title: fallbackName,
                totalBytes: 0,
                isMetadataReady: false,
                peersConnected: 0,
                files: []
            )
            BackgroundKeepAliveManager.shared.updateDemand()
        } catch {
            bannerMessage = "Invalid magnet link: \(error.localizedDescription)"
        }
    }

    public func beginTorrentFilePreview(url: URL, presentDelaySeconds: Double = 0) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }

        let id = UUID()
        let copied = StoragePaths.torrentsDirectory.appendingPathComponent("\(id.uuidString).torrent")
        do {
            if FileManager.default.fileExists(atPath: copied.path) {
                try FileManager.default.removeItem(at: copied)
            }
            if let rawData = try? Data(contentsOf: url) {
                try rawData.write(to: copied, options: .atomic)
            } else {
                try FileManager.default.copyItem(at: url, to: copied)
            }
            let preview = try torrentManager.inspectTorrentFile(at: copied)
            let mapped = preview.files.map { fi in
                TorrentFileEntry(id: fi.index, path: fi.path, size: fi.size, downloaded: 0, priority: 4)
            }
            let builtPreview = PendingTorrentPreview(
                id: id,
                isMagnet: false,
                sourceString: url.lastPathComponent,
                copiedTorrentURL: copied,
                infoHash: preview.infoHash,
                title: preview.name,
                totalBytes: preview.totalBytes,
                isMetadataReady: true,
                peersConnected: 0,
                files: mapped
            )
            if presentDelaySeconds > 0 {
                Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: UInt64(presentDelaySeconds * 1_000_000_000))
                    self?.pendingTorrentPreview = builtPreview
                }
            } else {
                pendingTorrentPreview = builtPreview
            }
        } catch {
            try? FileManager.default.removeItem(at: copied)
            bannerMessage = "Failed to inspect .torrent: \(error.localizedDescription)"
        }
    }

    public func cancelTorrentPreview() {
        guard let preview = pendingTorrentPreview else { return }
        if preview.isMagnet && !preview.infoHash.isEmpty {
            torrentManager.remove(infoHash: preview.infoHash, deleteFiles: true)
        }
        if let copied = preview.copiedTorrentURL {
            try? FileManager.default.removeItem(at: copied)
        }
        pendingTorrentPreview = nil
        BackgroundKeepAliveManager.shared.updateDemand()
    }

    public func confirmTorrentPreview(selectedIndices: [Int]) {
        guard let preview = pendingTorrentPreview else { return }
        pendingTorrentPreview = nil

        let selectedTotal = preview.files
            .filter { selectedIndices.contains($0.id) }
            .reduce(Int64(0)) { $0 + $1.size }

        var item = DownloadItem(
            id: preview.id,
            title: preview.title,
            sourceURL: preview.sourceString,
            kind: .torrent,
            state: .downloading,
            boostEnabled: false,
            totalBytes: selectedTotal > 0 ? selectedTotal : preview.totalBytes
        )

        if preview.isMagnet {
            torrentManager.confirmMagnetPreview(infoHash: preview.infoHash, selectedIndices: selectedIndices)
            let updatedFiles = preview.files.map { f -> TorrentFileEntry in
                var copy = f
                copy.priority = selectedIndices.contains(f.id) ? 4 : 0
                return copy
            }
            item.torrentStats = TorrentLiveStats(
                infoHash: preview.infoHash,
                peersConnected: preview.peersConnected,
                stateString: "Downloading",
                isMetadataReady: true,
                files: updatedFiles
            )
            items.insert(item, at: 0)
            savePersistedItems()
        } else if let copied = preview.copiedTorrentURL {
            do {
                let hash = try torrentManager.addTorrentFile(at: copied, id: preview.id, selectedIndices: selectedIndices)
                let updatedFiles = preview.files.map { f -> TorrentFileEntry in
                    var copy = f
                    copy.priority = selectedIndices.contains(f.id) ? 4 : 0
                    return copy
                }
                item.torrentStats = TorrentLiveStats(
                    infoHash: hash,
                    stateString: "Checking",
                    isMetadataReady: true,
                    files: updatedFiles
                )
                items.insert(item, at: 0)
                savePersistedItems()
            } catch {
                item.state = .failed
                item.errorMessage = error.localizedDescription
                items.insert(item, at: 0)
                savePersistedItems()
            }
        }
    }

    // MARK: - Adding HTTP / Magnet Downloads

    public func addInput(
        _ rawInput: String,
        expectedSHA256: String?,
        boostEnabled: Bool,
        customFilename: String? = nil,
        knownSize: Int64 = 0,
        supportsByteRanges: Bool = false,
        referrerURL: String? = nil,
        cookieHeader: String? = nil,
        userAgent: String? = nil
    ) {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        if trimmed.lowercased().hasPrefix("magnet:") {
            beginMagnetPreview(trimmed)
            return
        }

        guard let url = URL(string: trimmed), url.scheme != nil else {
            bannerMessage = "Enter a valid HTTP/HTTPS URL or magnet link."
            return
        }

        let isHLS = url.path.lowercased().contains(".m3u8") || trimmed.lowercased().contains(".m3u8")
        let fallback = StoragePaths.sanitizedFilename(url.lastPathComponent, fallback: isHLS ? "stream.mp4" : (url.host ?? "download.bin"))
        var title = (customFilename?.isEmpty == false) ? StoragePaths.sanitizedFilename(customFilename!) : fallback
        if isHLS && !title.lowercased().hasSuffix(".mp4") {
            let stem = (title as NSString).deletingPathExtension
            title = StoragePaths.sanitizedFilename("\(stem.isEmpty ? "video" : stem).mp4")
        }
        let normalizedSHA = SHA256Verifier.normalize(expectedSHA256)
        let resolvedUA = userAgent ?? AppSettings.shared.effectiveUserAgent
        let item = DownloadItem(
            title: title,
            sourceURL: trimmed,
            referrerURL: referrerURL,
            kind: isHLS ? .hlsVideo : .httpBoost,
            state: .queued,
            boostEnabled: isHLS ? false : boostEnabled,
            totalBytes: knownSize,
            supportsByteRanges: isHLS ? true : supportsByteRanges,
            partsTargetCount: isHLS ? 4 : AppSettings.shared.downloadPartsCount,
            expectedSHA256: normalizedSHA,
            cookieHeader: cookieHeader,
            userAgent: resolvedUA
        )
        items.insert(item, at: 0)
        savePersistedItems()
        scheduleQueuedHTTPDownloads()
    }

    private func extractDisplayName(fromMagnet magnet: String) -> String? {
        guard let comps = URLComponents(string: magnet),
              let dn = comps.queryItems?.first(where: { $0.name == "dn" })?.value,
              !dn.isEmpty else { return nil }
        return dn.removingPercentEncoding ?? dn
    }

    // MARK: - Expired Link Refresh via Built-in Browser (Req #10)

    public func startBrowserLinkRefresh(for id: UUID) -> String? {
        guard let item = items.first(where: { $0.id == id }) else { return nil }
        refreshingLinkForItemID = id
        let target = (item.referrerURL?.isEmpty == false) ? item.referrerURL! : item.sourceURL
        requestedBrowserNavigationURL = target
        return target
    }

    public func cancelBrowserLinkRefresh() {
        refreshingLinkForItemID = nil
    }

    public func completeBrowserLinkRefresh(newURL: String, newReferrer: String?) {
        guard let targetID = refreshingLinkForItemID else { return }
        refreshingLinkForItemID = nil
        updateExpiredLink(id: targetID, newURL: newURL, referrerURL: newReferrer)
        bannerMessage = "Link refreshed! Resuming download from saved position."
    }

    // MARK: - HTTP Boost Scheduling & Control

    private func scheduleQueuedHTTPDownloads() {
        let maxConcurrent = AppSettings.shared.maxConcurrentDownloads
        let activeCount = items.filter { ($0.kind == .httpBoost || $0.kind == .hlsVideo) && $0.state.isActive }.count
        var slotsAvailable = max(0, maxConcurrent - activeCount)

        for index in items.indices.reversed() where slotsAvailable > 0 {
            if items[index].kind == .httpBoost && items[index].state == .queued {
                startHTTPDownload(at: index)
                slotsAvailable -= 1
            } else if items[index].kind == .hlsVideo && items[index].state == .queued {
                startHLSDownload(at: index)
                slotsAvailable -= 1
            }
        }
    }

    private func startHLSDownload(at index: Int) {
        let item = items[index]
        guard let url = URL(string: item.sourceURL) else {
            items[index].state = .failed
            items[index].errorMessage = "Invalid HLS URL"
            savePersistedItems()
            return
        }

        items[index].state = .downloading
        items[index].errorMessage = nil
        items[index].conversionProgress = nil
        items[index].hlsStatusText = "Starting HLS..."
        items[index].activeRunStartedAt = Date()
        items[index].updatedAt = Date()
        savePersistedItems()
        NotificationManager.shared.requestPermissionIfNeeded()

        let job = HLSDownloadAndMP4Job(
            id: item.id,
            url: url,
            suggestedTitle: item.title,
            referrerURL: item.referrerURL,
            userAgent: item.userAgent ?? AppSettings.shared.effectiveUserAgent,
            cookieHeader: item.cookieHeader
        )
        activeHLSJobs[item.id] = job

        let itemID = item.id
        let task = Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await job.run { snap in
                    await MainActor.run {
                        guard let idx = self.items.firstIndex(where: { $0.id == itemID }) else { return }
                        self.items[idx].receivedBytes = snap.totalBytesDownloaded
                        self.items[idx].totalBytes = snap.estimatedTotalBytes

                        if snap.phase == .converting {
                            self.items[idx].state = .verifying
                            self.items[idx].conversionProgress = snap.conversionProgress
                            self.items[idx].wifiBytesPerSec = 0
                            self.items[idx].cellularBytesPerSec = 0
                            self.items[idx].hlsStatusText = snap.statusText
                            self.items[idx].updatedAt = Date()
                            NotificationManager.shared.updateBackgroundProgress(
                                id: itemID,
                                title: self.items[idx].title,
                                status: snap.statusText,
                                progress: snap.conversionProgress,
                                phaseKey: "convert"
                            )
                        } else {
                            self.items[idx].state = .downloading
                            self.items[idx].conversionProgress = nil
                            let wifiUp = InterfaceAvailabilityMonitor.shared.wifiAvailable
                            if wifiUp {
                                self.items[idx].wifiBytesPerSec = snap.bytesPerSec
                                self.items[idx].cellularBytesPerSec = 0
                            } else {
                                self.items[idx].wifiBytesPerSec = 0
                                self.items[idx].cellularBytesPerSec = snap.bytesPerSec
                            }
                            self.items[idx].hlsStatusText = snap.statusText
                            self.items[idx].updatedAt = Date()
                            let pct: Double? = snap.estimatedTotalBytes > 0
                                ? Double(snap.totalBytesDownloaded) / Double(snap.estimatedTotalBytes)
                                : nil
                            NotificationManager.shared.updateBackgroundProgress(
                                id: itemID,
                                title: self.items[idx].title,
                                status: snap.statusText,
                                progress: pct,
                                phaseKey: "download"
                            )
                        }
                    }
                }
                await MainActor.run {
                    self.activeHLSJobs.removeValue(forKey: itemID)
                    self.activeHLSTasks.removeValue(forKey: itemID)
                }
                await self.finishHTTPDownload(id: itemID, stagedURL: result.outputURL, filename: result.finalFilename, totalBytes: result.totalBytes)
            } catch HLSError.cancelled {
                await MainActor.run {
                    self.activeHLSJobs.removeValue(forKey: itemID)
                    self.activeHLSTasks.removeValue(forKey: itemID)
                    self.markPaused(id: itemID)
                }
            } catch {
                await MainActor.run {
                    self.activeHLSJobs.removeValue(forKey: itemID)
                    self.activeHLSTasks.removeValue(forKey: itemID)
                    self.markFailed(id: itemID, message: error.localizedDescription)
                }
            }
        }
        activeHLSTasks[item.id] = task
    }

    private func startHTTPDownload(at index: Int) {
        let item = items[index]
        guard let url = URL(string: item.sourceURL) else {
            items[index].state = .failed
            items[index].errorMessage = "Invalid URL"
            savePersistedItems()
            return
        }

        items[index].state = .downloading
        items[index].errorMessage = nil
        items[index].activeRunStartedAt = Date()
        items[index].updatedAt = Date()
        savePersistedItems()

        let settings = AppSettings.shared
        let job = DualBoostJob(
            id: item.id,
            url: url,
            suggestedTitle: item.title,
            boostEnabled: item.boostEnabled,
            partsTargetCount: item.partsTargetCount > 0 ? item.partsTargetCount : settings.downloadPartsCount,
            wifiMaxStreams: settings.wifiParallelStreams,
            cellularMaxStreams: settings.cellularParallelStreams,
            priorChunks: item.chunks,
            userAgent: item.userAgent ?? settings.effectiveUserAgent,
            referrerURL: item.referrerURL,
            cookieHeader: item.cookieHeader
        )
        activeBoostJobs[item.id] = job

        let itemID = item.id
        let task = Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await job.run { snapshot in
                    await MainActor.run {
                        self.applyBoostProgress(snapshot, for: itemID)
                    }
                }
                await self.finishHTTPDownload(id: itemID, stagedURL: result.stagedURL, filename: result.finalFilename, totalBytes: result.totalBytes)
            } catch BoostError.cancelled {
                await MainActor.run {
                    self.markPaused(id: itemID)
                }
            } catch {
                await MainActor.run {
                    self.markFailed(id: itemID, message: error.localizedDescription)
                }
            }
        }
        activeBoostTasks[item.id] = task
    }

    private func applyBoostProgress(_ snap: BoostProgressSnapshot, for id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        if !snap.suggestedTitle.isEmpty {
            items[idx].title = snap.suggestedTitle
        }
        items[idx].totalBytes = snap.totalBytes
        items[idx].receivedBytes = snap.receivedBytes
        items[idx].wifiBytesPerSec = snap.wifiBytesPerSec
        items[idx].cellularBytesPerSec = snap.cellularBytesPerSec
        items[idx].activeWifiConnections = snap.activeWifiConnections
        items[idx].activeCellularConnections = snap.activeCellularConnections
        items[idx].supportsByteRanges = snap.supportsByteRanges
        items[idx].eTag = snap.eTag
        items[idx].lastModified = snap.lastModified
        items[idx].chunks = snap.chunks
        items[idx].updatedAt = Date()
        NotificationManager.shared.updateBackgroundProgress(
            id: id,
            title: items[idx].title,
            status: "Downloading",
            progress: items[idx].totalBytes > 0 ? items[idx].progress : nil,
            phaseKey: "download"
        )
    }

    private func finishHTTPDownload(id: UUID, stagedURL: URL, filename: String, totalBytes: Int64) async {
        activeBoostJobs.removeValue(forKey: id)
        activeBoostTasks.removeValue(forKey: id)

        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        if let started = items[idx].activeRunStartedAt {
            items[idx].accumulatedElapsedSeconds += max(0, Date().timeIntervalSince(started))
            items[idx].activeRunStartedAt = nil
        }

        let finalTitle = items[idx].title.isEmpty ? filename : items[idx].title
        let relPath = StoragePaths.uniqueVaultRelativePath(for: finalTitle)
        let destURL = StoragePaths.vaultURL(for: relPath)

        do {
            if FileManager.default.fileExists(atPath: destURL.path) {
                try FileManager.default.removeItem(at: destURL)
            }
            try FileManager.default.moveItem(at: stagedURL, to: destURL)

            items[idx].title = finalTitle
            items[idx].localRelativePath = relPath
            items[idx].totalBytes = max(totalBytes, items[idx].receivedBytes)
            items[idx].receivedBytes = items[idx].totalBytes
            items[idx].conversionProgress = nil
            items[idx].hlsStatusText = nil
            items[idx].wifiBytesPerSec = 0
            items[idx].cellularBytesPerSec = 0
            items[idx].activeWifiConnections = 0
            items[idx].activeCellularConnections = 0
            items[idx].state = .completed
            items[idx].updatedAt = Date()
            savePersistedItems()
            NotificationManager.shared.notifyFinished(
                id: id,
                title: finalTitle,
                success: true,
                detail: "Saved to Vault: \(finalTitle)"
            )
            scheduleQueuedHTTPDownloads()
        } catch {
            markFailed(id: id, message: error.localizedDescription)
        }
    }

    private func closeElapsedWindow(at idx: Int) {
        if let started = items[idx].activeRunStartedAt {
            items[idx].accumulatedElapsedSeconds += max(0, Date().timeIntervalSince(started))
            items[idx].activeRunStartedAt = nil
        }
    }

    private func markPaused(id: UUID) {
        activeBoostJobs.removeValue(forKey: id)
        activeBoostTasks.removeValue(forKey: id)
        if let idx = items.firstIndex(where: { $0.id == id }) {
            closeElapsedWindow(at: idx)
            items[idx].state = .paused
            items[idx].wifiBytesPerSec = 0
            items[idx].cellularBytesPerSec = 0
            items[idx].activeWifiConnections = 0
            items[idx].activeCellularConnections = 0
            items[idx].updatedAt = Date()
            savePersistedItems()
        }
        NotificationManager.shared.clearNotification(id: id)
        scheduleQueuedHTTPDownloads()
    }

    private func markFailed(id: UUID, message: String) {
        activeBoostJobs.removeValue(forKey: id)
        activeBoostTasks.removeValue(forKey: id)
        if let idx = items.firstIndex(where: { $0.id == id }) {
            closeElapsedWindow(at: idx)
            items[idx].state = .failed
            items[idx].errorMessage = message
            items[idx].wifiBytesPerSec = 0
            items[idx].cellularBytesPerSec = 0
            items[idx].activeWifiConnections = 0
            items[idx].activeCellularConnections = 0
            items[idx].updatedAt = Date()
            savePersistedItems()
            NotificationManager.shared.notifyFinished(
                id: id,
                title: items[idx].title,
                success: false,
                detail: "\(items[idx].title): \(message)"
            )
        }
        scheduleQueuedHTTPDownloads()
    }

    // MARK: - Actions

    public func pause(id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        if items[idx].kind == .httpBoost {
            if let job = activeBoostJobs[id] {
                Task { await job.cancel() }
            } else {
                closeElapsedWindow(at: idx)
                items[idx].state = .paused
                savePersistedItems()
            }
        } else if items[idx].kind == .hlsVideo {
            if let job = activeHLSJobs[id] {
                Task { await job.cancel() }
            } else {
                closeElapsedWindow(at: idx)
                items[idx].state = .paused
                savePersistedItems()
            }
        } else if let hash = items[idx].torrentStats?.infoHash {
            torrentManager.pause(infoHash: hash)
            closeElapsedWindow(at: idx)
            items[idx].state = .paused
            items[idx].wifiBytesPerSec = 0
            savePersistedItems()
        }
    }

    public func resume(id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        if items[idx].kind == .httpBoost || items[idx].kind == .hlsVideo {
            items[idx].state = .queued
            items[idx].errorMessage = nil
            savePersistedItems()
            scheduleQueuedHTTPDownloads()
        } else if let hash = items[idx].torrentStats?.infoHash {
            if AppSettings.shared.disableTorrentSeedingPermanently && items[idx].state == .completed {
                bannerMessage = "Torrent seeding is permanently disabled."
                return
            }
            torrentManager.resume(infoHash: hash)
            items[idx].state = .downloading
            items[idx].activeRunStartedAt = Date()
            savePersistedItems()
        }
    }

    public func toggleBoost(id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }),
              items[idx].kind == .httpBoost else { return }
        let enabling = !items[idx].boostEnabled
        items[idx].boostEnabled = enabling
        if enabling && items[idx].partsTargetCount < 4 {
            items[idx].partsTargetCount = max(4, AppSettings.shared.downloadPartsCount)
        }
        items[idx].updatedAt = Date()
        savePersistedItems()

        // If currently downloading, restart cleanly from saved byte checkpoint so Cell + Wi-Fi workers engage immediately
        if items[idx].state == .downloading {
            if let job = activeBoostJobs[id] {
                Task {
                    await job.cancel()
                    await MainActor.run {
                        self.resume(id: id)
                    }
                }
            }
        } else if items[idx].state == .paused || items[idx].state == .failed {
            resume(id: id)
        }
        bannerMessage = enabling ? "Dual-Radio Boost (Wi-Fi + Cell) enabled." : "Switched task to single-path mode."
    }

    public func setDisableTorrentSeeding(_ disabled: Bool) {
        torrentManager.setDisableSeedingPermanently(disabled)
        if disabled {
            var changed = false
            for idx in items.indices where items[idx].kind == .torrent && items[idx].state == .completed {
                items[idx].wifiBytesPerSec = 0
                items[idx].torrentStats?.uploadBytesPerSec = 0
                items[idx].torrentStats?.stateString = "Completed (Seeding Off)"
                changed = true
            }
            if changed { savePersistedItems() }
        }
    }

    // MARK: - Studio Cache & Resume Temp Cleanup

    public func cacheAndResumeTempSizes() -> (cacheBytes: Int64, resumeTempBytes: Int64) {
        let fm = FileManager.default
        let cacheURL = fm.urls(for: .cachesDirectory, in: .userDomainMask).first
        let cachesSize = cacheURL.map { Self.directorySizeBytes(at: $0) } ?? 0
        let tmpSize = Self.directorySizeBytes(at: fm.temporaryDirectory)
        let urlCacheSize = Int64(URLCache.shared.currentDiskUsage)
        let stagingSize = Self.directorySizeBytes(at: StoragePaths.stagingDirectory)
        let resumeSize = Self.directorySizeBytes(at: StoragePaths.resumeDirectory)
        return (cachesSize + tmpSize + urlCacheSize, stagingSize + resumeSize)
    }

    public func clearAppCache() async -> Int64 {
        let before = cacheAndResumeTempSizes().cacheBytes
        URLCache.shared.removeAllCachedResponses()

        let fm = FileManager.default
        if let tmpItems = try? fm.contentsOfDirectory(at: fm.temporaryDirectory, includingPropertiesForKeys: nil) {
            for u in tmpItems {
                try? fm.removeItem(at: u)
            }
        }
        if let cacheURL = fm.urls(for: .cachesDirectory, in: .userDomainMask).first,
           let cacheItems = try? fm.contentsOfDirectory(at: cacheURL, includingPropertiesForKeys: nil) {
            for u in cacheItems {
                try? fm.removeItem(at: u)
            }
        }

        let cacheTypes: Set<String> = [
            WKWebsiteDataTypeDiskCache,
            WKWebsiteDataTypeMemoryCache,
            WKWebsiteDataTypeFetchCache,
            WKWebsiteDataTypeOfflineWebApplicationCache
        ]
        await withCheckedContinuation { cont in
            WKWebsiteDataStore.default().removeData(ofTypes: cacheTypes, modifiedSince: .distantPast) {
                cont.resume()
            }
        }
        bannerMessage = "Cleared App & Browser cache (\(ByteCountFormatter.string(fromByteCount: before, countStyle: .file)))."
        return before
    }

    public func clearResumeTempData() -> Int64 {
        let before = cacheAndResumeTempSizes().resumeTempBytes

        for (id, job) in activeBoostJobs {
            Task { await job.cancel() }
            activeBoostTasks[id]?.cancel()
        }
        activeBoostJobs.removeAll()
        activeBoostTasks.removeAll()

        for (id, job) in activeHLSJobs {
            Task { await job.cancel() }
            activeHLSTasks[id]?.cancel()
        }
        activeHLSJobs.removeAll()
        activeHLSTasks.removeAll()

        let fm = FileManager.default
        if let stagingItems = try? fm.contentsOfDirectory(at: StoragePaths.stagingDirectory, includingPropertiesForKeys: nil) {
            for u in stagingItems {
                try? fm.removeItem(at: u)
            }
        }
        if let resumeItems = try? fm.contentsOfDirectory(at: StoragePaths.resumeDirectory, includingPropertiesForKeys: nil) {
            for u in resumeItems {
                try? fm.removeItem(at: u)
            }
        }

        var didModify = false
        for idx in items.indices {
            if (items[idx].kind == .httpBoost || items[idx].kind == .hlsVideo) && items[idx].state != .completed {
                closeElapsedWindow(at: idx)
                items[idx].state = .paused
                items[idx].receivedBytes = 0
                items[idx].chunks = []
                items[idx].wifiBytesPerSec = 0
                items[idx].cellularBytesPerSec = 0
                items[idx].activeWifiConnections = 0
                items[idx].activeCellularConnections = 0
                items[idx].updatedAt = Date()
                didModify = true
            }
        }
        if didModify {
            savePersistedItems()
        }
        bannerMessage = "Cleared resume temp data (\(ByteCountFormatter.string(fromByteCount: before, countStyle: .file)))."
        return before
    }

    private static func directorySizeBytes(at url: URL) -> Int64 {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            if let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
               values.isRegularFile == true,
               let size = values.fileSize {
                total += Int64(size)
            }
        }
        return total
    }

    public func updateExpiredLink(id: UUID, newURL: String, referrerURL: String? = nil) {
        let trimmed = newURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard URL(string: trimmed) != nil,
              let idx = items.firstIndex(where: { $0.id == id }),
              (items[idx].kind == .httpBoost || items[idx].kind == .hlsVideo) else { return }
        items[idx].sourceURL = trimmed
        if let referrerURL, !referrerURL.isEmpty {
            items[idx].referrerURL = referrerURL
        }
        items[idx].errorMessage = nil
        items[idx].state = .queued
        savePersistedItems()
        scheduleQueuedHTTPDownloads()
    }

    public func exportToUSB(id: UUID, bookmarkData: Data? = nil) {
        guard let idx = items.firstIndex(where: { $0.id == id }),
              let rel = items[idx].localRelativePath else { return }
        let bookmark = bookmarkData ?? AppSettings.shared.usbExportBookmark
        guard let bookmark else {
            bannerMessage = StorageExportError.missingDestinationBookmark.errorDescription
            return
        }
        let sourceURL = StoragePaths.vaultURL(for: rel)
        let title = items[idx].title

        Task {
            do {
                let folderName = try await StorageExporter.exportSequential4MiB(
                    sourceURL: sourceURL,
                    destinationFolderBookmark: bookmark,
                    destinationFilename: title
                ) { pct in
                    Task { @MainActor in
                        self.exportProgressByID[id] = pct
                    }
                }
                await MainActor.run {
                    self.exportProgressByID.removeValue(forKey: id)
                    if let cur = self.items.firstIndex(where: { $0.id == id }) {
                        self.items[cur].exportedLocationName = folderName
                        self.savePersistedItems()
                    }
                    self.bannerMessage = "Exported \(title) to \(folderName)."
                }
            } catch {
                await MainActor.run {
                    self.exportProgressByID.removeValue(forKey: id)
                    self.bannerMessage = error.localizedDescription
                }
            }
        }
    }

    public func setTorrentFilePriority(id: UUID, fileIndex: Int, priority: Int) {
        guard let idx = items.firstIndex(where: { $0.id == id }),
              let hash = items[idx].torrentStats?.infoHash else { return }
        torrentManager.setFilePriority(priority, fileIndex: fileIndex, infoHash: hash)
        if let fIdx = items[idx].torrentStats?.files.firstIndex(where: { $0.id == fileIndex }) {
            items[idx].torrentStats?.files[fIdx].priority = priority
            savePersistedItems()
        }
    }

    public func delete(id: UUID, removeFiles: Bool = true) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        let item = items[idx]

        if let job = activeBoostJobs[id] {
            Task { await job.cancel() }
        }
        activeBoostTasks[id]?.cancel()
        activeBoostJobs.removeValue(forKey: id)
        activeBoostTasks.removeValue(forKey: id)

        if let hlsJob = activeHLSJobs[id] {
            Task { await hlsJob.cancel() }
        }
        activeHLSTasks[id]?.cancel()
        activeHLSJobs.removeValue(forKey: id)
        activeHLSTasks.removeValue(forKey: id)
        NotificationManager.shared.clearNotification(id: id)

        if item.kind == .torrent, let hash = item.torrentStats?.infoHash, !hash.isEmpty {
            torrentManager.remove(infoHash: hash, deleteFiles: removeFiles)
        }
        if removeFiles {
            if let rel = item.localRelativePath {
                try? FileManager.default.removeItem(at: StoragePaths.vaultURL(for: rel))
            }
            let part = StoragePaths.stagingDirectory.appendingPathComponent("\(id.uuidString).boltpart")
            let meta = StoragePaths.stagingDirectory.appendingPathComponent("\(id.uuidString).boltmeta")
            let hlsDir = StoragePaths.stagingDirectory.appendingPathComponent("hls_\(id.uuidString)", isDirectory: true)
            let hlsMp4 = StoragePaths.stagingDirectory.appendingPathComponent("\(id.uuidString).mp4")
            try? FileManager.default.removeItem(at: part)
            try? FileManager.default.removeItem(at: meta)
            try? FileManager.default.removeItem(at: hlsDir)
            try? FileManager.default.removeItem(at: hlsMp4)
            let torrentDir = StoragePaths.torrentsDirectory.appendingPathComponent(id.uuidString, isDirectory: true)
            try? FileManager.default.removeItem(at: torrentDir)
        }

        items.remove(at: idx)
        savePersistedItems()
        scheduleQueuedHTTPDownloads()
    }

    public func saveTorrentCheckpoints() {
        let hashes = items.compactMap { $0.kind == .torrent ? $0.torrentStats?.infoHash : nil }
        torrentManager.saveAllResumeData(hashes: hashes)
    }

    // MARK: - Files App Backup & Restore (Downloaded Files & Metadata)

    public func exportDownloadedDataBackup(toParentFolder folderURL: URL) async throws -> (taskCount: Int, fileCount: Int, totalBytes: Int64, folderName: String) {
        isBackupInProgress = true
        defer { isBackupInProgress = false }

        saveTorrentCheckpoints()
        savePersistedItems()

        let accessed = folderURL.startAccessingSecurityScopedResource()
        defer {
            if accessed { folderURL.stopAccessingSecurityScopedResource() }
        }

        let itemsSnapshot = items
        let vaultDir = StoragePaths.vaultDirectory
        let torrentsDir = StoragePaths.torrentsDirectory
        let resumeDir = StoragePaths.resumeDirectory

        let result = try await Task.detached(priority: .utility) { () -> (taskCount: Int, fileCount: Int, totalBytes: Int64, folderName: String) in
            let fm = FileManager.default
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd_HHmmss"
            let folderName = "BoltDownloadsBackup_\(formatter.string(from: Date()))"
            let backupRoot = folderURL.appendingPathComponent(folderName, isDirectory: true)
            try fm.createDirectory(at: backupRoot, withIntermediateDirectories: true)

            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted]
            let jsonData = try encoder.encode(itemsSnapshot)
            let manifestURL = backupRoot.appendingPathComponent("BoltDownloads.json")
            try jsonData.write(to: manifestURL, options: .atomic)

            var totalFiles = 0
            var totalBytes: Int64 = 0

            let pairs: [(URL, URL)] = [
                (vaultDir, backupRoot.appendingPathComponent("Vault", isDirectory: true)),
                (torrentsDir, backupRoot.appendingPathComponent("Torrents", isDirectory: true)),
                (resumeDir, backupRoot.appendingPathComponent("BoltResume", isDirectory: true))
            ]

            for (srcDir, dstDir) in pairs where fm.fileExists(atPath: srcDir.path) {
                let stats = try Self.copyDirectoryTree(from: srcDir, to: dstDir)
                totalFiles += stats.files
                totalBytes += stats.bytes
            }

            return (taskCount: itemsSnapshot.count, fileCount: totalFiles, totalBytes: totalBytes, folderName: folderName)
        }.value

        let sizeStr = ByteCountFormatter.string(fromByteCount: result.totalBytes, countStyle: .file)
        bannerMessage = "Exported \(result.taskCount) downloads (\(result.fileCount) files, \(sizeStr)) to \(result.folderName)."
        return result
    }

    public func restoreDownloadedDataBackup(fromFolder selectedFolderURL: URL) async throws -> (tasksAdded: Int, filesRestored: Int) {
        isBackupInProgress = true
        defer { isBackupInProgress = false }

        let accessed = selectedFolderURL.startAccessingSecurityScopedResource()
        defer {
            if accessed { selectedFolderURL.stopAccessingSecurityScopedResource() }
        }

        let existingIDs = Set(items.map(\.id))

        let restored = try await Task.detached(priority: .utility) { () -> (newItems: [DownloadItem], filesRestored: Int) in
            let fm = FileManager.default
            let backupRoot: URL
            let directManifest = selectedFolderURL.appendingPathComponent("BoltDownloads.json")
            if fm.fileExists(atPath: directManifest.path) {
                backupRoot = selectedFolderURL
            } else {
                let children = (try? fm.contentsOfDirectory(at: selectedFolderURL, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
                let candidate = children
                    .filter { url in
                        let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                        return isDir && fm.fileExists(atPath: url.appendingPathComponent("BoltDownloads.json").path)
                    }
                    .sorted { $0.lastPathComponent > $1.lastPathComponent }
                    .first
                guard let candidate else {
                    throw NSError(
                        domain: "BoltDownloadsBackup",
                        code: 1,
                        userInfo: [NSLocalizedDescriptionKey: "No BoltDownloads.json found. Select a BoltDownloadsBackup folder or its parent folder."]
                    )
                }
                backupRoot = candidate
            }

            let manifestURL = backupRoot.appendingPathComponent("BoltDownloads.json")
            let data = try Data(contentsOf: manifestURL)
            let decodedItems = try JSONDecoder().decode([DownloadItem].self, from: data)

            let backupVaultDir = backupRoot.appendingPathComponent("Vault", isDirectory: true)
            let backupTorrentsDir = backupRoot.appendingPathComponent("Torrents", isDirectory: true)
            let backupResumeDir = backupRoot.appendingPathComponent("BoltResume", isDirectory: true)

            let localVaultDir = StoragePaths.vaultDirectory
            let localTorrentsDir = StoragePaths.torrentsDirectory
            let localResumeDir = StoragePaths.resumeDirectory
            try? fm.createDirectory(at: localVaultDir, withIntermediateDirectories: true)
            try? fm.createDirectory(at: localTorrentsDir, withIntermediateDirectories: true)
            try? fm.createDirectory(at: localResumeDir, withIntermediateDirectories: true)

            var newItems: [DownloadItem] = []
            var filesRestored = 0

            for var item in decodedItems {
                let isDuplicateID = existingIDs.contains(item.id)

                if let rel = item.localRelativePath, !rel.isEmpty {
                    let srcFile = backupVaultDir.appendingPathComponent(rel)
                    if fm.fileExists(atPath: srcFile.path) {
                        let initialDst = StoragePaths.vaultURL(for: rel)
                        if fm.fileExists(atPath: initialDst.path) {
                            if !isDuplicateID {
                                let uniqueRel = StoragePaths.uniqueVaultRelativePath(for: (rel as NSString).lastPathComponent)
                                let uniqueDst = StoragePaths.vaultURL(for: uniqueRel)
                                try? fm.createDirectory(at: uniqueDst.deletingLastPathComponent(), withIntermediateDirectories: true)
                                try fm.copyItem(at: srcFile, to: uniqueDst)
                                item.localRelativePath = uniqueRel
                                filesRestored += 1
                            }
                        } else {
                            try? fm.createDirectory(at: initialDst.deletingLastPathComponent(), withIntermediateDirectories: true)
                            try fm.copyItem(at: srcFile, to: initialDst)
                            filesRestored += 1
                        }
                    }
                }

                if item.kind == .torrent {
                    let srcTorrentDir = backupTorrentsDir.appendingPathComponent(item.id.uuidString, isDirectory: true)
                    let dstTorrentDir = localTorrentsDir.appendingPathComponent(item.id.uuidString, isDirectory: true)
                    if fm.fileExists(atPath: srcTorrentDir.path) && !fm.fileExists(atPath: dstTorrentDir.path) {
                        let stats = try Self.copyDirectoryTree(from: srcTorrentDir, to: dstTorrentDir)
                        filesRestored += stats.files
                    }
                }

                if item.kind != .torrent && (item.state == .downloading || item.state == .verifying) {
                    if let rel = item.localRelativePath, fm.fileExists(atPath: StoragePaths.vaultURL(for: rel).path) {
                        item.state = .completed
                    } else {
                        item.state = .paused
                    }
                    item.wifiBytesPerSec = 0
                    item.cellularBytesPerSec = 0
                    item.activeWifiConnections = 0
                    item.activeCellularConnections = 0
                    item.activeRunStartedAt = nil
                }

                if !isDuplicateID {
                    newItems.append(item)
                }
            }

            if fm.fileExists(atPath: backupResumeDir.path) {
                let resumeFiles = (try? fm.contentsOfDirectory(at: backupResumeDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
                for src in resumeFiles {
                    let dst = localResumeDir.appendingPathComponent(src.lastPathComponent)
                    if !fm.fileExists(atPath: dst.path) {
                        try? fm.copyItem(at: src, to: dst)
                    }
                }
            }

            // Copy any remaining Vault files from backup if their target path doesn't already exist
            if fm.fileExists(atPath: backupVaultDir.path),
               let enumerator = fm.enumerator(at: backupVaultDir, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) {
                let basePrefix = backupVaultDir.standardizedFileURL.path
                while let next = enumerator.nextObject() as? URL {
                    let isRegular = (try? next.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) ?? false
                    guard isRegular else { continue }
                    let fullPath = next.standardizedFileURL.path
                    guard fullPath.hasPrefix(basePrefix) else { continue }
                    let rel = String(fullPath.dropFirst(basePrefix.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                    guard !rel.isEmpty else { continue }
                    let dst = localVaultDir.appendingPathComponent(rel)
                    if !fm.fileExists(atPath: dst.path) {
                        try? fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
                        if (try? fm.copyItem(at: next, to: dst)) != nil {
                            filesRestored += 1
                        }
                    }
                }
            }

            return (newItems: newItems, filesRestored: filesRestored)
        }.value

        if !restored.newItems.isEmpty {
            items.insert(contentsOf: restored.newItems, at: 0)
            savePersistedItems()
            restoreTorrents()
        }

        bannerMessage = "Restored \(restored.newItems.count) downloads & \(restored.filesRestored) files from backup."
        return (tasksAdded: restored.newItems.count, filesRestored: restored.filesRestored)
    }

    nonisolated private static func copyDirectoryTree(from sourceDir: URL, to destDir: URL) throws -> (files: Int, bytes: Int64) {
        let fm = FileManager.default
        if !fm.fileExists(atPath: destDir.path) {
            try fm.createDirectory(at: destDir, withIntermediateDirectories: true)
        }
        let entries = try fm.contentsOfDirectory(
            at: sourceDir,
            includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        )
        var fileCount = 0
        var totalBytes: Int64 = 0
        for src in entries {
            let name = src.lastPathComponent
            if name == ".DS_Store" { continue }
            let vals = try src.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .fileSizeKey])
            let dst = destDir.appendingPathComponent(name)
            if vals.isDirectory == true {
                let sub = try copyDirectoryTree(from: src, to: dst)
                fileCount += sub.files
                totalBytes += sub.bytes
            } else if vals.isRegularFile == true {
                if fm.fileExists(atPath: dst.path) {
                    try fm.removeItem(at: dst)
                }
                try fm.copyItem(at: src, to: dst)
                fileCount += 1
                totalBytes += Int64(vals.fileSize ?? 0)
            }
        }
        return (fileCount, totalBytes)
    }

    // MARK: - Torrent Polling Merge (Active + Pending Magnet Preview)

    private func applyTorrentStatuses(_ statuses: [BoltTorrentStatus]) {
        // 1. Update live magnet preview metadata if waiting
        if var preview = pendingTorrentPreview, preview.isMagnet {
            if let match = statuses.first(where: { $0.infoHash == preview.infoHash }) {
                preview.peersConnected = match.peers
                if match.hasMetadata && !match.files.isEmpty {
                    preview.isMetadataReady = true
                    if !match.name.isEmpty && match.name != match.infoHash {
                        preview.title = match.name
                    }
                    if preview.files.isEmpty {
                        preview.files = match.files.map { fi in
                            TorrentFileEntry(id: fi.index, path: fi.path, size: fi.size, downloaded: 0, priority: 4)
                        }
                        preview.totalBytes = match.files.reduce(Int64(0)) { $0 + $1.size }
                        // Immediately pause magnet once metadata arrives until user taps Download Now
                        torrentManager.pause(infoHash: preview.infoHash)
                    }
                }
                pendingTorrentPreview = preview
            }
        }

        // 2. Update active torrent items
        var didChange = false
        for st in statuses {
            guard let idx = items.firstIndex(where: { $0.torrentStats?.infoHash == st.infoHash }) else { continue }
            var item = items[idx]
            if !st.name.isEmpty && st.name != st.infoHash {
                item.title = st.name
            }
            item.totalBytes = st.totalBytes
            item.receivedBytes = st.downloadedBytes
            item.wifiBytesPerSec = st.downloadRate
            item.cellularBytesPerSec = 0
            item.supportsByteRanges = true

            if st.paused {
                if item.state == .downloading, let started = item.activeRunStartedAt {
                    item.accumulatedElapsedSeconds += max(0, Date().timeIntervalSince(started))
                    item.activeRunStartedAt = nil
                }
                item.state = .paused
            } else if st.finished {
                if item.state == .downloading, let started = item.activeRunStartedAt {
                    item.accumulatedElapsedSeconds += max(0, Date().timeIntervalSince(started))
                    item.activeRunStartedAt = nil
                }
                item.state = .completed
                if item.localRelativePath == nil {
                    let selectedFiles = st.files.filter { $0.priority > 0 }
                    if selectedFiles.count == 1, let firstFile = selectedFiles.first {
                        let torrentFolder = StoragePaths.torrentsDirectory.appendingPathComponent(item.id.uuidString)
                        let full = torrentFolder.appendingPathComponent(firstFile.path)
                        if FileManager.default.fileExists(atPath: full.path) {
                            let rel = StoragePaths.uniqueVaultRelativePath(for: full.lastPathComponent)
                            let dest = StoragePaths.vaultURL(for: rel)
                            try? FileManager.default.copyItem(at: full, to: dest)
                            item.localRelativePath = rel
                        }
                    }
                }
            } else {
                if item.state != .downloading {
                    item.activeRunStartedAt = Date()
                }
                item.state = .downloading
            }

            let mappedFiles = st.files.map { fi in
                TorrentFileEntry(id: fi.index, path: fi.path, size: fi.size, downloaded: fi.downloaded, priority: fi.priority)
            }
            item.torrentStats = TorrentLiveStats(
                infoHash: st.infoHash,
                peersConnected: st.peers,
                seedsConnected: st.seeds,
                uploadBytesPerSec: st.uploadRate,
                totalUploaded: st.totalUploaded,
                trackerStatus: "DHT + uTP + Trackers",
                stateString: st.stateText,
                isMetadataReady: st.hasMetadata,
                files: mappedFiles
            )
            item.updatedAt = Date()
            items[idx] = item
            didChange = true
        }
        if didChange {
            savePersistedItems()
        }
    }
}

private extension String {
    var nilIfBlank: String? {
        let t = trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }
}
