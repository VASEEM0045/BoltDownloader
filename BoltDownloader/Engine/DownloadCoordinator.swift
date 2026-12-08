import Foundation
import SwiftUI

@MainActor
public final class DownloadCoordinator: ObservableObject {
    public static let shared = DownloadCoordinator()

    @Published public private(set) var items: [DownloadItem] = []
    @Published public var exportProgressByID: [UUID: Double] = [:]
    @Published public var bannerMessage: String?

    private let torrentManager = TorrentManager()
    private var activeBoostJobs: [UUID: DualBoostJob] = [:]
    private var activeBoostTasks: [UUID: Task<Void, Never>] = [:]
    private let persistenceURL: URL

    private init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: appSupport, withIntermediateDirectories: true)
        self.persistenceURL = appSupport.appendingPathComponent("BoltDownloads.json")
        loadPersistedItems()

        torrentManager.onStatusesUpdated = { [weak self] statuses in
            self?.applyTorrentStatuses(statuses)
        }

        restoreTorrents()
        consumeSharedHandoffs()
    }

    // MARK: - Persistence

    private func loadPersistedItems() {
        guard let data = try? Data(contentsOf: persistenceURL),
              let decoded = try? JSONDecoder().decode([DownloadItem].self, from: data) else {
            return
        }
        self.items = decoded.map { item in
            var copy = item
            if copy.kind == .httpBoost && (copy.state == .downloading || copy.state == .verifying) {
                copy.state = .paused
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
    }

    private func restoreTorrents() {
        for item in items where item.kind == .torrent {
            if let hash = item.torrentStats?.infoHash, !hash.isEmpty {
                torrentManager.restoreSavedTorrent(infoHash: hash, id: item.id)
            } else if item.sourceURL.lowercased().hasPrefix("magnet:") {
                _ = try? torrentManager.addMagnet(item.sourceURL, id: item.id)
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
                    addTorrentFile(url: fileURL)
                    try? FileManager.default.removeItem(at: fileURL)
                    continue
                }
            }
            addInput(entry.urlOrMagnet, expectedSHA256: nil, boostEnabled: entry.useBoost)
        }
    }

    public func handleIncomingURL(_ url: URL) {
        if url.scheme?.lowercased() == "magnet" {
            addInput(url.absoluteString, expectedSHA256: nil, boostEnabled: AppSettings.shared.dualBoostByDefault)
            return
        }
        if url.isFileURL && url.pathExtension.lowercased() == "torrent" {
            addTorrentFile(url: url)
            return
        }
        if url.scheme?.lowercased() == BoltConstants.urlScheme {
            if let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
               let target = comps.queryItems?.first(where: { $0.name == "url" })?.value {
                addInput(target, expectedSHA256: nil, boostEnabled: AppSettings.shared.dualBoostByDefault)
            } else {
                consumeSharedHandoffs()
            }
        }
    }

    // MARK: - Adding Downloads

    public func addInput(_ rawInput: String, expectedSHA256: String?, boostEnabled: Bool) {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        if trimmed.lowercased().hasPrefix("magnet:") {
            addMagnet(trimmed)
            return
        }

        guard let url = URL(string: trimmed), url.scheme != nil else {
            bannerMessage = "Enter a valid HTTP/HTTPS URL or magnet link."
            return
        }

        let title = StoragePaths.sanitizedFilename(url.lastPathComponent, fallback: url.host ?? "download.bin")
        let normalizedSHA = SHA256Verifier.normalize(expectedSHA256)
        let item = DownloadItem(
            title: title,
            sourceURL: trimmed,
            kind: .httpBoost,
            state: .queued,
            boostEnabled: boostEnabled,
            expectedSHA256: normalizedSHA
        )
        items.insert(item, at: 0)
        savePersistedItems()
        scheduleQueuedHTTPDownloads()
    }

    public func addMagnet(_ magnetURI: String) {
        var item = DownloadItem(
            title: extractDisplayName(fromMagnet: magnetURI) ?? "Magnet Transfer",
            sourceURL: magnetURI,
            kind: .torrent,
            state: .downloading,
            boostEnabled: false
        )
        do {
            let hash = try torrentManager.addMagnet(magnetURI, id: item.id)
            item.torrentStats = TorrentLiveStats(infoHash: hash, stateString: "Fetching Metadata")
            items.insert(item, at: 0)
            savePersistedItems()
        } catch {
            item.state = .failed
            item.errorMessage = error.localizedDescription
            items.insert(item, at: 0)
            savePersistedItems()
        }
    }

    public func addTorrentFile(url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }

        var item = DownloadItem(
            title: url.deletingPathExtension().lastPathComponent,
            sourceURL: url.lastPathComponent,
            kind: .torrent,
            state: .downloading,
            boostEnabled: false
        )
        do {
            let copied = StoragePaths.torrentsDirectory.appendingPathComponent("\(item.id.uuidString).torrent")
            if FileManager.default.fileExists(atPath: copied.path) {
                try FileManager.default.removeItem(at: copied)
            }
            try FileManager.default.copyItem(at: url, to: copied)
            let hash = try torrentManager.addTorrentFile(at: copied, id: item.id)
            item.torrentStats = TorrentLiveStats(infoHash: hash, stateString: "Checking")
            items.insert(item, at: 0)
            savePersistedItems()
        } catch {
            item.state = .failed
            item.errorMessage = error.localizedDescription
            items.insert(item, at: 0)
            savePersistedItems()
        }
    }

    private func extractDisplayName(fromMagnet magnet: String) -> String? {
        guard let comps = URLComponents(string: magnet),
              let dn = comps.queryItems?.first(where: { $0.name == "dn" })?.value,
              !dn.isEmpty else { return nil }
        return dn.removingPercentEncoding ?? dn
    }

    // MARK: - HTTP Boost Scheduling & Control

    private func scheduleQueuedHTTPDownloads() {
        let maxConcurrent = AppSettings.shared.maxConcurrentDownloads
        let activeCount = items.filter { $0.kind == .httpBoost && $0.state == .downloading }.count
        var slotsAvailable = max(0, maxConcurrent - activeCount)

        for index in items.indices.reversed() where slotsAvailable > 0 {
            if items[index].kind == .httpBoost && items[index].state == .queued {
                startHTTPDownload(at: index)
                slotsAvailable -= 1
            }
        }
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
        items[index].updatedAt = Date()
        savePersistedItems()

        let settings = AppSettings.shared
        let job = DualBoostJob(
            id: item.id,
            url: url,
            suggestedTitle: item.title,
            boostEnabled: item.boostEnabled,
            wifiMaxStreams: settings.wifiParallelStreams,
            cellularMaxStreams: settings.cellularParallelStreams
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
        items[idx].title = snap.suggestedTitle
        items[idx].totalBytes = snap.totalBytes
        items[idx].receivedBytes = snap.receivedBytes
        items[idx].wifiBytesPerSec = snap.wifiBytesPerSec
        items[idx].cellularBytesPerSec = snap.cellularBytesPerSec
        items[idx].activeWifiConnections = snap.activeWifiConnections
        items[idx].activeCellularConnections = snap.activeCellularConnections
        items[idx].supportsByteRanges = snap.supportsByteRanges
        items[idx].chunks = snap.chunks
        items[idx].updatedAt = Date()
    }

    private func finishHTTPDownload(id: UUID, stagedURL: URL, filename: String, totalBytes: Int64) async {
        activeBoostJobs.removeValue(forKey: id)
        activeBoostTasks.removeValue(forKey: id)

        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        let relPath = StoragePaths.uniqueVaultRelativePath(for: filename)
        let destURL = StoragePaths.vaultURL(for: relPath)

        do {
            if FileManager.default.fileExists(atPath: destURL.path) {
                try FileManager.default.removeItem(at: destURL)
            }
            try FileManager.default.moveItem(at: stagedURL, to: destURL)

            items[idx].title = filename
            items[idx].localRelativePath = relPath
            items[idx].totalBytes = max(totalBytes, items[idx].receivedBytes)
            items[idx].receivedBytes = items[idx].totalBytes
            items[idx].wifiBytesPerSec = 0
            items[idx].cellularBytesPerSec = 0
            items[idx].activeWifiConnections = 0
            items[idx].activeCellularConnections = 0
            items[idx].state = .verifying
            savePersistedItems()

            if AppSettings.shared.autoVerifySHA256 || items[idx].expectedSHA256 != nil {
                let actual = try await SHA256Verifier.computeSHA256(for: destURL)
                if let expected = items[idx].expectedSHA256 {
                    if expected == actual {
                        items[idx].sha256Status = .verified(actual)
                    } else {
                        items[idx].sha256Status = .mismatch(expected: expected, actual: actual)
                    }
                } else {
                    items[idx].sha256Status = .computedOnly(actual)
                }
            }

            items[idx].state = .completed
            items[idx].updatedAt = Date()
            savePersistedItems()
            scheduleQueuedHTTPDownloads()
        } catch {
            markFailed(id: id, message: error.localizedDescription)
        }
    }

    private func markPaused(id: UUID) {
        activeBoostJobs.removeValue(forKey: id)
        activeBoostTasks.removeValue(forKey: id)
        if let idx = items.firstIndex(where: { $0.id == id }) {
            items[idx].state = .paused
            items[idx].wifiBytesPerSec = 0
            items[idx].cellularBytesPerSec = 0
            items[idx].activeWifiConnections = 0
            items[idx].activeCellularConnections = 0
            items[idx].updatedAt = Date()
            savePersistedItems()
        }
        scheduleQueuedHTTPDownloads()
    }

    private func markFailed(id: UUID, message: String) {
        activeBoostJobs.removeValue(forKey: id)
        activeBoostTasks.removeValue(forKey: id)
        if let idx = items.firstIndex(where: { $0.id == id }) {
            items[idx].state = .failed
            items[idx].errorMessage = message
            items[idx].wifiBytesPerSec = 0
            items[idx].cellularBytesPerSec = 0
            items[idx].activeWifiConnections = 0
            items[idx].activeCellularConnections = 0
            items[idx].updatedAt = Date()
            savePersistedItems()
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
                items[idx].state = .paused
                savePersistedItems()
            }
        } else if let hash = items[idx].torrentStats?.infoHash {
            torrentManager.pause(infoHash: hash)
            items[idx].state = .paused
            items[idx].wifiBytesPerSec = 0
            savePersistedItems()
        }
    }

    public func resume(id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        if items[idx].kind == .httpBoost {
            items[idx].state = .queued
            items[idx].errorMessage = nil
            savePersistedItems()
            scheduleQueuedHTTPDownloads()
        } else if let hash = items[idx].torrentStats?.infoHash {
            torrentManager.resume(infoHash: hash)
            items[idx].state = .downloading
            savePersistedItems()
        }
    }

    public func updateExpiredLink(id: UUID, newURL: String) {
        let trimmed = newURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard URL(string: trimmed) != nil,
              let idx = items.firstIndex(where: { $0.id == id }),
              items[idx].kind == .httpBoost else { return }
        items[idx].sourceURL = trimmed
        items[idx].errorMessage = nil
        items[idx].state = .queued
        savePersistedItems()
        scheduleQueuedHTTPDownloads()
    }

    public func verifySHA256(id: UUID, expectedHex: String?) {
        guard let idx = items.firstIndex(where: { $0.id == id }),
              let rel = items[idx].localRelativePath else { return }
        let fileURL = StoragePaths.vaultURL(for: rel)
        let normalizedExpected = SHA256Verifier.normalize(expectedHex) ?? items[idx].expectedSHA256
        items[idx].expectedSHA256 = normalizedExpected
        items[idx].sha256Status = .pending
        savePersistedItems()

        Task {
            do {
                let actual = try await SHA256Verifier.computeSHA256(for: fileURL)
                await MainActor.run {
                    guard let curIdx = self.items.firstIndex(where: { $0.id == id }) else { return }
                    if let expected = normalizedExpected {
                        self.items[curIdx].sha256Status = (expected == actual)
                            ? .verified(actual)
                            : .mismatch(expected: expected, actual: actual)
                    } else {
                        self.items[curIdx].sha256Status = .computedOnly(actual)
                    }
                    self.savePersistedItems()
                }
            } catch {
                await MainActor.run {
                    self.bannerMessage = "SHA-256 verification failed: \(error.localizedDescription)"
                }
            }
        }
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

        if item.kind == .torrent, let hash = item.torrentStats?.infoHash, !hash.isEmpty {
            torrentManager.remove(infoHash: hash, deleteFiles: removeFiles)
        }
        if removeFiles {
            if let rel = item.localRelativePath {
                try? FileManager.default.removeItem(at: StoragePaths.vaultURL(for: rel))
            }
            let part = StoragePaths.stagingDirectory.appendingPathComponent("\(id.uuidString).boltpart")
            let meta = StoragePaths.stagingDirectory.appendingPathComponent("\(id.uuidString).boltmeta")
            try? FileManager.default.removeItem(at: part)
            try? FileManager.default.removeItem(at: meta)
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

    // MARK: - Torrent Polling Merge

    private func applyTorrentStatuses(_ statuses: [BoltTorrentStatus]) {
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

            if st.paused {
                item.state = .paused
            } else if st.finished {
                item.state = .completed
                if item.localRelativePath == nil, st.files.count == 1, let firstFile = st.files.first {
                    let torrentFolder = StoragePaths.torrentsDirectory.appendingPathComponent(item.id.uuidString)
                    let full = torrentFolder.appendingPathComponent(firstFile.path)
                    if FileManager.default.fileExists(atPath: full.path) {
                        let rel = StoragePaths.uniqueVaultRelativePath(for: full.lastPathComponent)
                        let dest = StoragePaths.vaultURL(for: rel)
                        try? FileManager.default.copyItem(at: full, to: dest)
                        item.localRelativePath = rel
                    }
                }
            } else {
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
