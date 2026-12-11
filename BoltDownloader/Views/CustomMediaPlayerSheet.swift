import AVFoundation
import AVKit
import SwiftUI

public struct PlayableMediaSource: Identifiable, Equatable {
    public let id = UUID()
    public let url: URL
    public let title: String
    public let isHLS: Bool
    public let isAudio: Bool
    public let referrerURL: String?

    public init(url: URL, title: String, isHLS: Bool, isAudio: Bool, referrerURL: String? = nil) {
        self.url = url
        self.title = title
        self.isHLS = isHLS
        self.isAudio = isAudio
        self.referrerURL = referrerURL
    }
}

private struct AVPlayerLayerView: UIViewRepresentable {
    let player: AVPlayer
    var videoGravity: AVLayerVideoGravity = .resizeAspect

    func makeUIView(context: Context) -> PlayerContainerUIView {
        let view = PlayerContainerUIView()
        view.playerLayer.player = player
        view.playerLayer.videoGravity = videoGravity
        return view
    }

    func updateUIView(_ uiView: PlayerContainerUIView, context: Context) {
        if uiView.playerLayer.player !== player {
            uiView.playerLayer.player = player
        }
        if uiView.playerLayer.videoGravity != videoGravity {
            uiView.playerLayer.videoGravity = videoGravity
        }
    }

    final class PlayerContainerUIView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
}

struct CustomMediaPlayerSheet: View {
    let source: PlayableMediaSource
    let onGoToDownloads: () -> Void

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var themeManager: ThemeManager
    @EnvironmentObject private var coordinator: DownloadCoordinator
    @EnvironmentObject private var settings: AppSettings

    @State private var player: AVPlayer?
    @State private var isPlaying = true
    @State private var isMuted = false
    @State private var playbackRate: Float = 1.0
    @State private var currentTime: Double = 0
    @State private var duration: Double = 0
    @State private var isSeeking = false
    @State private var statusMessage: String?
    @State private var queuedDownloadID: UUID?
    @State private var timeObserverToken: Any?
    @State private var isFullscreen = false
    @State private var fillAspect = false
    @State private var showFullscreenHUD = true

    private var activeDownloadItem: DownloadItem? {
        if let id = queuedDownloadID {
            return coordinator.items.first(where: { $0.id == id })
        }
        return coordinator.items.first(where: { $0.sourceURL == source.url.absoluteString })
    }

