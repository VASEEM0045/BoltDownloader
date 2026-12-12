import Foundation
import UIKit
import UserNotifications

@MainActor
public final class NotificationManager {
    public static let shared = NotificationManager()

    private let center = UNUserNotificationCenter.current()
    private var lastUpdateByID: [UUID: Date] = [:]
    private var hasRequestedAuth = false

    private init() {}

    public func requestPermissionIfNeeded() {
        guard !hasRequestedAuth else { return }
        hasRequestedAuth = true
        center.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    public func updateBackgroundProgress(id: UUID, title: String, status: String, progress: Double?) {
        guard UIApplication.shared.applicationState != .active else { return }
        let now = Date()
        if let last = lastUpdateByID[id], now.timeIntervalSince(last) < 2.0 {
            return
        }
        lastUpdateByID[id] = now

        let content = UNMutableNotificationContent()
        content.title = title
        if let progress, progress > 0 {
            content.body = "\(status) · \(Int(min(100, max(0, progress * 100))))%"
        } else {
            content.body = status
        }
        content.sound = nil
        content.threadIdentifier = "bolt.transfers"
        content.interruptionLevel = .passive

        let request = UNNotificationRequest(
            identifier: "bolt.progress.\(id.uuidString)",
            content: content,
            trigger: nil
        )
        center.add(request)
    }

    public func notifyFinished(id: UUID, title: String, success: Bool, detail: String? = nil) {
        lastUpdateByID.removeValue(forKey: id)
        center.removeDeliveredNotifications(withIdentifiers: ["bolt.progress.\(id.uuidString)"])

        guard UIApplication.shared.applicationState != .active else { return }
        let content = UNMutableNotificationContent()
        content.title = success ? "Download & Conversion Ready" : "Transfer Interrupted"
        content.body = detail ?? title
        content.sound = .default
        content.threadIdentifier = "bolt.transfers"

        let request = UNNotificationRequest(
            identifier: "bolt.done.\(id.uuidString)",
            content: content,
            trigger: nil
        )
        center.add(request)
    }

    public func clearNotification(id: UUID) {
        lastUpdateByID.removeValue(forKey: id)
        center.removeDeliveredNotifications(withIdentifiers: [
            "bolt.progress.\(id.uuidString)",
            "bolt.done.\(id.uuidString)"
        ])
    }
}
