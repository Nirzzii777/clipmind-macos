import Foundation
import CryptoKit

public enum ClipKind: String, Codable, CaseIterable, Sendable {
    case text, url, image
    public var title: String {
        switch self { case .text: return "Текст"; case .url: return "Ссылки"; case .image: return "Изображения" }
    }
    public var icon: String {
        switch self { case .text: return "text.alignleft"; case .url: return "link"; case .image: return "photo" }
    }
}

public struct ClipItem: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var kind: ClipKind
    public var text: String?
    public var payloadName: String?
    public var contentHash: String
    public var capturedAt: Date
    public var sourceBundleID: String?
    public var sourceName: String?
    public var pinned: Bool
    public var collection: String
    public var byteCount: Int

    public init(id: UUID = UUID(), kind: ClipKind, text: String? = nil, payloadName: String? = nil,
                contentHash: String, capturedAt: Date = Date(), sourceBundleID: String? = nil,
                sourceName: String? = nil, pinned: Bool = false, collection: String = "", byteCount: Int = 0) {
        self.id = id; self.kind = kind; self.text = text; self.payloadName = payloadName
        self.contentHash = contentHash; self.capturedAt = capturedAt
        self.sourceBundleID = sourceBundleID; self.sourceName = sourceName
        self.pinned = pinned; self.collection = collection; self.byteCount = byteCount
    }
    public var title: String {
        if kind == .image { return "Изображение" }
        return String((text ?? "").split(whereSeparator: \.isNewline).first.map(String.init)?.prefix(120) ?? "")
    }
    public static func hash(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
    public static func kind(for text: String) -> ClipKind {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.contains(where: \.isWhitespace), let u = URL(string: trimmed),
              ["https", "http", "mailto"].contains(u.scheme?.lowercased() ?? "") else { return .text }
        return .url
    }
}

public enum Shortcut: String, CaseIterable, Codable, Sendable {
    case controlOptionV, optionV, controlV, commandShiftV
    public var title: String {
        switch self { case .controlOptionV: return "⌃⌥V"; case .optionV: return "⌥V"; case .controlV: return "⌃V"; case .commandShiftV: return "⇧⌘V" }
    }
    public var note: String {
        switch self {
        case .controlOptionV: return "Если сочетание занято другим приложением, выбери другое."
        case .optionV: return "Заменит ввод символа на некоторых раскладках и команды отдельных приложений."
        case .controlV: return "Заменит прокрутку на страницу в текстовых редакторах и команды терминала."
        case .commandShiftV: return "Может заменить вставку без форматирования в других приложениях."
        }
    }
}

public enum AIMode: String, Codable, CaseIterable, Sendable {
    case off, ollama, cloud
    public var title: String {
        switch self { case .off: return "Без AI"; case .ollama: return "Ollama на этом Mac"; case .cloud: return "Внешний API" }
    }
}

public struct ClipSettings: Codable, Equatable, Sendable {
    public var hasConsented = false
    public var paused = false
    public var saveImages = true
    public var filterSecrets = true
    public var maxItems = 1000
    public var retentionDays = 30
    public var maxImageMB = 10
    public var shortcut: Shortcut = .controlOptionV
    public var launchAtLogin = true
    public var excludedApps = ["com.agilebits.onepassword7", "com.1password.1password", "com.bitwarden.desktop", "com.apple.keychainaccess", "org.keepassxc.keepassxc", "com.apple.Passwords"]
    public var aiMode: AIMode = .off
    public var ollamaModel = ""
    public var cloudEndpoint = "https://api.openai.com/v1/chat/completions"
    public var cloudModel = ""
    public init() {}

    private enum CodingKeys: String, CodingKey {
        case hasConsented, paused, saveImages, filterSecrets, maxItems, retentionDays, maxImageMB
        case shortcut, launchAtLogin, excludedApps, aiMode, ollamaModel, cloudEndpoint, cloudModel
    }

    // Missing keys from older versions keep their defaults without erasing consent,
    // exclusions or pause. Invalid privacy fields fail closed instead of enabling capture.
    public init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        hasConsented = (try? c.decode(Bool.self, forKey: .hasConsented)) ?? false
        paused = (try? c.decode(Bool.self, forKey: .paused)) ?? paused
        saveImages = (try? c.decode(Bool.self, forKey: .saveImages)) ?? saveImages
        filterSecrets = (try? c.decode(Bool.self, forKey: .filterSecrets)) ?? filterSecrets
        maxItems = min(10000, max(100, (try? c.decode(Int.self, forKey: .maxItems)) ?? maxItems))
        retentionDays = min(365, max(1, (try? c.decode(Int.self, forKey: .retentionDays)) ?? retentionDays))
        maxImageMB = min(50, max(1, (try? c.decode(Int.self, forKey: .maxImageMB)) ?? maxImageMB))
        shortcut = (try? c.decode(Shortcut.self, forKey: .shortcut)) ?? shortcut
        launchAtLogin = (try? c.decode(Bool.self, forKey: .launchAtLogin)) ?? launchAtLogin
        if c.contains(.excludedApps) {
            if let apps = try? c.decode([String].self, forKey: .excludedApps) {
                var seen = Set<String>()
                excludedApps = apps.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty && seen.insert($0).inserted }
            } else { paused = true }
        }
        if c.contains(.paused), (try? c.decode(Bool.self, forKey: .paused)) == nil { paused = true }
        if c.contains(.filterSecrets), (try? c.decode(Bool.self, forKey: .filterSecrets)) == nil { paused = true }
        aiMode = (try? c.decode(AIMode.self, forKey: .aiMode)) ?? .off
        ollamaModel = (try? c.decode(String.self, forKey: .ollamaModel)) ?? ollamaModel
        cloudEndpoint = (try? c.decode(String.self, forKey: .cloudEndpoint)) ?? cloudEndpoint
        cloudModel = (try? c.decode(String.self, forKey: .cloudModel)) ?? cloudModel
    }
}

public enum ClipError: LocalizedError, Sendable {
    case database, storage, corruptData, unavailable(String), invalidInput(String)
    public var errorDescription: String? {
        switch self {
        case .database: return "Не удалось прочитать или сохранить историю. Проверь свободное место и доступ к папке приложения."
        case .storage: return "Не удалось сохранить файл. Проверь свободное место на диске."
        case .corruptData: return "Файл изображения недоступен. Запись можно удалить и скопировать изображение заново."
        case .unavailable(let message), .invalidInput(let message): return message
        }
    }
}

public struct HistoryQuery: Sendable {
    public var search: String
    public var kind: ClipKind?
    public var pinnedOnly: Bool
    public var collection: String?
    public init(search: String = "", kind: ClipKind? = nil, pinnedOnly: Bool = false, collection: String? = nil) {
        self.search = search; self.kind = kind; self.pinnedOnly = pinnedOnly; self.collection = collection
    }
}
