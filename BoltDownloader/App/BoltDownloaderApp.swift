import SwiftUI

@main
struct BoltDownloaderApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var themeManager = ThemeManager.shared
    @StateObject private var coordinator = DownloadCoordinator.shared
    @StateObject private var settings = AppSettings.shared
    @StateObject private var interfaceMonitor = InterfaceAvailabilityMonitor.shared

    init() {
        _ = NotificationManager.shared
        BackgroundKeepAliveManager.shared.registerBackgroundTasks()
    }

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environmentObject(themeManager)
                .environmentObject(coordinator)
                .environmentObject(settings)
                .environmentObject(interfaceMonitor)
                .preferredColorScheme(themeManager.tokens.colorScheme)
                .dynamicTypeSize(themeManager.fontScale.dynamicTypeSize)
                .onOpenURL { url in
                    coordinator.handleIncomingURL(url)
                }
                .onAppear {
                    NotificationManager.shared.requestPermissionIfNeeded()
                }
                .onChange(of: scenePhase) { _, newPhase in
                    switch newPhase {
                    case .active:
                        coordinator.consumeSharedHandoffs()
                        BackgroundKeepAliveManager.shared.updateDemand()
                    case .inactive, .background:
                        NotificationManager.shared.requestPermissionIfNeeded()
                        coordinator.flushActiveCheckpointsOnResign()
                    @unknown default:
                        break
                    }
                }
        }
    }
}
