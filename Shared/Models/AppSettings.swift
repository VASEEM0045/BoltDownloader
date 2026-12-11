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

public enum BrowserUserAgentPreset: String, CaseIterable, Codable, Identifiable {
    case chromeIOS = "Chrome iOS (Official)"
    case macOSLatest = "macOS Safari Latest"
    case chromeDesktop = "Chrome Desktop"
    case chromeAndroid = "Chrome Android"
    case mozillaFirefox = "Mozilla Firefox"
    case safariIOS = "Safari iOS"
    case custom = "Custom UA"

    public var id: String { rawValue }

    public var userAgentString: String {
        switch self {
        case .chromeIOS:
            return "Mozilla/5.0 (iPhone; CPU iPhone OS 17_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) CriOS/131.0.6778.73 Mobile/15E148 Safari/604.1"
        case .macOSLatest:
            return "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_7_1) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.2 Safari/605.1.15"
        case .chromeDesktop:
            return "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
        case .chromeAndroid:
            return "Mozilla/5.0 (Linux; Android 14; Pixel 8 Pro) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.6778.135 Mobile Safari/537.36"
        case .mozillaFirefox:
            return "Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:133.0) Gecko/20100101 Firefox/133.0"
        case .safariIOS:
            return "Mozilla/5.0 (iPhone; CPU iPhone OS 17_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.6 Mobile/15E148 Safari/604.1"
        case .custom:
            return "Mozilla/5.0 (iPhone; CPU iPhone OS 17_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) CriOS/131.0.6778.73 Mobile/15E148 Safari/604.1"
        }
    }

    public var jsPlatform: String {
        switch self {
        case .chromeIOS, .safariIOS: return "iPhone"
        case .macOSLatest: return "MacIntel"
        case .chromeDesktop, .mozillaFirefox: return "Win32"
        case .chromeAndroid: return "Linux armv8l"
        case .custom: return "iPhone"
        }
    }

    public var jsVendor: String {
        switch self {
        case .chromeIOS, .safariIOS, .macOSLatest: return "Apple Computer, Inc."
        case .chromeDesktop, .chromeAndroid: return "Google Inc."
        case .mozillaFirefox: return ""
        case .custom: return "Apple Computer, Inc."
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

    @Published public var userAgentPreset: BrowserUserAgentPreset {
        didSet { defaults.set(userAgentPreset.rawValue, forKey: Keys.uaPreset) }
    }

    @Published public var customUserAgentString: String {
        didSet { defaults.set(customUserAgentString, forKey: Keys.customUA) }
    }

    @Published public var strictUserAgentEnforcement: Bool {
        didSet { defaults.set(strictUserAgentEnforcement, forKey: Keys.strictUA) }
    }

    @Published public var disableTorrentSeedingPermanently: Bool {
        didSet { defaults.set(disableTorrentSeedingPermanently, forKey: Keys.disableSeeding) }
    }

    public var effectiveUserAgent: String {
        if userAgentPreset == .custom {
            let trimmed = customUserAgentString.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        return userAgentPreset.userAgentString
    }

    public func effectiveUserAgent(desktopMode: Bool) -> String {
        if desktopMode {
            switch userAgentPreset {
            case .chromeIOS, .chromeAndroid, .safariIOS:
                return BrowserUserAgentPreset.macOSLatest.userAgentString
            default:
                return effectiveUserAgent
            }
        }
        return effectiveUserAgent
    }

    public func navigatorSpoofScript(desktopMode: Bool) -> String {
        let activePreset: BrowserUserAgentPreset = {
            if desktopMode && (userAgentPreset == .chromeIOS || userAgentPreset == .chromeAndroid || userAgentPreset == .safariIOS) {
                return .macOSLatest
            }
            return userAgentPreset
        }()
        let ua = effectiveUserAgent(desktopMode: desktopMode)
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "'", with: "\\'")
        let platform = activePreset.jsPlatform.replacingOccurrences(of: "'", with: "\\'")
        let vendor = activePreset.jsVendor.replacingOccurrences(of: "'", with: "\\'")
        return """
        (function() {
          try {
            const ua = '\(ua)';
            const plat = '\(platform)';
            const vend = '\(vendor)';
            Object.defineProperty(Navigator.prototype, 'userAgent', { get: () => ua, configurable: true });
            Object.defineProperty(Navigator.prototype, 'appVersion', { get: () => ua.replace(/^Mozilla\\//, ''), configurable: true });
            Object.defineProperty(Navigator.prototype, 'platform', { get: () => plat, configurable: true });
            Object.defineProperty(Navigator.prototype, 'vendor', { get: () => vend, configurable: true });
          } catch (e) {}
        })();
        """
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
        static let uaPreset = "bolt.uaPreset"
        static let customUA = "bolt.customUA"
        static let strictUA = "bolt.strictUA"
        static let disableSeeding = "bolt.disableSeeding"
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
        self.autoVerifySHA256 = false

        let storedWifi = suite.integer(forKey: Keys.wifiStreams)
        self.wifiParallelStreams = storedWifi == 0 ? 4 : min(8, max(1, storedWifi))

        let storedCell = suite.integer(forKey: Keys.cellStreams)
        self.cellularParallelStreams = storedCell == 0 ? 2 : min(4, max(1, storedCell))

        self.usbExportBookmark = suite.data(forKey: Keys.usbBookmark)
        self.usbExportFolderName = suite.string(forKey: Keys.usbFolderName)

        if let rawUA = suite.string(forKey: Keys.uaPreset), let preset = BrowserUserAgentPreset(rawValue: rawUA) {
            self.userAgentPreset = preset
        } else {
            self.userAgentPreset = .chromeIOS
        }
        self.customUserAgentString = suite.string(forKey: Keys.customUA) ?? BrowserUserAgentPreset.chromeIOS.userAgentString
        self.strictUserAgentEnforcement = suite.object(forKey: Keys.strictUA) as? Bool ?? true
        self.disableTorrentSeedingPermanently = suite.object(forKey: Keys.disableSeeding) as? Bool ?? true
    }
}
