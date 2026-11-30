import Foundation
import Darwin

@main struct PortableRunner {
    static func main() async {
        let f = SensitiveFilterTests(), t = TransformationTests(), r = RepositoryTests()
        let a = AuditRegressionTests()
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
            ("search-10000", { try await r.testSearchTenThousandItems() }),
            ("short-password-at-symbol", { a.testShortPasswordsWithAtSymbolAreFiltered() }),
            ("windows-newlines", { a.testWindowsLineEndingsStaySingle() }),
            ("legacy-privacy-settings", { try a.testLegacySettingsKeepPrivacyRules() }),
            ("corrupt-settings-fail-closed", { try a.testCorruptSettingsFailClosedAndClampLimits() }),
            ("settings-roundtrip", { try a.testSettingsRoundTrip() }),
            ("empty-clear-orphans", { try await a.testFullClearRemovesOrphansEvenWithEmptyDatabase() }),
            ("conflicting-image-id", { try await a.testConflictingImageIDsDoNotDestroyOriginal() }),
            ("clear-rejects-late-capture", { try await a.testLateCaptureCannotReappearAfterClear() }),
            ("recopy-source-order", { try await a.testRecopyUpdatesSourceWithoutGoingBackInTime() }),
            ("concurrent-storage", { try await a.testConcurrentRepositoriesKeepAttachments() }),
            ("cloud-response-and-payload", { try await a.testCloudResponseUsesSelectedTextAndAuthorization() }),
            ("ollama-response-and-unload", { try await a.testOllamaResponseStaysLocalAndUnloadsModel() }),
            ("ai-error-responses", { await a.testInvalidAndOversizedAIResponsesAreTypedErrors() }),
            ("ai-cancellation", { await a.testCancelledAIRequestRemainsCancelled() }),
            ("ai-whitespace", { a.testAIWhitespaceRejected() })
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
