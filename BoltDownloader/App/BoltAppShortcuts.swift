import AppIntents
import Foundation

struct DownloadURLIntent: AppIntent {
    static var title: LocalizedStringResource = "Download File with Bolt"
    static var description = IntentDescription("Queues an HTTP/HTTPS download or Magnet transfer in Bolt Downloader.")
    static var openAppWhenRun: Bool = true

    @Parameter(title: "Download URL or Magnet")
    var urlString: String

    @Parameter(title: "Custom Filename")
    var customFilename: String?

    @Parameter(title: "Use Dual-Radio Boost", default: true)
    var useDualBoost: Bool

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        DownloadCoordinator.shared.addInput(
            urlString,
            expectedSHA256: nil,
            boostEnabled: useDualBoost,
            customFilename: customFilename
        )
        return .result(dialog: "Queued download in Bolt Downloader.")
    }
}

struct OpenURLInBoltBrowserIntent: AppIntent {
    static var title: LocalizedStringResource = "Open URL in Bolt Browser"
    static var description = IntentDescription("Opens a website inside Bolt's built-in AdBlock browser.")
    static var openAppWhenRun: Bool = true

    @Parameter(title: "Website URL")
    var websiteURL: String

    @MainActor
    func perform() async throws -> some IntentResult {
        DownloadCoordinator.shared.requestedBrowserNavigationURL = websiteURL
        return .result()
    }
}

struct PauseAllBoltDownloadsIntent: AppIntent {
    static var title: LocalizedStringResource = "Pause All Bolt Downloads"
    static var description = IntentDescription("Pauses all currently running Bolt downloads.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        DownloadCoordinator.shared.pauseAllActive()
        return .result(dialog: "Paused all active Bolt transfers.")
    }
}

struct ResumeAllBoltDownloadsIntent: AppIntent {
    static var title: LocalizedStringResource = "Resume All Bolt Downloads"
    static var description = IntentDescription("Resumes all paused transfers in Bolt Downloader.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        DownloadCoordinator.shared.resumeAllPaused()
        return .result(dialog: "Resumed paused Bolt transfers.")
    }
}

struct BoltAppShortcutsProvider: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: DownloadURLIntent(),
            phrases: [
                "Download with \(.applicationName)",
                "Start download in \(.applicationName)"
            ],
            shortTitle: "Download with Bolt",
            systemImageName: "arrow.down.circle.fill"
        )
        AppShortcut(
            intent: OpenURLInBoltBrowserIntent(),
            phrases: [
                "Open browser in \(.applicationName)",
                "Browse with \(.applicationName)"
            ],
            shortTitle: "Open in Bolt Browser",
            systemImageName: "safari.fill"
        )
        AppShortcut(
            intent: PauseAllBoltDownloadsIntent(),
            phrases: [
                "Pause downloads in \(.applicationName)"
            ],
            shortTitle: "Pause All Downloads",
            systemImageName: "pause.circle.fill"
        )
        AppShortcut(
            intent: ResumeAllBoltDownloadsIntent(),
            phrases: [
                "Resume downloads in \(.applicationName)"
            ],
            shortTitle: "Resume All Downloads",
            systemImageName: "play.circle.fill"
        )
    }
}
