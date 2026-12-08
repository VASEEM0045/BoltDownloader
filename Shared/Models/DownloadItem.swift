import Foundation

public enum BoltConstants {
    public static let appGroupID = "group.com.vntm.bolt"
    public static let urlScheme = "bolt"
}

public enum DownloadKind: String, Codable {
    case httpBoost
    case torrent
}

public enum DownloadState: String, Codable {
    case queued
    case downloading
    case paused
    case verifying
    case completed
    case failed

    public var isActive: Bool {
        self == .downloading || self == .verifying
    }
}

public enum ChunkLaneState: Int, Codable {
    case pending = 0
    case wifiActive = 1
    case cellularActive = 2
    case completed = 3
    case failed = 4
}

public enum SHA256Status: Equatable, Codable {
    case none
    case pending
    case verified(String)
    case mismatch(expected: String, actual: String)
    case computedOnly(String)

    public var displayBadge: String? {
        switch self {
        case .none: return nil
        case .pending: return "SHA-256 Pending"
        case .verified: return "SHA-256 Verified"
        case .mismatch: return "SHA-256 Mismatch"
        case .computedOnly: return "SHA-256 Computed"
        }
    }
}

public struct ChunkProgressRecord: Codable, Identifiable, Equatable {
    public let id: Int
    public let start: Int64
    public let end: Int64
    public var downloaded: Int64
    public var state: ChunkLaneState

    public var totalLength: Int64 { max(0, end - start + 1) }
    public var isComplete: Bool { state == .completed || downloaded >= totalLength }

    public init(id: Int, start: Int64, end: Int64, downloaded: Int64 = 0, state: ChunkLaneState = .pending) {
        self.id = id
        self.start = start
        self.end = end
        self.downloaded = downloaded
        self.state = state
    }
}

public struct TorrentFileEntry: Codable, Identifiable, Equatable {
    public let id: Int
    public let path: String
    public let size: Int64
    public var downloaded: Int64
    public var priority: Int // 0 = skip, 1 = normal, 4 = high, 7 = top

    public var progress: Double {
        guard size > 0 else { return 0 }
        return min(1.0, Double(downloaded) / Double(size))
    }

    public init(id: Int, path: String, size: Int64, downloaded: Int64 = 0, priority: Int = 4) {
        self.id = id
        self.path = path
        self.size = size
        self.downloaded = downloaded
        self.priority = priority
    }
}

public struct TorrentLiveStats: Codable, Equatable {
    public var infoHash: String
    public var peersConnected: Int
    public var seedsConnected: Int
    public var uploadBytesPerSec: Double
    public var totalUploaded: Int64
    public var trackerStatus: String
    public var stateString: String
    public var isMetadataReady: Bool
    public var files: [TorrentFileEntry]

    public init(
        infoHash: String = "",
        peersConnected: Int = 0,
        seedsConnected: Int = 0,
        uploadBytesPerSec: Double = 0,
        totalUploaded: Int64 = 0,
        trackerStatus: String = "DHT / Trackers",
        stateString: String = "Checking",
        isMetadataReady: Bool = false,
        files: [TorrentFileEntry] = []
    ) {
        self.infoHash = infoHash
        self.peersConnected = peersConnected
        self.seedsConnected = seedsConnected
        self.uploadBytesPerSec = uploadBytesPerSec
        self.totalUploaded = totalUploaded
        self.trackerStatus = trackerStatus
        self.stateString = stateString
        self.isMetadataReady = isMetadataReady
        self.files = files
    }
}

public struct DownloadItem: Identifiable, Codable, Equatable {
    public let id: UUID
    public var title: String
    public var sourceURL: String
    public var kind: DownloadKind
    public var state: DownloadState
    public var boostEnabled: Bool

    public var totalBytes: Int64
    public var receivedBytes: Int64
    public var wifiBytesPerSec: Double
    public var cellularBytesPerSec: Double
    public var activeWifiConnections: Int
    public var activeCellularConnections: Int

    public var expectedSHA256: String?
    public var sha256Status: SHA256Status

    public var localRelativePath: String?
    public var exportedLocationName: String?
    public var errorMessage: String?
    public var createdAt: Date
    public var updatedAt: Date

    public var supportsByteRanges: Bool
    public var chunks: [ChunkProgressRecord]
    public var torrentStats: TorrentLiveStats?
    public var resumeDataPath: String?

    public var combinedBytesPerSec: Double {
        wifiBytesPerSec + cellularBytesPerSec
    }

    public var progress: Double {
        guard totalBytes > 0 else { return 0 }
        return min(1.0, Double(receivedBytes) / Double(totalBytes))
    }

    public init(
        id: UUID = UUID(),
        title: String,
        sourceURL: String,
        kind: DownloadKind,
        state: DownloadState = .queued,
        boostEnabled: Bool = true,
        totalBytes: Int64 = 0,
        receivedBytes: Int64 = 0,
        expectedSHA256: String? = nil,
        localRelativePath: String? = nil
    ) {
        self.id = id
        self.title = title
        self.sourceURL = sourceURL
        self.kind = kind
        self.state = state
        self.boostEnabled = boostEnabled
        self.totalBytes = totalBytes
        self.receivedBytes = receivedBytes
        self.wifiBytesPerSec = 0
        self.cellularBytesPerSec = 0
        self.activeWifiConnections = 0
        self.activeCellularConnections = 0
        self.expectedSHA256 = expectedSHA256
        self.sha256Status = expectedSHA256 == nil ? .none : .pending
        self.localRelativePath = localRelativePath
        self.exportedLocationName = nil
        self.errorMessage = nil
        self.createdAt = Date()
        self.updatedAt = Date()
        self.supportsByteRanges = false
        self.chunks = []
        self.torrentStats = kind == .torrent ? TorrentLiveStats() : nil
        self.resumeDataPath = nil
    }
}
