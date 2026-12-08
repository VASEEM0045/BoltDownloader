import Foundation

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
        startPolling()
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

    public func addMagnet(_ magnet: String, id: UUID) throws -> String {
        var errText: NSString?
        guard let hash = bridge.addMagnetURI(magnet, saveSubpath: id.uuidString, errorText: &errText) else {
            throw NSError(
                domain: "BoltTorrent",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: (errText as String?) ?? "Invalid magnet URI"]
            )
        }
        return hash
    }

    public func addTorrentFile(at url: URL, id: UUID) throws -> String {
        var errText: NSString?
        guard let hash = bridge.addTorrentFile(atPath: url.path, saveSubpath: id.uuidString, errorText: &errText) else {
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
        bridge.setFilePriority(priority, atIndex: fileIndex, forHash: infoHash)
    }

    public func saveAllResumeData(hashes: [String]) {
        for hash in hashes where !hash.isEmpty {
            bridge.requestSaveResumeData(forHash: hash)
        }
    }
}
