import Foundation
import Darwin

@main struct PortableRunner {
    static func main() async {
        let f = SensitiveFilterTests(), t = TransformationTests(), r = RepositoryTests()
        let checks: [(String, () async throws -> Void)] = [
            ("concealed-types", { f.testRejectsConcealedAndTransientTypes() }),
            ("otp-password", { f.testRejectsOTPsAndLabelledPasswords() }),
            ("token-key-filter", { f.testRejectsSyntheticProviderTokensAndPrivateKeys() }),
            ("safe-text", { f.testAllowsNormalRussianTextAndURLs() }),
            ("url-classification", { f.testClassifiesLinksWithoutOpeningThem() }),
            ("whitespace", { t.testWhitespacePreservesParagraphs() }),
            ("deduplicate-lines", { t.testDuplicateLinesPreserveOrder() }),
            ("unicode-case", { t.testUnicodeCaseConversion() }),
            ("ai-validation", { t.testAIValidationRejectsSecretsAndLargeInput() }),
            ("disabled-ai", { await t.testDisabledProviderDoesNotMakeNetworkRequest() }),
            ("local-host-only", { await t.testLocalProviderRejectsRemoteHostBeforeNetworking() }),
            ("cloud-https", { await t.testCloudRequiresHTTPSBeforeNetworking() }),
            ("restart-persistence", { try await r.testPersistenceAcrossRepositoryInstances() }),
            ("dedup-preserves-pin", { try await r.testDedupPreservesPinAndCollection() }),
            ("unicode-search", { try await r.testUnicodeSearchAndCombinedFilters() }),
            ("retention", { try await r.testRetentionAndCountNeverDeletePins() }),
            ("payload-cleanup", { try await r.testImageDeletionAndCrashOrphanCleanup() }),
            ("history-clear", { try await r.testClearRecentAndFullClear() }),
            ("selective-export", { try await r.testSelectiveExportContainsOnlyRequestedText() }),
            ("small-previews-full-export", { try await r.testPreviewsStaySmallAndExportAndPinKeepFullContent() }),
            ("null-roundtrip", { try await r.testEmbeddedNullTextRoundtrip() }),
            ("search-10000", { try await r.testSearchTenThousandItems() })
        ]
        for (name, check) in checks {
            let before = PortableAssertions.failures
            do { try await check() } catch { PortableAssertions.failures += 1; print("FAIL \(name): \(error)") }
            if before == PortableAssertions.failures { print("PASS \(name)") }
        }
        print("CORE CHECKS: \(checks.count) cases, \(PortableAssertions.failures) failures")
        exit(PortableAssertions.failures == 0 ? 0 : 1)
    }
}