    var body: some View {
        let tokens = themeManager.tokens

        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                VStack(spacing: 0) {
                    // Video / Audio Stage
                    ZStack {
                        if let player {
                            AVPlayerLayerView(player: player)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .background(Color.black)
                        } else {
                            ProgressView("Loading stream...")
                                .tint(tokens.accent)
                                .foregroundStyle(.white)
                        }

                        if source.isAudio {
                            VStack(spacing: 12) {
                                Image(systemName: "waveform.circle.fill")
                                    .font(.system(size: 72))
                                    .foregroundStyle(tokens.accent)
                                Text(source.title)
                                    .font(.headline)
                                    .foregroundStyle(.white)
                                    .multilineTextAlignment(.center)
                                    .padding(.horizontal, 24)
                            }
                        }

                        // Floating Download Icon directly inside the Player Stage
                        VStack {
                            HStack {
                                HStack(spacing: 6) {
                                    Text(source.url.isFileURL ? "LOCAL" : (source.isHLS ? "HLS → MP4" : (source.isAudio ? "AUDIO" : "VIDEO")))
                                        .font(.system(size: 10, weight: .black))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(tokens.accent.opacity(0.85))
                                        .foregroundStyle(tokens.isLight ? .white : .black)
                                        .clipShape(Capsule())

                                    if !source.url.isFileURL, let active = activeDownloadItem {
                                        Text(active.hlsStatusText ?? "\(Int(active.progress * 100))%")
                                            .font(tokens.telemetryFont(size: 10, weight: .bold))
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 4)
                                            .background(Color.black.opacity(0.65))
                                            .foregroundStyle(.white)
                                            .clipShape(Capsule())
                                    }
                                }

                                Spacer()

                                if !source.url.isFileURL {
                                    Button {
                                        triggerDirectDownload()
                                    } label: {
                                        HStack(spacing: 6) {
                                            Image(systemName: activeDownloadItem == nil ? "arrow.down.circle.fill" : "checkmark.circle.fill")
                                                .font(.title3)
                                            Text(activeDownloadItem == nil ? (source.isHLS ? "Download MP4" : "Download") : "Queued")
                                                .font(.caption.weight(.bold))
                                        }
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 7)
                                        .background(activeDownloadItem == nil ? tokens.accent : tokens.success)
                                        .foregroundStyle(tokens.isLight ? .white : .black)
                                        .clipShape(Capsule())
                                    }
                                }
                            }
                            .padding(14)

                            Spacer()

                            if !source.isAudio {
                                HStack {
                                    Spacer()
                                    Button {
                                        showFullscreenHUD = true
                                        isFullscreen = true
                                    } label: {
                                        Label("Fullscreen", systemImage: "arrow.up.left.and.arrow.down.right")
                                            .font(.caption.weight(.bold))
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 6)
                                            .background(Color.black.opacity(0.68))
                                            .foregroundStyle(.white)
                                            .clipShape(Capsule())
                                    }
                                }
                                .padding(14)
                            }
                        }
                    }

                    // Custom Controls Dock
                    VStack(spacing: 12) {
                        if let statusMessage {
                            HStack {
                                Text(statusMessage)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(tokens.accent)
                                Spacer()
                                if activeDownloadItem != nil {
                                    Button("View Downloads") {
                                        teardownPlayer()
                                        dismiss()
                                        onGoToDownloads()
                                    }
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(tokens.success)
                                }
                            }
                        }

                        // Scrubber
                        VStack(spacing: 4) {
                            Slider(
                                value: Binding(
                                    get: { currentTime },
                                    set: { newVal in
                                        currentTime = newVal
                                        isSeeking = true
                                    }
                                ),
                                in: 0...max(1, duration),
                                onEditingChanged: { editing in
                                    isSeeking = editing
                                    if !editing {
                                        player?.seek(to: CMTime(seconds: currentTime, preferredTimescale: 600))
                                    }
                                }
                            )
                            .tint(tokens.accent)

                            HStack {
                                Text(FileTypeHelper.formatDuration(currentTime))
                                Spacer()
                                Text(duration > 0 ? FileTypeHelper.formatDuration(duration) : "Live / Stream")
                            }
                            .font(tokens.telemetryFont(size: 11, weight: .medium))
                            .foregroundStyle(tokens.textSecondary)
                        }

                        // Transport Buttons
                        HStack(spacing: 16) {
                            Button {
                                isMuted.toggle()
                                player?.isMuted = isMuted
                            } label: {
                                Image(systemName: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            }

                            Button {
                                seekBy(-10)
                            } label: {
                                Image(systemName: "gobackward.10")
                            }

                            Button {
                                togglePlayPause()
                            } label: {
                                Image(systemName: isPlaying ? "pause.circle.fill" : "play.circle.fill")
                                    .font(.system(size: 40))
                                    .foregroundStyle(tokens.accent)
                            }

                            Button {
                                seekBy(10)
                            } label: {
                                Image(systemName: "goforward.10")
                            }

                            Menu {
                                ForEach([Float(0.75), 1.0, 1.25, 1.5, 2.0], id: \.self) { rate in
                                    Button("\(rate == 1.0 ? "1x" : String(format: "%.2gx", rate))") {
                                        playbackRate = rate
                                        if isPlaying { player?.rate = rate }
                                    }
                                }
                            } label: {
                                Text(playbackRate == 1.0 ? "1x" : String(format: "%.2gx", playbackRate))
                                    .font(tokens.telemetryFont(size: 12, weight: .bold))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .boltCard(tokens, elevated: true)
                            }

                            Button {
                                showFullscreenHUD = true
                                isFullscreen = true
                            } label: {
                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                            }
                            .accessibilityLabel("View in Fullscreen")
                        }
                        .font(.title3)
                        .foregroundStyle(tokens.textPrimary)
                    }
                    .padding(16)
                    .background(tokens.surface)
                }
            }
            .navigationTitle(source.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close") {
                        teardownPlayer()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if !source.url.isFileURL {
                        Button {
                            triggerDirectDownload()
                        } label: {
                            Image(systemName: "arrow.down.circle.fill")
                                .foregroundStyle(tokens.accent)
                        }
                    }
                }
            }
            .onAppear {
                if player == nil {
                    setupPlayer()
                }
            }
            .onDisappear {
                if !isFullscreen {
                    teardownPlayer()
                }
            }
            .fullScreenCover(isPresented: $isFullscreen) {
                fullscreenPlayerView(tokens: tokens)
            }
        }
    }

    @ViewBuilder
    private func fullscreenPlayerView(tokens: BoltThemeTokens) -> some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let player {
                AVPlayerLayerView(
                    player: player,
                    videoGravity: fillAspect ? .resizeAspectFill : .resizeAspect
                )
                .ignoresSafeArea()
            }

            if source.isAudio {
                VStack(spacing: 14) {
                    Image(systemName: "waveform.circle.fill")
                        .font(.system(size: 84))
                        .foregroundStyle(tokens.accent)
                    Text(source.title)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 28)
                }
            }

            Color.clear
                .contentShape(Rectangle())
                .ignoresSafeArea()
                .onTapGesture {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showFullscreenHUD.toggle()
                    }
                }

            if showFullscreenHUD {
                VStack(spacing: 0) {
                    // Top Fullscreen Overlay Bar
                    HStack(spacing: 10) {
                        Button {
                            isFullscreen = false
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "arrow.down.right.and.arrow.up.left")
                                Text("Exit")
                            }
                            .font(.caption.weight(.bold))
                            .padding(.horizontal, 11)
                            .padding(.vertical, 7)
                            .background(Color.black.opacity(0.68))
                            .foregroundStyle(.white)
                            .clipShape(Capsule())
                        }

                        Text(source.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)

                        Spacer()

                        if !source.isAudio {
                            Button {
                                fillAspect.toggle()
                            } label: {
                                Image(systemName: fillAspect ? "arrow.down.right.and.arrow.up.left.rectangle" : "arrow.up.left.and.down.right.rectangle")
                                    .font(.callout.weight(.semibold))
                                    .padding(8)
                                    .background(Color.black.opacity(0.68))
                                    .foregroundStyle(.white)
                                    .clipShape(Circle())
                            }
                            .accessibilityLabel(fillAspect ? "Fit Screen" : "Fill Screen")
                        }

                        if !source.url.isFileURL {
                            Button {
                                triggerDirectDownload()
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: activeDownloadItem == nil ? "arrow.down.circle.fill" : "checkmark.circle.fill")
                                        .font(.title3)
                                    Text(activeDownloadItem == nil ? (source.isHLS ? "Download MP4" : "Download") : "Queued")
                                        .font(.caption.weight(.bold))
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(activeDownloadItem == nil ? tokens.accent : tokens.success)
                                .foregroundStyle(tokens.isLight ? .white : .black)
                                .clipShape(Capsule())
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 14)
                    .padding(.bottom, 18)
                    .background(
                        LinearGradient(
                            colors: [Color.black.opacity(0.75), Color.clear],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )

                    Spacer()

                    // Bottom Fullscreen Controls Overlay
                    VStack(spacing: 10) {
                        if let statusMessage {
                            HStack {
                                Text(statusMessage)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(tokens.accent)
                                Spacer()
                                if activeDownloadItem != nil {
                                    Button("View Downloads") {
                                        isFullscreen = false
                                        teardownPlayer()
                                        dismiss()
                                        onGoToDownloads()
                                    }
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(tokens.success)
                                }
                            }
                        }

                        VStack(spacing: 4) {
                            Slider(
                                value: Binding(
                                    get: { currentTime },
                                    set: { newVal in
                                        currentTime = newVal
                                        isSeeking = true
                                    }
                                ),
                                in: 0...max(1, duration),
                                onEditingChanged: { editing in
                                    isSeeking = editing
                                    if !editing {
                                        player?.seek(to: CMTime(seconds: currentTime, preferredTimescale: 600))
                                    }
                                }
                            )
                            .tint(tokens.accent)

                            HStack {
                                Text(FileTypeHelper.formatDuration(currentTime))
                                Spacer()
                                Text(duration > 0 ? FileTypeHelper.formatDuration(duration) : "Live / Stream")
                            }
                            .font(tokens.telemetryFont(size: 11, weight: .medium))
                            .foregroundStyle(.white.opacity(0.85))
                        }

                        HStack(spacing: 22) {
                            Button {
                                isMuted.toggle()
                                player?.isMuted = isMuted
                            } label: {
                                Image(systemName: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            }

                            Button { seekBy(-10) } label: { Image(systemName: "gobackward.10") }

                            Button { togglePlayPause() } label: {
                                Image(systemName: isPlaying ? "pause.circle.fill" : "play.circle.fill")
                                    .font(.system(size: 42))
                                    .foregroundStyle(tokens.accent)
                            }

                            Button { seekBy(10) } label: { Image(systemName: "goforward.10") }

                            Menu {
                                ForEach([Float(0.75), 1.0, 1.25, 1.5, 2.0], id: \.self) { rate in
                                    Button("\(rate == 1.0 ? "1x" : String(format: "%.2gx", rate))") {
                                        playbackRate = rate
                                        if isPlaying { player?.rate = rate }
                                    }
                                }
                            } label: {
                                Text(playbackRate == 1.0 ? "1x" : String(format: "%.2gx", playbackRate))
                                    .font(tokens.telemetryFont(size: 12, weight: .bold))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(Color.white.opacity(0.18))
                                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            }

                            Button {
                                isFullscreen = false
                            } label: {
                                Image(systemName: "arrow.down.right.and.arrow.up.left")
                            }
                        }
                        .font(.title3)
                        .foregroundStyle(.white)
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 20)
                    .padding(.bottom, 18)
                    .background(
                        LinearGradient(
                            colors: [Color.clear, Color.black.opacity(0.82)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                }
            }
        }
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
    }

    private func setupPlayer() {
        let asset: AVURLAsset
        if source.url.isFileURL {
            asset = AVURLAsset(url: source.url)
        } else {
            var headers: [String: String] = [
                "User-Agent": settings.effectiveUserAgent
            ]
            if let ref = source.referrerURL, !ref.isEmpty {
                headers["Referer"] = ref
            }
            asset = AVURLAsset(url: source.url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
        }
        let item = AVPlayerItem(asset: asset)
        let avPlayer = AVPlayer(playerItem: item)
        self.player = avPlayer
        avPlayer.play()
        isPlaying = true

        let interval = CMTime(seconds: 0.5, preferredTimescale: 600)
        timeObserverToken = avPlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) { time in
            if !isSeeking {
                currentTime = time.seconds.isFinite ? max(0, time.seconds) : 0
            }
            if let dur = avPlayer.currentItem?.duration.seconds, dur.isFinite, dur > 0 {
                duration = dur
            }
        }
    }

    private func teardownPlayer() {
        if let token = timeObserverToken {
            player?.removeTimeObserver(token)
            timeObserverToken = nil
        }
        player?.pause()
        player = nil
    }

    private func togglePlayPause() {
        guard let player else { return }
        if isPlaying {
            player.pause()
            isPlaying = false
        } else {
            player.play()
            player.rate = playbackRate
            isPlaying = true
        }
    }

    private func seekBy(_ delta: Double) {
        let target = max(0, currentTime + delta)
        currentTime = target
        player?.seek(to: CMTime(seconds: target, preferredTimescale: 600))
    }

    private func triggerDirectDownload() {
        if activeDownloadItem != nil {
            statusMessage = source.isHLS ? "Already queued (HLS → MP4 conversion runs after download)." : "Already in Downloads."
            return
        }

        let targetFilename: String = {
            if source.isHLS {
                let stem = (source.title as NSString).deletingPathExtension
                return StoragePaths.sanitizedFilename("\(stem.isEmpty ? "video" : stem).mp4")
            }
            let ext = source.url.pathExtension
            if !ext.isEmpty && !source.title.lowercased().hasSuffix(".\(ext.lowercased())") {
                return StoragePaths.sanitizedFilename("\(source.title).\(ext)")
            }
            return StoragePaths.sanitizedFilename(source.title)
        }()

        coordinator.addInput(
            source.url.absoluteString,
            expectedSHA256: nil,
            boostEnabled: settings.dualBoostByDefault,
            customFilename: targetFilename,
            referrerURL: source.referrerURL
        )

        if let added = coordinator.items.first(where: { $0.sourceURL == source.url.absoluteString }) {
            queuedDownloadID = added.id
        }
        statusMessage = source.isHLS
            ? "Added to Downloads! Segments will convert to MP4 & auto-clean chunks."
            : "Added directly to Downloads!"
    }
}
