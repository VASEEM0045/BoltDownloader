import Foundation

public enum BoltConstants {
    public static let appGroupID = "group.com.vntm.bolt"
    public static let urlScheme = "bolt"
}

public enum DownloadKind: String, Codable {
    case httpBoost
    case hlsVideo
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
    public var isComplete: Bool { state == .completed || (totalLength > 0 && downloaded >= totalLength) }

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
    public var priority: Int // 0 = skip, 1 = low, 4 = normal, 7 = high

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
    public var referrerURL: String?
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
    public var eTag: String?
    public var lastModified: String?
    public var partsTargetCount: Int
    public var accumulatedElapsedSeconds: TimeInterval
    public var activeRunStartedAt: Date?

    public var chunks: [ChunkProgressRecord]
    public var torrentStats: TorrentLiveStats?
    public var resumeDataPath: String?
    public var hlsStatusText: String?
    public var conversionProgress: Double?
    public var cookieHeader: String?
    public var userAgent: String?

    public var combinedBytesPerSec: Double {
        wifiBytesPerSec + cellularBytesPerSec
    }

    public var progress: Double {
        if kind == .hlsVideo && state == .verifying, let cp = conversionProgress {
            return min(1.0, max(0.0, cp))
        }
        guard totalBytes > 0 else { return 0 }
        return min(1.0, Double(receivedBytes) / Double(totalBytes))
    }

    public func elapsedSeconds(at now: Date = Date()) -> TimeInterval {
        var total = accumulatedElapsedSeconds
        if state.isActive, let started = activeRunStartedAt {
            total += max(0, now.timeIntervalSince(started))
        }
        return total
    }

    public var estimatedRemainingSeconds: TimeInterval? {
        guard state == .downloading, totalBytes > receivedBytes, combinedBytesPerSec > 100 else {
            return nil
        }
        return Double(totalBytes - receivedBytes) / combinedBytesPerSec
    }

    public init(
        id: UUID = UUID(),
        title: String,
        sourceURL: String,
        referrerURL: String? = nil,
        kind: DownloadKind,
        state: DownloadState = .queued,
        boostEnabled: Bool = true,
        totalBytes: Int64 = 0,
        receivedBytes: Int64 = 0,
        supportsByteRanges: Bool = false,
        partsTargetCount: Int = 8,
        expectedSHA256: String? = nil,
        localRelativePath: String? = nil,
        cookieHeader: String? = nil,
        userAgent: String? = nil
    ) {
        self.id = id
        self.title = title
        self.sourceURL = sourceURL
        self.referrerURL = referrerURL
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
        self.supportsByteRanges = supportsByteRanges
        self.eTag = nil
        self.lastModified = nil
        self.partsTargetCount = partsTargetCount
        self.accumulatedElapsedSeconds = 0
        self.activeRunStartedAt = state == .downloading ? Date() : nil
        self.chunks = []
        self.torrentStats = kind == .torrent ? TorrentLiveStats() : nil
        self.resumeDataPath = nil
        self.cookieHeader = cookieHeader
        self.userAgent = userAgent
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, sourceURL, referrerURL, kind, state, boostEnabled
        case totalBytes, receivedBytes, wifiBytesPerSec, cellularBytesPerSec
        case activeWifiConnections, activeCellularConnections
        case expectedSHA256, sha256Status
        case localRelativePath, exportedLocationName, errorMessage, createdAt, updatedAt
        case supportsByteRanges, eTag, lastModified, partsTargetCount
        case accumulatedElapsedSeconds, activeRunStartedAt
        case chunks, torrentStats, resumeDataPath, hlsStatusText, conversionProgress, cookieHeader, userAgent
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        sourceURL = try c.decode(String.self, forKey: .sourceURL)
        referrerURL = try c.decodeIfPresent(String.self, forKey: .referrerURL)
        kind = try c.decode(DownloadKind.self, forKey: .kind)
        state = try c.decode(DownloadState.self, forKey: .state)
        boostEnabled = try c.decode(Bool.self, forKey: .boostEnabled)
        totalBytes = try c.decodeIfPresent(Int64.self, forKey: .totalBytes) ?? 0
        receivedBytes = try c.decodeIfPresent(Int64.self, forKey: .receivedBytes) ?? 0
        wifiBytesPerSec = try c.decodeIfPresent(Double.self, forKey: .wifiBytesPerSec) ?? 0
        cellularBytesPerSec = try c.decodeIfPresent(Double.self, forKey: .cellularBytesPerSec) ?? 0
        activeWifiConnections = try c.decodeIfPresent(Int.self, forKey: .activeWifiConnections) ?? 0
        activeCellularConnections = try c.decodeIfPresent(Int.self, forKey: .activeCellularConnections) ?? 0
        expectedSHA256 = try c.decodeIfPresent(String.self, forKey: .expectedSHA256)
        sha256Status = try c.decodeIfPresent(SHA256Status.self, forKey: .sha256Status) ?? .none
        localRelativePath = try c.decodeIfPresent(String.self, forKey: .localRelativePath)
        exportedLocationName = try c.decodeIfPresent(String.self, forKey: .exportedLocationName)
        errorMessage = try c.decodeIfPresent(String.self, forKey: .errorMessage)
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
        supportsByteRanges = try c.decodeIfPresent(Bool.self, forKey: .supportsByteRanges) ?? false
        eTag = try c.decodeIfPresent(String.self, forKey: .eTag)
        lastModified = try c.decodeIfPresent(String.self, forKey: .lastModified)
        partsTargetCount = try c.decodeIfPresent(Int.self, forKey: .partsTargetCount) ?? 8
        accumulatedElapsedSeconds = try c.decodeIfPresent(TimeInterval.self, forKey: .accumulatedElapsedSeconds) ?? 0
        activeRunStartedAt = try c.decodeIfPresent(Date.self, forKey: .activeRunStartedAt)
        chunks = try c.decodeIfPresent([ChunkProgressRecord].self, forKey: .chunks) ?? []
        torrentStats = try c.decodeIfPresent(TorrentLiveStats.self, forKey: .torrentStats)
        resumeDataPath = try c.decodeIfPresent(String.self, forKey: .resumeDataPath)
        hlsStatusText = try c.decodeIfPresent(String.self, forKey: .hlsStatusText)
        conversionProgress = try c.decodeIfPresent(Double.self, forKey: .conversionProgress)
        cookieHeader = try c.decodeIfPresent(String.self, forKey: .cookieHeader)
        userAgent = try c.decodeIfPresent(String.self, forKey: .userAgent)
    }
}

public struct DeviceStorageInfo: Sendable {
    public let availableBytes: Int64
    public let totalBytes: Int64

    public var usedFraction: Double {
        guard totalBytes > 0 else { return 0 }
        let used = max(0, totalBytes - availableBytes)
        return min(1.0, Double(used) / Double(totalBytes))
    }

    public var availableFormatted: String {
        ByteCountFormatter.string(fromByteCount: availableBytes, countStyle: .file)
    }

    public var totalFormatted: String {
        ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
    }

    public static func current() -> DeviceStorageInfo {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        let vals = try? home.resourceValues(forKeys: [
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey,
            .volumeTotalCapacityKey
        ])
        let avail = vals?.volumeAvailableCapacityForImportantUsage
            ?? Int64(vals?.volumeAvailableCapacity ?? 0)
        let total = Int64(vals?.volumeTotalCapacity ?? 0)
        return DeviceStorageInfo(availableBytes: max(0, avail), totalBytes: max(avail, total))
    }
}
