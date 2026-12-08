import SwiftUI
import UIKit
import UniformTypeIdentifiers

@objc(ShareViewController)
public final class ShareViewController: UIViewController {
    private var hostingController: UIHostingController<ShareSheetView>?

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        let rootView = ShareSheetView(
            extensionContext: extensionContext,
            onDone: { [weak self] in
                self?.extensionContext?.completeRequest(returningItems: nil)
            },
            onOpenHostApp: { [weak self] url in
                self?.openContainerURL(url)
                self?.extensionContext?.completeRequest(returningItems: nil)
            }
        )

        let hc = UIHostingController(rootView: rootView)
        hc.view.backgroundColor = .clear
        addChild(hc)
        hc.view.frame = view.bounds
        hc.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(hc.view)
        hc.didMove(toParent: self)
        self.hostingController = hc
    }

    private func openContainerURL(_ url: URL) {
        let selector = sel_registerName("openURL:")
        var responder: UIResponder? = self
        while let current = responder {
            if current.responds(to: selector) {
                current.perform(selector, with: url)
                return
            }
            responder = current.next
        }
        extensionContext?.open(url, completionHandler: nil)
    }
}

private struct ShareSheetView: View {
    let extensionContext: NSExtensionContext?
    let onDone: () -> Void
    let onOpenHostApp: (URL) -> Void

    @StateObject private var themeManager = ThemeManager.shared
    @State private var payloadText: String = ""
    @State private var torrentFileURL: URL?
    @State private var useDualBoost: Bool = AppSettings.shared.dualBoostByDefault
    @State private var isLoading: Bool = true
    @State private var statusText: String?

    var body: some View {
        let tokens = themeManager.tokens
        ZStack {
            tokens.background.opacity(0.95).ignoresSafeArea()

            VStack(spacing: 16) {
                HStack {
                    Image(systemName: "bolt.fill")
                        .foregroundStyle(tokens.accent)
                    Text("Send to Bolt Downloader")
                        .font(.headline)
                        .foregroundStyle(tokens.textPrimary)
                    Spacer()
                    Button("Cancel", action: onDone)
                        .foregroundStyle(tokens.textSecondary)
                }

                if isLoading {
                    ProgressView()
                        .tint(tokens.accent)
                        .padding(.vertical, 24)
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(torrentFileURL != nil ? "Torrent File" : "Detected Link / Magnet")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(tokens.textSecondary)

                        Text(torrentFileURL?.lastPathComponent ?? (payloadText.isEmpty ? "No link found" : payloadText))
                            .font(tokens.telemetryFont(size: 13, weight: .medium))
                            .foregroundStyle(tokens.textPrimary)
                            .lineLimit(3)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .boltCard(tokens, elevated: true)
                    }

                    if torrentFileURL == nil && !payloadText.lowercased().hasPrefix("magnet:") {
                        Toggle(isOn: $useDualBoost) {
                            Label("Enable Wi-Fi + Cellular Boost", systemImage: "antenna.radiowaves.left.and.right")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(tokens.textPrimary)
                        }
                        .tint(tokens.accent)
                        .padding(12)
                        .boltCard(tokens)
                    }

                    if let statusText {
                        Text(statusText)
                            .font(.caption)
                            .foregroundStyle(tokens.success)
                    }

                    Button {
                        enqueueAndOpen()
                    } label: {
                        HStack {
                            Image(systemName: "arrow.down.circle.fill")
                            Text("Queue in Bolt Downloader")
                                .fontWeight(.semibold)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(tokens.accent)
                        .foregroundStyle(tokens.isLight ? .white : .black)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .disabled(payloadText.isEmpty && torrentFileURL == nil)
                }

                Spacer()
            }
            .padding(20)
        }
        .preferredColorScheme(tokens.colorScheme)
        .task {
            await extractSharedInput()
        }
    }

    private func extractSharedInput() async {
        defer { isLoading = false }
        guard let items = extensionContext?.inputItems as? [NSExtensionItem] else { return }

        for item in items {
            guard let providers = item.attachments else { continue }
            for provider in providers {
                if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                    if let url = try? await loadItem(provider, type: UTType.fileURL.identifier) as? URL,
                       url.pathExtension.lowercased() == "torrent" {
                        torrentFileURL = url
                        return
                    }
                }
                if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                    if let url = try? await loadItem(provider, type: UTType.url.identifier) as? URL {
                        payloadText = url.absoluteString
                        return
                    }
                }
                if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                    if let text = try? await loadItem(provider, type: UTType.plainText.identifier) as? String {
                        payloadText = extractFirstLink(from: text) ?? text.trimmingCharacters(in: .whitespacesAndNewlines)
                        return
                    }
                }
            }
        }
    }

    private func loadItem(_ provider: NSItemProvider, type: String) async throws -> NSSecureCoding? {
        try await withCheckedThrowingContinuation { cont in
            provider.loadItem(forTypeIdentifier: type, options: nil) { item, err in
                if let err { cont.resume(throwing: err) } else { cont.resume(returning: item) }
            }
        }
    }

    private func extractFirstLink(from text: String) -> String? {
        if let magRange = text.range(of: #"magnet:\?[^\s]+"#, options: .regularExpression) {
            return String(text[magRange])
        }
        if let urlRange = text.range(of: #"https?://[^\s]+"#, options: .regularExpression) {
            return String(text[urlRange])
        }
        return nil
    }

    private func enqueueAndOpen() {
        var copiedRelPath: String?
        if let src = torrentFileURL,
           let sharedDir = SharedQueueHandoff.sharedTorrentsDirectory {
            let name = "\(UUID().uuidString).torrent"
            let dest = sharedDir.appendingPathComponent(name)
            try? FileManager.default.copyItem(at: src, to: dest)
            copiedRelPath = name
        }

        let handoff = SharedHandoffItem(
            urlOrMagnet: payloadText,
            torrentRelativePath: copiedRelPath,
            suggestedTitle: torrentFileURL?.lastPathComponent,
            useBoost: useDualBoost
        )
        SharedQueueHandoff.enqueue(handoff)
        statusText = "Queued! Opening Bolt Downloader..."

        if let openURL = URL(string: "\(BoltConstants.urlScheme)://handoff") {
            onOpenHostApp(openURL)
        } else {
            onDone()
        }
    }
}
