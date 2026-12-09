import Foundation

public enum SpeedUnit: String, CaseIterable, Codable, Identifiable {
    case megabytesPerSec = "MB/s"
    case megabitsPerSec = "Mbps"

    public var id: String { rawValue }

    public func format(bytesPerSec: Double) -> String {
        switch self {
        case .megabytesPerSec:
            let mb = bytesPerSec / 1_000_000.0
            if mb >= 10 {
                return String(format: "%.1f MB/s", mb)
            } else if mb >= 0.1 {
                return String(format: "%.2f MB/s", mb)
            } else {
                let kb = bytesPerSec / 1_000.0
                return String(format: "%.0f KB/s", kb)
            }
        case .megabitsPerSec:
            let mbps = (bytesPerSec * 8.0) / 1_000_000.0
            if mbps >= 10 {
                return String(format: "%.1f Mbps", mbps)
            } else if mbps >= 0.1 {
                return String(format: "%.2f Mbps", mbps)
            } else {
                let kbps = (bytesPerSec * 8.0) / 1_000.0
                return String(format: "%.0f Kbps", kbps)
            }
        }
    }
}

@MainActor
public final class AppSettings: ObservableObject {
    public static let shared = AppSettings()

    private let defaults: UserDefaults

    @Published public var maxConcurrentDownloads: Int {
        didSet {
            let clamped = min(5, max(1, maxConcurrentDownloads))
            if clamped != maxConcurrentDownloads { maxConcurrentDownloads = clamped }
            defaults.set(clamped, forKey: Keys.maxConcurrent)
        }
    }

    @Published public var downloadPartsCount: Int {
        didSet {
            let clamped = min(32, max(1, downloadPartsCount))
            if clamped != downloadPartsCount { downloadPartsCount = clamped }
            defaults.set(clamped, forKey: Keys.partsCount)
        }
    }

    @Published public var speedUnit: SpeedUnit {
        didSet { defaults.set(speedUnit.rawValue, forKey: Keys.speedUnit) }
    }

    @Published public var dualBoostByDefault: Bool {
        didSet { defaults.set(dualBoostByDefault, forKey: Keys.dualBoost) }
    }

    @Published public var adGuardEnabled: Bool {
        didSet { defaults.set(adGuardEnabled, forKey: Keys.adGuard) }
    }

    @Published public var autoVerifySHA256: Bool {
        didSet { defaults.set(autoVerifySHA256, forKey: Keys.autoSHA) }
    }

    @Published public var wifiParallelStreams: Int {
        didSet {
            let clamped = min(8, max(1, wifiParallelStreams))
            if clamped != wifiParallelStreams { wifiParallelStreams = clamped }
            defaults.set(clamped, forKey: Keys.wifiStreams)
        }
    }

    @Published public var cellularParallelStreams: Int {
        didSet {
            let clamped = min(4, max(1, cellularParallelStreams))
            if clamped != cellularParallelStreams { cellularParallelStreams = clamped }
            defaults.set(clamped, forKey: Keys.cellStreams)
        }
    }

    @Published public var usbExportBookmark: Data? {
        didSet { defaults.set(usbExportBookmark, forKey: Keys.usbBookmark) }
    }

    @Published public var usbExportFolderName: String? {
        didSet { defaults.set(usbExportFolderName, forKey: Keys.usbFolderName) }
    }

    private enum Keys {
        static let maxConcurrent = "bolt.maxConcurrent"
        static let partsCount = "bolt.downloadPartsCount"
        static let speedUnit = "bolt.speedUnit"
        static let dualBoost = "bolt.dualBoost"
        static let adGuard = "bolt.adGuard"
        static let autoSHA = "bolt.autoSHA"
        static let wifiStreams = "bolt.wifiStreams"
        static let cellStreams = "bolt.cellStreams"
        static let usbBookmark = "bolt.usbBookmark"
        static let usbFolderName = "bolt.usbFolderName"
    }

    private init() {
        let suite = UserDefaults(suiteName: BoltConstants.appGroupID) ?? .standard
        self.defaults = suite

        let storedConcurrent = suite.integer(forKey: Keys.maxConcurrent)
        self.maxConcurrentDownloads = storedConcurrent == 0 ? 3 : min(5, max(1, storedConcurrent))

        let storedParts = suite.integer(forKey: Keys.partsCount)
        self.downloadPartsCount = storedParts == 0 ? 8 : min(32, max(1, storedParts))

        if let rawUnit = suite.string(forKey: Keys.speedUnit), let unit = SpeedUnit(rawValue: rawUnit) {
            self.speedUnit = unit
        } else {
            self.speedUnit = .megabytesPerSec
        }

        self.dualBoostByDefault = suite.object(forKey: Keys.dualBoost) as? Bool ?? true
        self.adGuardEnabled = suite.object(forKey: Keys.adGuard) as? Bool ?? true
        self.autoVerifySHA256 = suite.object(forKey: Keys.autoSHA) as? Bool ?? true

        let storedWifi = suite.integer(forKey: Keys.wifiStreams)
        self.wifiParallelStreams = storedWifi == 0 ? 4 : min(8, max(1, storedWifi))

        let storedCell = suite.integer(forKey: Keys.cellStreams)
        self.cellularParallelStreams = storedCell == 0 ? 2 : min(4, max(1, storedCell))

        self.usbExportBookmark = suite.data(forKey: Keys.usbBookmark)
        self.usbExportFolderName = suite.string(forKey: Keys.usbFolderName)
    }
}
