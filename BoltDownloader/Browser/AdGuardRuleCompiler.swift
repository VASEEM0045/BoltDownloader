import Foundation
import WebKit

@MainActor
public final class AdGuardRuleCompiler {
    public static let shared = AdGuardRuleCompiler()
    private static let ruleIdentifier = "com.vntm.bolt.adguard.core.v1"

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
}
