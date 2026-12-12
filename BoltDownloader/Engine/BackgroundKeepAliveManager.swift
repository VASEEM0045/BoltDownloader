import AVFoundation
import BackgroundTasks
import Foundation
import UIKit

/// Keeps iOS 17 background execution & network sockets alive while downloads/HLS-to-MP4 conversions run,
/// using silent `.mixWithOthers` audio playback, `beginBackgroundTask`, and `BGProcessingTask` registration.
@MainActor
public final class BackgroundKeepAliveManager {
    public static let shared = BackgroundKeepAliveManager()
    public static let bgProcessingIdentifier = "com.vntm.bolt.bgprocessing"

    private var player: AVAudioPlayer?
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private var renewalTask: Task<Void, Never>?
    private var isActive = false
    private var isBGTaskRegistered = false
    private var shouldRunProvider: (() -> Bool)?

    private init() {}

    public func registerBackgroundTasks() {
        guard !isBGTaskRegistered else { return }
        isBGTaskRegistered = true
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.bgProcessingIdentifier, using: nil) { task in
            guard let processingTask = task as? BGProcessingTask else {
                task.setTaskCompleted(success: false)
                return
            }
            Task { @MainActor in
                self.holdImmediateAssertionIfNeeded()
                DownloadCoordinator.shared.scheduleBackgroundWorkResume()
                processingTask.expirationHandler = {
                    Task { @MainActor in
                        DownloadCoordinator.shared.flushActiveCheckpointsOnResign()
                    }
                }
                // Keep task open briefly to hand off execution
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                processingTask.setTaskCompleted(success: true)
            }
        }
    }

    public func scheduleBGProcessingIfNeeded() {
        guard shouldRunProvider?() ?? false else { return }
        let req = BGProcessingTaskRequest(identifier: Self.bgProcessingIdentifier)
        req.requiresNetworkConnectivity = false
        req.requiresExternalPower = false
        try? BGTaskScheduler.shared.submit(req)
    }

    public func configure(shouldKeepAlive: @escaping () -> Bool) {
        self.shouldRunProvider = shouldKeepAlive
    }

    public func updateDemand() {
        let needed = shouldRunProvider?() ?? false
        if needed && !isActive {
            start()
        } else if !needed && isActive {
            stop()
        }
    }

    /// Ensures a background assertion and silent audio keep-alive are active immediately on minimize/app-switch.
    public func holdImmediateAssertionIfNeeded() {
        guard shouldRunProvider?() ?? false else { return }
        if !isActive {
            start()
        } else if backgroundTask == .invalid || player?.isPlaying != true {
            renewAssertionNow()
        }
        scheduleBGProcessingIfNeeded()
    }

    private func start() {
        guard !isActive else { return }
        isActive = true
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAudioInterruption),
            name: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance()
        )
        startRenewalLoop()
    }

    public func stop() {
        isActive = false
        NotificationCenter.default.removeObserver(self, name: AVAudioSession.interruptionNotification, object: nil)
        renewalTask?.cancel()
        renewalTask = nil
        endCurrentBackgroundTask()
        player?.stop()
    }

    @objc nonisolated private func handleAudioInterruption(_ notification: Notification) {
        guard let typeVal = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: typeVal) else { return }
        Task { @MainActor [weak self] in
            guard let self, self.isActive else { return }
            if type == .ended {
                try? AVAudioSession.sharedInstance().setCategory(.playback, options: .mixWithOthers)
                try? AVAudioSession.sharedInstance().setActive(true)
                self.startRenewalLoop()
            }
        }
    }

    private func startRenewalLoop() {
        renewalTask?.cancel()
        renewalTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.isActive, (self.shouldRunProvider?() ?? false) else {
                    await MainActor.run { [weak self] in self?.stop() }
                    return
                }
                self.renewAssertionNow()
                try? await Task.sleep(nanoseconds: 10_000_000_000)
            }
        }
    }

    private func renewAssertionNow() {
        // Only keep silent audio playing continuously while active transfers/conversions are running & app is backgrounded
        if UIApplication.shared.applicationState != .active {
            pulseSilentAudio()
        } else {
            player?.stop()
        }
        endCurrentBackgroundTask()
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "com.vntm.bolt.transferKeepAlive") { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.endCurrentBackgroundTask()
                if self.isActive && (self.shouldRunProvider?() ?? false) {
                    self.renewAssertionNow()
                }
            }
        }
    }

    private func endCurrentBackgroundTask() {
        if backgroundTask != .invalid {
            UIApplication.shared.endBackgroundTask(backgroundTask)
            backgroundTask = .invalid
        }
    }

    private func pulseSilentAudio() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, options: .mixWithOthers)
            try session.setActive(true)
            if player == nil, let url = Bundle.main.url(forResource: "silence", withExtension: "wav") {
                let p = try AVAudioPlayer(contentsOf: url)
                p.volume = 0.01
                p.numberOfLoops = -1
                player = p
            }
            player?.play()
        } catch {
            // Best-effort silent audio keepalive; beginBackgroundTask still holds short-window assertion
        }
    }
}
