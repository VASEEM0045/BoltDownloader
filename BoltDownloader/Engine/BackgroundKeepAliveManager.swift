import AVFoundation
import Foundation
import UIKit

/// Keeps iOS 17 background execution & network sockets alive while downloads/torrents run,
/// using silent `.mixWithOthers` audio pulses to renew `beginBackgroundTask` without interrupting media.
@MainActor
public final class BackgroundKeepAliveManager {
    public static let shared = BackgroundKeepAliveManager()

    private var player: AVAudioPlayer?
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private var renewalTask: Task<Void, Never>?
    private var isActive = false
    private var shouldRunProvider: (() -> Bool)?

    private init() {}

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

    /// Ensures a background assertion is active immediately during app-switcher swipe / minimize.
    public func holdImmediateAssertionIfNeeded() {
        guard shouldRunProvider?() ?? false else { return }
        if !isActive {
            start()
        } else if backgroundTask == .invalid {
            renewAssertionNow()
        }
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
        pulseSilentAudio()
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
        player?.stop()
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
