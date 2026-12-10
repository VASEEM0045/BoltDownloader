import Foundation
import WebKit

@MainActor
public final class AdGuardRuleCompiler {
    public static let shared = AdGuardRuleCompiler()
    private static let ruleIdentifier = "com.vntm.bolt.adguard.core.v2"

    private var cachedRuleList: WKContentRuleList?

    private init() {}

    public func loadRuleList() async -> WKContentRuleList? {
        if let cachedRuleList {
            return cachedRuleList
        }

        if let existing = try? await WKContentRuleListStore.default().contentRuleList(forIdentifier: Self.ruleIdentifier) {
            self.cachedRuleList = existing
            return existing
        }

        guard let url = Bundle.main.url(forResource: "adguard-rules", withExtension: "json"),
              let json = try? String(contentsOf: url, encoding: .utf8) else {
            return nil
        }

        do {
            let compiled = try await WKContentRuleListStore.default().compileContentRuleList(
                forIdentifier: Self.ruleIdentifier,
                encodedContentRuleList: json
            )
            self.cachedRuleList = compiled
            return compiled
        } catch {
            return nil
        }
    }

    public static let knownAdHostKeywords: [String] = [
        "doubleclick.net", "googlesyndication.com", "googleadservices.com",
        "popads.net", "popcash.net", "propellerads.com", "propu.sh",
        "exoclick.com", "juicyads.com", "trafficjunky.net", "adsterra.com",
        "hilltopads.net", "clickadu.com", "monetag.com", "ad-maven.com",
        "admaven.com", "adcash.com", "galaksion.com", "mgid.com",
        "taboola.com", "outbrain.com", "adnxs.com", "criteo.com"
    ]

    public static func isLikelyAdURL(_ url: URL) -> Bool {
        let lower = url.absoluteString.lowercased()
        return knownAdHostKeywords.contains { lower.contains($0) }
    }

    /// Powerful anti-popup, anti-popunder, and cosmetic element hiding script injected only when AdBlock is ON.
    public static let antiPopupScriptSource: String = """
    (function() {
      if (window.__boltAdBlockInstalled) return;
      window.__boltAdBlockInstalled = true;

      const adHosts = /(doubleclick\\.net|googlesyndication|popads|popcash|propellerads|propu\\.sh|exoclick|juicyads|adsterra|hilltopads|clickadu|monetag|ad-maven|admaven|adcash|galaksion|tsyndicate|realsrv|pemsrv|onclick)/i;

      const origOpen = window.open;
      window.open = function(url) {
        try {
          if (!url || adHosts.test(String(url))) {
            window.webkit?.messageHandlers?.boltAdBlock?.postMessage({ blocked: String(url || 'popup') });
            return null;
          }
          const targetHost = new URL(String(url), location.href).hostname;
          if (targetHost && targetHost !== location.hostname && !String(url).startsWith('magnet:')) {
            window.webkit?.messageHandlers?.boltAdBlock?.postMessage({ blocked: String(url) });
            return null;
          }
        } catch (e) {}
        return origOpen.apply(this, arguments);
      };

      const style = document.createElement('style');
      style.textContent = `
        ins.adsbygoogle, [id^="google_ads_"], [id^="div-gpt-ad"],
        [class*="ad-banner"], [class*="ad_banner"], [id*="taboola-"], [id*="outbrain_"],
        iframe[src*="exoclick"], iframe[src*="adsterra"], iframe[src*="doubleclick"],
        iframe[src*="googlesyndication"], [data-ad-slot] {
          display: none !important;
          visibility: hidden !important;
          pointer-events: none !important;
        }
      `;
      (document.head || document.documentElement).appendChild(style);
    })();
    """
}
