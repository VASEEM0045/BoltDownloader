import Foundation

public struct PendingTorrentPreview: Identifiable {
    public let id: UUID
    public let isMagnet: Bool
    public let sourceString: String
    public let copiedTorrentURL: URL?
    public var infoHash: String
    public var title: String
    public var totalBytes: Int64
    public var isMetadataReady: Bool
    public var peersConnected: Int
    public var files: [TorrentFileEntry]
}

@MainActor
public final class TorrentManager: ObservableObject {
    private let bridge: BoltTorrentBridge
    private var pollTimer: Timer?
    public var onStatusesUpdated: (([BoltTorrentStatus]) -> Void)?

    public init() {
        self.bridge = BoltTorrentBridge(
            saveDirectory: StoragePaths.torrentsDirectory.path,
            resumeDirectory: StoragePaths.resumeDirectory.path
        )
        bridge.setDisableSeedingPermanently(AppSettings.shared.disableTorrentSeedingPermanently)
        startPolling()
    }

    public func setDisableSeedingPermanently(_ disabled: Bool) {
        bridge.setDisableSeedingPermanently(disabled)
    }

    deinit {
        pollTimer?.invalidate()
        bridge.shutdown()
    }

    private func startPolling() {
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.tick()
            }
        }
    }

    private func tick() {
        bridge.pollAlerts { hash, resumeData in
            let fileURL = StoragePaths.resumeDirectory.appendingPathComponent("\(hash).fastresume")
            try? resumeData.write(to: fileURL, options: .atomic)
        }
        let statuses = bridge.allStatuses()
        onStatusesUpdated?(statuses)
    }

    public func inspectTorrentFile(at url: URL) throws -> BoltTorrentPreview {
        var errText: NSString?
        guard let preview = bridge.inspectTorrentFile(atPath: url.path, errorText: &errText) else {
            throw NSError(
                domain: "BoltTorrent",
                code: 3,
                userInfo: [NSLocalizedDescriptionKey: (errText as String?) ?? "Could not inspect .torrent file"]
            )
        }
        return preview
    }

    public func startMagnetMetadataPreview(_ magnet: String, id: UUID) throws -> String {
        var errText: NSString?
        guard let hash = bridge.addMagnet(forMetadataPreview: magnet, saveSubpath: id.uuidString, errorText: &errText) else {
            throw NSError(
                domain: "BoltTorrent",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: (errText as String?) ?? "Invalid magnet URI"]
            )
        }
        return hash
    }

    public func confirmMagnetPreview(infoHash: String, selectedIndices: [Int]) {
        let nums = selectedIndices.map { NSNumber(value: $0) }
        bridge.applySelectedFileIndices(nums, forHash: infoHash)
    }

    public func addTorrentFile(at url: URL, id: UUID, selectedIndices: [Int]?) throws -> String {
        var errText: NSString?
        let nums = selectedIndices?.map { NSNumber(value: $0) }
        guard let hash = bridge.addTorrentFile(atPath: url.path, saveSubpath: id.uuidString, selectedIndices: nums, errorText: &errText) else {
            throw NSError(
                domain: "BoltTorrent",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: (errText as String?) ?? "Invalid .torrent file"]
            )
        }
        return hash
    }

    public func restoreSavedTorrent(infoHash: String, id: UUID) {
        let resumeURL = StoragePaths.resumeDirectory.appendingPathComponent("\(infoHash).fastresume")
        guard let data = try? Data(contentsOf: resumeURL) else { return }
        var errText: NSString?
        _ = bridge.restore(withResumeData: data, saveSubpath: id.uuidString, errorText: &errText)
    }

    public func pause(infoHash: String) {
        bridge.pauseTorrent(withHash: infoHash)
    }

    public func resume(infoHash: String) {
        bridge.resumeTorrent(withHash: infoHash)
    }

    public func remove(infoHash: String, deleteFiles: Bool) {
        bridge.removeTorrent(withHash: infoHash, deleteFiles: deleteFiles)
        let resumeURL = StoragePaths.resumeDirectory.appendingPathComponent("\(infoHash).fastresume")
        try? FileManager.default.removeItem(at: resumeURL)
    }

    public func setFilePriority(_ priority: Int, fileIndex: Int, infoHash: String) {
        bridge.setFilePriority(priority, at: fileIndex, forHash: infoHash)
    }

    public func saveAllResumeData(hashes: [String]) {
        for hash in hashes where !hash.isEmpty {
            bridge.requestSaveResumeData(forHash: hash)
        }
    }
}
