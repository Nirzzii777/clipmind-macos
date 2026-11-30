#if !PORTABLE_TESTS
import XCTest
#else
import Foundation
#endif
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
