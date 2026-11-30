#if !PORTABLE_TESTS
import XCTest
#else
import Foundation
#endif
import Foundation
@testable import ClipCore

final class SensitiveFilterTests: XCTestCase {
    private let filter = SensitiveFilter()
    func testRejectsConcealedAndTransientTypes() {
        XCTAssertTrue(filter.rejects(types: ["org.nspasteboard.ConcealedType"]))
        XCTAssertTrue(filter.rejects(types: ["org.nspasteboard.TransientType"]))
        XCTAssertFalse(filter.rejects(types: ["public.utf8-plain-text", "public.png"]))
    }
    func testRejectsOTPsAndLabelledPasswords() {
        for value in ["123456", "Код: 873421", "password = example-secret", "api_key: synthetic-value"] {
            XCTAssertTrue(filter.rejects(text: value), "Should reject synthetic secret fixture")
        }
    }
    func testRejectsSyntheticProviderTokensAndPrivateKeys() {
        for value in ["sk-" + String(repeating: "a", count: 40), "ghp_" + String(repeating: "b", count: 36),
                      "-----BEGIN OPENSSH PRIVATE KEY-----\nfixture\n-----END OPENSSH PRIVATE KEY-----", "RandomMix27!sample"] {
            XCTAssertTrue(filter.rejects(text: value))
        }
    }
    func testAllowsNormalRussianTextAndURLs() {
        for value in ["Спасибо, получил! Вернусь с ответом позже.", "https://example.com/a?query=hello", "hello@example.com", "2026-12-01"] {
            XCTAssertFalse(filter.rejects(text: value))
        }
    }
    func testClassifiesLinksWithoutOpeningThem() {
        XCTAssertEqual(ClipItem.kind(for: "https://example.com"), .url)
        XCTAssertEqual(ClipItem.kind(for: "mailto:hello@example.com"), .url)
        XCTAssertEqual(ClipItem.kind(for: "https://example.com is a link"), .text)
        XCTAssertEqual(ClipItem.kind(for: "javascript:alert(1)"), .text)
    }
}

private actor FixtureTransport: AIHTTPTransport {
    let response: AIHTTPResponse
    private(set) var requests: [URLRequest] = []
    private(set) var limits: [Int] = []
    init(data: Data, status: Int = 200) { response = AIHTTPResponse(data: data, statusCode: status) }
    func send(_ request: URLRequest, limit: Int) async throws -> AIHTTPResponse {
        requests.append(request); limits.append(limit)
        return response
    }
}

private struct CancelledTransport: AIHTTPTransport {
    func send(_ request: URLRequest, limit: Int) async throws -> AIHTTPResponse { throw CancellationError() }
}

