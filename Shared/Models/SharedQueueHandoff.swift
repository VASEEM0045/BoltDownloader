import Foundation

public struct SharedHandoffItem: Codable, Identifiable {
    public let id: UUID
    public let urlOrMagnet: String
    public let torrentRelativePath: String?
    public let suggestedTitle: String?
    public let useBoost: Bool
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        urlOrMagnet: String,
        torrentRelativePath: String? = nil,
        suggestedTitle: String? = nil,
        useBoost: Bool = true
    ) {
        self.id = id
        self.urlOrMagnet = urlOrMagnet
        self.torrentRelativePath = torrentRelativePath
        self.suggestedTitle = suggestedTitle
        self.useBoost = useBoost
        self.createdAt = Date()
    }
}

public enum SharedQueueHandoff {
    private static var containerURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: BoltConstants.appGroupID)
    }

    private static var queueFileURL: URL? {
        containerURL?.appendingPathComponent("PendingHandoffs.json")
    }

    public static var sharedTorrentsDirectory: URL? {
        guard let base = containerURL?.appendingPathComponent("SharedTorrents", isDirectory: true) else {
            return nil
        }
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    public static func enqueue(_ item: SharedHandoffItem) {
        guard let fileURL = queueFileURL else { return }
        var items = readAll()
        items.append(item)
        if let data = try? JSONEncoder().encode(items) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    public static func dequeueAll() -> [SharedHandoffItem] {
        guard let fileURL = queueFileURL else { return [] }
        let items = readAll()
        if !items.isEmpty {
            try? Data("[]".utf8).write(to: fileURL, options: .atomic)
        }
        return items
    }

    private static func readAll() -> [SharedHandoffItem] {
        guard let fileURL = queueFileURL,
              let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([SharedHandoffItem].self, from: data) else {
            return []
        }
        return decoded
    }
}
