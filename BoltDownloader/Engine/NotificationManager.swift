import Foundation
import UIKit
import UserNotifications

@MainActor
public final class NotificationManager: NSObject, UNUserNotificationCenterDelegate {
    public static let shared = NotificationManager()

    private let center = UNUserNotificationCenter.current()
    private var lastUpdateByID: [UUID: Date] = [:]
    private var lastPhaseByID: [UUID: String] = [:]
    private var lastPercentByID: [UUID: Int] = [:]
    private var announcedIDs: Set<UUID> = []
    private var hasRequestedAuth = false

    private override init() {
        super.init()
        center.delegate = self
    }

    public func requestPermissionIfNeeded() {
        guard !hasRequestedAuth else { return }
        hasRequestedAuth = true
        center.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    public func updateBackgroundProgress(
        id: UUID,
        title: String,
        status: String,
        progress: Double?,
        phaseKey: String = "download",
        force: Bool = false
    ) {
        requestPermissionIfNeeded()
        let now = Date()
        let pctInt = progress.map { Int(min(100, max(0, ($0 * 100).rounded()))) }
        let phaseChanged = (lastPhaseByID[id] != nil && lastPhaseByID[id] != phaseKey)
        let isFirst = !announcedIDs.contains(id)

        if !force && !isFirst && !phaseChanged {
            if let last = lastUpdateByID[id], now.timeIntervalSince(last) < 1.2 {
                return
            }
            if let pctInt, let prevPct = lastPercentByID[id], prevPct == pctInt,
               let last = lastUpdateByID[id], now.timeIntervalSince(last) < 3.0 {
                return
            }
        }

        lastUpdateByID[id] = now
        lastPhaseByID[id] = phaseKey
        if let pctInt { lastPercentByID[id] = pctInt }
        announcedIDs.insert(id)

        let content = UNMutableNotificationContent()
        content.title = title
        if let pctInt {
            content.body = "\(status) · \(pctInt)%"
        } else {
            content.body = status
        }
        content.sound = nil
        content.threadIdentifier = "bolt.transfers"
        content.relevanceScore = 1.0
        content.interruptionLevel = (isFirst || phaseChanged || force) ? .active : .passive

        let request = UNNotificationRequest(
            identifier: "bolt.progress.\(id.uuidString)",
            content: content,
            trigger: nil
        )
        center.add(request)
    }

    public func notifyFinished(id: UUID, title: String, success: Bool, detail: String? = nil) {
        lastUpdateByID.removeValue(forKey: id)
        lastPhaseByID.removeValue(forKey: id)
        lastPercentByID.removeValue(forKey: id)
        announcedIDs.remove(id)
        center.removeDeliveredNotifications(withIdentifiers: ["bolt.progress.\(id.uuidString)"])

        let content = UNMutableNotificationContent()
        content.title = success ? "Download & Conversion Ready" : "Transfer Interrupted"
        content.body = detail ?? title
        content.sound = .default
        content.threadIdentifier = "bolt.transfers"
        content.interruptionLevel = .active

        let request = UNNotificationRequest(
            identifier: "bolt.done.\(id.uuidString)",
            content: content,
            trigger: nil
        )
        center.add(request)
    }

    public func clearNotification(id: UUID) {
        lastUpdateByID.removeValue(forKey: id)
        lastPhaseByID.removeValue(forKey: id)
        lastPercentByID.removeValue(forKey: id)
        announcedIDs.remove(id)
        center.removeDeliveredNotifications(withIdentifiers: [
            "bolt.progress.\(id.uuidString)",
            "bolt.done.\(id.uuidString)"
        ])
    }

    nonisolated public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        if notification.request.identifier.hasPrefix("bolt.progress.") {
            // Keep live progress in Notification Center drawer without pop-down banner spam while in app
            completionHandler([.list])
        } else {
            completionHandler([.banner, .list, .sound])
        }
    }
}