final class AuditRegressionTests: XCTestCase {
    private func root() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("ClipMind-Audit-\(UUID().uuidString)") }

    func testShortPasswordsWithAtSymbolAreFiltered() {
        XCTAssertTrue(SensitiveFilter().rejects(text: "P@ssw0rd!"))
        XCTAssertTrue(SensitiveFilter().rejects(text: "Aa1!Bb2?"))
        XCTAssertFalse(SensitiveFilter().rejects(text: "Hello123@example.com"))
    }
    func testWindowsLineEndingsStaySingle() {
        XCTAssertEqual(TextOperation.trim.apply(to: " a \r\n\r\n b "), "a\n\nb")
        XCTAssertEqual(TextOperation.lines.apply(to: "a\r\nb\r\na"), "a\nb")
    }
    func testLegacySettingsKeepPrivacyRules() throws {
        let data = Data(#"{"hasConsented":true,"paused":true,"excludedApps":["app.private"],"maxItems":400}"#.utf8)
        let settings = try JSONDecoder().decode(ClipSettings.self, from: data)
        XCTAssertTrue(settings.hasConsented); XCTAssertTrue(settings.paused)
        XCTAssertEqual(settings.excludedApps, ["app.private"])
        XCTAssertEqual(settings.maxItems, 400); XCTAssertEqual(settings.aiMode, .off)
        XCTAssertTrue(settings.filterSecrets)
    }
    func testCorruptSettingsFailClosedAndClampLimits() throws {
        let data = Data(#"{"hasConsented":true,"paused":"invalid","excludedApps":42,"maxItems":-1,"retentionDays":0,"maxImageMB":99999,"aiMode":"future-provider"}"#.utf8)
        let settings = try JSONDecoder().decode(ClipSettings.self, from: data)
        XCTAssertTrue(settings.paused); XCTAssertTrue(settings.filterSecrets)
        XCTAssertEqual(settings.maxItems, 100); XCTAssertEqual(settings.retentionDays, 1)
        XCTAssertEqual(settings.maxImageMB, 50); XCTAssertEqual(settings.aiMode, .off)
        XCTAssertFalse(settings.excludedApps.isEmpty)
    }
    func testSettingsRoundTrip() throws {
        var original = ClipSettings()
        original.hasConsented = true; original.paused = true; original.aiMode = .cloud
        original.cloudModel = "fixture-model"; original.shortcut = .optionV
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(ClipSettings.self, from: data)
        XCTAssertEqual(decoded, original)
    }
    func testFullClearRemovesOrphansEvenWithEmptyDatabase() async throws {
        let directory = root(); defer { try? FileManager.default.removeItem(at: directory) }
        let repo = try ContentRepository(root: directory)
        try Data("orphan".utf8).write(to: directory.appendingPathComponent("Images/orphan.png"))
        try await repo.clear()
        let files = try FileManager.default.contentsOfDirectory(atPath: directory.appendingPathComponent("Images").path)
        XCTAssertTrue(files.isEmpty)
    }
    func testConflictingImageIDsDoNotDestroyOriginal() async throws {
        let directory = root(); defer { try? FileManager.default.removeItem(at: directory) }
        let repo = try ContentRepository(root: directory)
        let a = Data("image-A".utf8), b = Data("image-B".utf8)
        let original = ClipItem(kind: .image, contentHash: ClipItem.hash(a))
        try await repo.insert(original, imageData: a)
        let conflict = ClipItem(id: original.id, kind: .image, contentHash: ClipItem.hash(b))
        do { try await repo.insert(conflict, imageData: b); XCTFail("Conflicting ID accepted") } catch {}
        guard let saved = try await repo.item(original.id) else { XCTFail("Original missing"); return }
        let data = try await repo.imageData(for: saved)
        XCTAssertEqual(data, a)
        let files = try FileManager.default.contentsOfDirectory(atPath: directory.appendingPathComponent("Images").path)
        XCTAssertEqual(files.count, 1)
    }
    func testLateCaptureCannotReappearAfterClear() async throws {
        let directory = root(); defer { try? FileManager.default.removeItem(at: directory) }
        let repo = try ContentRepository(root: directory)
        let text = "Старая отложенная запись"
        let item = ClipItem(kind: .text, text: text, contentHash: ClipItem.hash(Data(text.utf8)))
        try await repo.clear(invalidatingCapturesBefore: 1)
        try await repo.insert(item, captureGeneration: 0)
        let before = try await repo.count()
        XCTAssertEqual(before, 0)
        try await repo.insert(item, captureGeneration: 1)
        let after = try await repo.count()
        XCTAssertEqual(after, 1)
    }
    func testRecopyUpdatesSourceWithoutGoingBackInTime() async throws {
        let directory = root(); defer { try? FileManager.default.removeItem(at: directory) }
        let repo = try ContentRepository(root: directory)
        let text = "Одинаковый фрагмент", hash = ClipItem.hash(Data("Одинаковый фрагмент".utf8))
        let first = ClipItem(kind: .text, text: text, contentHash: hash, capturedAt: Date(timeIntervalSince1970: 10), sourceName: "OldApp", pinned: true, collection: "Ответы")
        try await repo.insert(first)
        try await repo.insert(ClipItem(kind: .text, text: text, contentHash: hash, capturedAt: Date(timeIntervalSince1970: 30), sourceName: "NewApp"))
        try await repo.insert(ClipItem(kind: .text, text: text, contentHash: hash, capturedAt: Date(timeIntervalSince1970: 20), sourceName: "LateApp"))
        let item = try await repo.item(first.id)
        XCTAssertEqual(item?.sourceName, "NewApp"); XCTAssertEqual(item?.capturedAt, Date(timeIntervalSince1970: 30))
        XCTAssertEqual(item?.collection, "Ответы"); XCTAssertEqual(item?.pinned, true)
        let searched = try await repo.items(HistoryQuery(search: "newapp"))
        XCTAssertEqual(searched.count, 1)
    }
    func testConcurrentRepositoriesKeepAttachments() async throws {
        let directory = root(); defer { try? FileManager.default.removeItem(at: directory) }
        let repo = try ContentRepository(root: directory)
        try await withThrowingTaskGroup(of: Void.self) { group in
            for n in 0..<12 {
                group.addTask {
                    let other = try ContentRepository(root: directory)
                    let data = Data("fixture-image-\(n)".utf8)
                    try await other.insert(ClipItem(kind: .image, contentHash: ClipItem.hash(data)), imageData: data)
                }
            }
            try await group.waitForAll()
        }
        let images = try await repo.items()
        XCTAssertEqual(images.count, 12)
        for item in images {
            let data = try await repo.imageData(for: item)
            XCTAssertEqual(ClipItem.hash(data), item.contentHash)
        }
    }
    func testCloudResponseUsesSelectedTextAndAuthorization() async throws {
        let transport = FixtureTransport(data: Data(#"{"choices":[{"message":{"content":"Исправленный текст"}}]}"#.utf8))
        let provider = HTTPAIProvider(mode: .cloud, endpoint: "https://example.invalid/chat", model: "fixture", apiKey: "fixture-key", transport: transport)
        let source = "Только выбранный фрагмент."
        let output = try await provider.complete(AIRequest(content: source, operation: .fix))
        XCTAssertEqual(output, "Исправленный текст")
        let requests = await transport.requests, limits = await transport.limits
        XCTAssertEqual(requests.count, 1); XCTAssertEqual(limits, [2_000_000])
        guard let request = requests.first, let data = request.httpBody,
              let body = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let messages = body["messages"] as? [[String: String]] else { XCTFail("Missing request"); return }
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture-key")
        XCTAssertEqual(messages.count, 2); XCTAssertEqual(messages[1]["content"], source)
        XCTAssertEqual(messages[1]["role"], "user")
    }
    func testOllamaResponseStaysLocalAndUnloadsModel() async throws {
        let transport = FixtureTransport(data: Data(#"{"message":{"content":"Local result"}}"#.utf8))
        let provider = HTTPAIProvider(mode: .ollama, endpoint: "http://127.0.0.1:11434/api/chat", model: "fixture", apiKey: "must-not-be-sent", transport: transport)
        let output = try await provider.complete(AIRequest(content: "Обычный текст.", operation: .shorten))
        XCTAssertEqual(output, "Local result")
        let requests = await transport.requests
        guard let request = requests.first, let data = request.httpBody,
              let body = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { XCTFail("Missing request"); return }
        XCTAssertEqual(body["keep_alive"] as? String, "0s")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), nil)
    }
    func testInvalidAndOversizedAIResponsesAreTypedErrors() async {
        let fixtures = [(Data("not-json".utf8), 200), (Data(repeating: 32, count: 2_000_001), 200), (Data(), 429)]
        for (data, status) in fixtures {
            let provider = HTTPAIProvider(mode: .cloud, endpoint: "https://example.invalid/chat", model: "fixture", apiKey: "fixture", transport: FixtureTransport(data: data, status: status))
            do { _ = try await provider.complete(AIRequest(content: "Обычный текст.", operation: .fix)); XCTFail("Bad response accepted") }
            catch { XCTAssertTrue(error is ClipError) }
        }
    }
    func testCancelledAIRequestRemainsCancelled() async {
        let provider = HTTPAIProvider(mode: .cloud, endpoint: "https://example.invalid/chat", model: "fixture", apiKey: "fixture", transport: CancelledTransport())
        do { _ = try await provider.complete(AIRequest(content: "Обычный текст.", operation: .fix)); XCTFail("Expected cancellation") }
        catch { XCTAssertTrue(error is CancellationError) }
    }
    func testAIWhitespaceRejected() { XCTAssertThrowsError(try AIRequest(content: " \n\t ", operation: .fix).validate()) }
}

final class TransformationTests: XCTestCase {
    func testWhitespacePreservesParagraphs() {
        XCTAssertEqual(TextOperation.trim.apply(to: "  привет   мир \n\n  текст\tтут  "), "привет мир\n\nтекст тут")
    }
    func testDuplicateLinesPreserveOrder() {
        XCTAssertEqual(TextOperation.lines.apply(to: "один\nдва\nодин\nтри"), "один\nдва\nтри")
    }
    func testUnicodeCaseConversion() {
        XCTAssertEqual(TextOperation.upper.apply(to: "Привет"), "ПРИВЕТ")
        XCTAssertEqual(TextOperation.lower.apply(to: "ТЕКСТ"), "текст")
    }
    func testAIValidationRejectsSecretsAndLargeInput() {
        XCTAssertThrowsError(try AIRequest(content: "password: fixture", operation: .fix).validate())
        XCTAssertThrowsError(try AIRequest(content: String(repeating: "я", count: 20000), operation: .fix).validate())
        XCTAssertNoThrow(try AIRequest(content: "Исправь этот обычный текст.", operation: .fix).validate())
    }
    func testDisabledProviderDoesNotMakeNetworkRequest() async {
        let provider = HTTPAIProvider(mode: .off, endpoint: "https://example.invalid", model: "")
        do { _ = try await provider.complete(AIRequest(content: "fixture text", operation: .fix)); XCTFail("Expected rejection") }
        catch { XCTAssertTrue(error is ClipError) }
    }
    func testLocalProviderRejectsRemoteHostBeforeNetworking() async {
        let provider = HTTPAIProvider(mode: .ollama, endpoint: "http://example.invalid/api/chat", model: "fixture")
        do { _ = try await provider.complete(AIRequest(content: "fixture text", operation: .fix)); XCTFail("Expected rejection") }
        catch { XCTAssertTrue(error is ClipError) }
    }
    func testCloudRequiresHTTPSBeforeNetworking() async {
        let provider = HTTPAIProvider(mode: .cloud, endpoint: "http://example.invalid/api", model: "fixture", apiKey: "fixture")
        do { _ = try await provider.complete(AIRequest(content: "fixture text", operation: .fix)); XCTFail("Expected rejection") }
        catch { XCTAssertTrue(error is ClipError) }
    }
}

final class RepositoryTests: XCTestCase {
    private func temporaryRoot() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("ClipMind-Test-\(UUID().uuidString)")
    }
    private func clip(_ text: String, date: Date = Date(), pinned: Bool = false, collection: String = "") -> ClipItem {
        ClipItem(kind: ClipItem.kind(for: text), text: text, contentHash: ClipItem.hash(Data(text.utf8)), capturedAt: date,
                 sourceName: "Тест", pinned: pinned, collection: collection, byteCount: text.utf8.count)
    }
    func testPersistenceAcrossRepositoryInstances() async throws {
        let root = temporaryRoot(); defer { try? FileManager.default.removeItem(at: root) }
        let first = try ContentRepository(root: root)
        let item = clip("Сохранено после перезапуска")
        try await first.insert(item)
        let reopened = try ContentRepository(root: root)
        let items = try await reopened.items()
        XCTAssertEqual(items.first?.id, item.id)
        XCTAssertEqual(items.first?.text, item.text)
    }
    func testDedupPreservesPinAndCollection() async throws {
        let root = temporaryRoot(); defer { try? FileManager.default.removeItem(at: root) }
        let repo = try ContentRepository(root: root)
        let first = clip("Шаблон ответа", pinned: true, collection: "Ответы")
        try await repo.insert(first)
        try await repo.insert(clip("Шаблон ответа", date: Date().addingTimeInterval(10)))
        let items = try await repo.items()
        XCTAssertEqual(items.count, 1); XCTAssertEqual(items[0].id, first.id)
        XCTAssertTrue(items[0].pinned); XCTAssertEqual(items[0].collection, "Ответы")
        XCTAssertGreaterThan(items[0].capturedAt, first.capturedAt)
    }
    func testUnicodeSearchAndCombinedFilters() async throws {
        let root = temporaryRoot(); defer { try? FileManager.default.removeItem(at: root) }
        let repo = try ContentRepository(root: root)
        try await repo.insert(clip("Привет команде", pinned: true, collection: "Ответы"))
        try await repo.insert(clip("https://example.com/docs"))
        let russian = try await repo.items(HistoryQuery(search: "ПРИВЕТ", pinnedOnly: true, collection: "Ответы"))
        let links = try await repo.items(HistoryQuery(kind: .url))
        let groups = try await repo.collections()
        XCTAssertEqual(russian.count, 1); XCTAssertEqual(links.count, 1); XCTAssertEqual(groups, ["Ответы"])
        let injection = try await repo.items(HistoryQuery(search: "' OR 1=1 --"))
        XCTAssertTrue(injection.isEmpty)
    }
    func testRetentionAndCountNeverDeletePins() async throws {
        let root = temporaryRoot(); defer { try? FileManager.default.removeItem(at: root) }
        let repo = try ContentRepository(root: root)
        let now = Date()
        try await repo.insert(clip("Старый шаблон", date: now.addingTimeInterval(-100 * 86400), pinned: true))
        try await repo.insert(clip("Старая запись", date: now.addingTimeInterval(-100 * 86400)))
        for n in 0..<4 { try await repo.insert(clip("Новая запись \(n)", date: now.addingTimeInterval(Double(n)))) }
        var settings = ClipSettings(); settings.maxItems = 2; settings.retentionDays = 30
        try await repo.prune(settings: settings, now: now)
        let result = try await repo.items()
        XCTAssertEqual(result.count, 3); XCTAssertEqual(result.filter(\.pinned).count, 1)
        XCTAssertFalse(result.contains { $0.text == "Старая запись" })
    }
    func testImageDeletionAndCrashOrphanCleanup() async throws {
        let root = temporaryRoot(); defer { try? FileManager.default.removeItem(at: root) }
        let repo = try ContentRepository(root: root)
        let data = Data([1, 2, 3, 4])
        let image = ClipItem(kind: .image, contentHash: ClipItem.hash(data))
        try await repo.insert(image, imageData: data)
        let saved = try await repo.items().first!
        let savedData = try await repo.imageData(for: saved)
        XCTAssertEqual(savedData, data)
        let orphan = root.appendingPathComponent("Images/orphan.png")
        try data.write(to: orphan)
        _ = try ContentRepository(root: root)
        XCTAssertFalse(FileManager.default.fileExists(atPath: orphan.path))
        try await repo.delete(saved.id)
        let files = try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("Images").path)
        XCTAssertTrue(files.isEmpty)
    }
    func testClearRecentAndFullClear() async throws {
        let root = temporaryRoot(); defer { try? FileManager.default.removeItem(at: root) }
        let repo = try ContentRepository(root: root)
        let now = Date()
        try await repo.insert(clip("Вчера", date: now.addingTimeInterval(-86400)))
        try await repo.insert(clip("Сейчас", date: now, pinned: true))
        try await repo.clear(since: now.addingTimeInterval(-3600))
        let recent = try await repo.items()
        XCTAssertEqual(recent.map(\.text), ["Вчера"])
        try await repo.clear()
        let count = try await repo.count()
        XCTAssertEqual(count, 0)
    }
    func testSelectiveExportContainsOnlyRequestedText() async throws {
        let root = temporaryRoot(); defer { try? FileManager.default.removeItem(at: root) }
        let repo = try ContentRepository(root: root)
        let selected = clip("Выбранный шаблон")
        try await repo.insert(selected); try await repo.insert(clip("Не выбран"))
        let data = try await repo.export([selected, ClipItem(kind: .image, contentHash: "fixture")])
        let object = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        let items = object["items"] as! [[String: Any]]
        XCTAssertEqual(items.count, 1); XCTAssertEqual(items[0]["text"] as? String, selected.text)
    }
    func testPreviewsStaySmallAndExportAndPinKeepFullContent() async throws {
        let root = temporaryRoot(); defer { try? FileManager.default.removeItem(at: root) }
        let repo = try ContentRepository(root: root)
        let text = String(repeating: "Длинный текст. ", count: 1000) + "ПоисковыйХвост"
        let full = clip(text)
        try await repo.insert(full)
        var preview = try await repo.items(previews: true)[0]
        XCTAssertLessThan(preview.text!.count, 400)
        preview.pinned = true; preview.collection = "Длинное"
        try await repo.update(preview)
        let found = try await repo.items(HistoryQuery(search: "поисковыйхвост"))
        XCTAssertEqual(found.count, 1); XCTAssertEqual(found.first?.text, text)
        let data = try await repo.export([preview])
        let object = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        let exported = object["items"] as! [[String: Any]]
        XCTAssertEqual(exported[0]["text"] as? String, text)
    }
    func testEmbeddedNullTextRoundtrip() async throws {
        let root = temporaryRoot(); defer { try? FileManager.default.removeItem(at: root) }
        let repo = try ContentRepository(root: root)
        let original = clip("До\0после")
        try await repo.insert(original)
        let loaded = try await repo.item(original.id)
        XCTAssertEqual(loaded?.text, original.text)
    }
    func testSearchTenThousandItems() async throws {
        let root = temporaryRoot(); defer { try? FileManager.default.removeItem(at: root) }
        let repo = try ContentRepository(root: root)
        for n in 0..<10000 { try await repo.insert(clip("Синтетическая запись номер \(n)")) }
        let start = Date()
        let result = try await repo.items(HistoryQuery(search: "номер 9999"))
        let elapsed = Date().timeIntervalSince(start)
        XCTAssertEqual(result.count, 1)
        XCTAssertLessThan(elapsed, 2, "Search over 10,000 rows must stay responsive")
        print(String(format: "PERFORMANCE search_10000=%.4fs", elapsed))
    }
}
