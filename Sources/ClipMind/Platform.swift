import AppKit
import Carbon
import ClipCore
import ImageIO
import UniformTypeIdentifiers
import Security
import ServiceManagement

@MainActor
final class GlobalShortcut {
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    var onOpen: (() -> Void)?

    init() {
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, userData in
            guard let userData, let event else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            let result = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard result == noErr, id.signature == 0x434C4950 else { return OSStatus(eventNotHandledErr) }
            let shortcut = Unmanaged<GlobalShortcut>.fromOpaque(userData).takeUnretainedValue()
            MainActor.assumeIsolated { shortcut.onOpen?() }
            return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }
    func register(_ shortcut: Shortcut) -> Bool {
        if let hotKey { UnregisterEventHotKey(hotKey); self.hotKey = nil }
        let flags: UInt32
        switch shortcut {
        case .controlOptionV: flags = UInt32(controlKey | optionKey)
        case .optionV: flags = UInt32(optionKey)
        case .controlV: flags = UInt32(controlKey)
        case .commandShiftV: flags = UInt32(cmdKey | shiftKey)
        }
        return RegisterEventHotKey(UInt32(kVK_ANSI_V), flags, EventHotKeyID(signature: 0x434C4950, id: 1),
                                   GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &hotKey) == noErr
    }
    deinit {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let handler { RemoveEventHandler(handler) }
    }
}

enum APIKeychain {
    private static let service = "app.clipmind.api"
    static func read() -> String {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecAttrAccount as String: "provider", kSecReturnData as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
        var value: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &value) == errSecSuccess, let data = value as? Data else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }
    static func save(_ value: String) throws {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecAttrAccount as String: "provider"]
        if value.isEmpty {
            let status = SecItemDelete(query as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw ClipError.unavailable("Не удалось удалить ключ из Связки ключей.") }
            return
        }
        let data = Data(value.utf8)
        let update = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if update == errSecItemNotFound {
            var item = query; item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw ClipError.unavailable("Не удалось сохранить ключ в Связке ключей.") }
        } else if update != errSecSuccess { throw ClipError.unavailable("Не удалось обновить ключ в Связке ключей.") }
    }
}

@MainActor
final class PasteboardMonitor {
    private let pasteboard: NSPasteboard
    private var timer: Timer?
    private var lastChange: Int
    private var lastActivity = Date.distantPast
    private var currentInterval: TimeInterval = 0
    private var observation: NSObjectProtocol?
    private var wakeObservation: NSObjectProtocol?
    private var inFlight = 0
    private var captureEpoch: UInt64 = 0
    private var pendingWaiters: [CheckedContinuation<Void, Never>] = []
    private let sourceProvider: () -> (String?, String?)
    private(set) var settings = ClipSettings()
    var skipNext = false
    var onCapture: ((ClipItem, Data?) -> Void)?
    var onNotice: ((String) -> Void)?

    init(pasteboard: NSPasteboard = .general, sourceProvider: @escaping () -> (String?, String?) = {
        let app = NSWorkspace.shared.frontmostApplication
        return (app?.bundleIdentifier, app?.localizedName)
    }) {
        self.sourceProvider = sourceProvider
        self.pasteboard = pasteboard; self.lastChange = pasteboard.changeCount
        observation = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.stop() }
        }
        wakeObservation = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self { self.configure(self.settings) } }
        }
    }
    func configure(_ settings: ClipSettings) {
        if self.settings.hasConsented != settings.hasConsented || self.settings.paused != settings.paused ||
            self.settings.saveImages != settings.saveImages || self.settings.filterSecrets != settings.filterSecrets ||
            self.settings.excludedApps != settings.excludedApps || self.settings.maxImageMB != settings.maxImageMB {
            invalidatePendingCaptures()
        }
        self.settings = settings
        if !settings.hasConsented || settings.paused { stop(); lastChange = pasteboard.changeCount; return }
        if timer == nil { lastChange = pasteboard.changeCount; schedule(interval: 0.9) }
    }
    private func schedule(interval: TimeInterval) {
        timer?.invalidate(); currentInterval = interval
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        timer.tolerance = interval * 0.2
        RunLoop.main.add(timer, forMode: .common); self.timer = timer
    }
    func stop() { timer?.invalidate(); timer = nil; invalidatePendingCaptures() }
    func invalidatePendingCaptures() { captureEpoch &+= 1; lastChange = pasteboard.changeCount }
    func prepareForPresentation() { poll() }
    func waitForPendingCaptures() async {
        if inFlight == 0 { return }
        await withCheckedContinuation { pendingWaiters.append($0) }
    }
    func suppressOwnChange() { lastChange = pasteboard.changeCount }
    func poll() {
        guard settings.hasConsented, !settings.paused else { return }
        let count = pasteboard.changeCount
        guard count != lastChange else {
            if currentInterval < 0.9 && Date().timeIntervalSince(lastActivity) > 12 { schedule(interval: 0.9) }
            return
        }
        lastChange = count; lastActivity = Date()
        if currentInterval != 0.3 { schedule(interval: 0.3) }
        if skipNext { skipNext = false; onNotice?("Копирование пропущено"); return }
        let (bundle, source) = sourceProvider()
        guard bundle != Bundle.main.bundleIdentifier, !settings.excludedApps.contains(bundle ?? "") else { return }
        let filter = SensitiveFilter()
        let types = pasteboard.types?.map(\.rawValue) ?? []
        // Concealed and transient data is never captured, even with text heuristics disabled.
        guard !filter.rejects(types: types) else { onNotice?("Приватное содержимое пропущено"); return }
        let captured = Date()
        if settings.saveImages, types.contains(NSPasteboard.PasteboardType.png.rawValue) || types.contains(NSPasteboard.PasteboardType.tiff.rawValue) {
            guard inFlight < 2 else { onNotice?("Обработка изображения ещё не завершена"); return }
            guard let data = pasteboard.data(forType: .png) ?? pasteboard.data(forType: .tiff), pasteboard.changeCount == count else { return }
            let limit = max(1, settings.maxImageMB) * 1024 * 1024
            guard data.count <= limit else { onNotice?("Изображение больше лимита \(settings.maxImageMB) МБ"); return }
            inFlight += 1
            let epoch = captureEpoch
            Task {
                defer {
                    inFlight -= 1
                    if inFlight == 0 {
                        let waiters = pendingWaiters; pendingWaiters.removeAll()
                        for waiter in waiters { waiter.resume() }
                    }
                }
                let result = await Task.detached(priority: .utility) { Self.normalizedPNG(data, limit: limit) }.value
                // Recheck privacy settings after the background conversion.
                guard epoch == captureEpoch, self.settings.hasConsented, !self.settings.paused,
                      self.settings.saveImages, !self.settings.excludedApps.contains(bundle ?? "") else { return }
                guard let result else { onNotice?("Изображение слишком большое или не поддерживается"); return }
                let item = ClipItem(kind: .image, contentHash: ClipItem.hash(result), capturedAt: captured,
                                    sourceBundleID: bundle, sourceName: source, byteCount: result.count)
                onCapture?(item, result)
            }
        } else if let text = pasteboard.string(forType: .string) ?? pasteboard.string(forType: .URL), pasteboard.changeCount == count {
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            guard text.utf8.count <= 512_000 else { onNotice?("Текст больше лимита 512 КБ"); return }
            if settings.filterSecrets && filter.rejects(text: text) { onNotice?("Возможный секрет пропущен"); return }
            let item = ClipItem(kind: ClipItem.kind(for: text), text: text, contentHash: ClipItem.hash(Data(text.utf8)), capturedAt: captured,
                                sourceBundleID: bundle, sourceName: source, byteCount: text.utf8.count)
            onCapture?(item, nil)
        }
    }

    nonisolated static func normalizedPNG(_ data: Data, limit: Int) -> Data? {
        autoreleasepool {
            guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? Int,
                  let height = properties[kCGImagePropertyPixelHeight] as? Int,
                  width > 0, height > 0, width <= 12_000, height <= 12_000, width * height <= 16_000_000,
                  let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
            let output = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else { return nil }
            CGImageDestinationAddImage(destination, image, nil)
            guard CGImageDestinationFinalize(destination), output.length <= limit else { return nil }
            return output as Data
        }
    }
    deinit {
        timer?.invalidate()
        if let observation { NSWorkspace.shared.notificationCenter.removeObserver(observation) }
        if let wakeObservation { NSWorkspace.shared.notificationCenter.removeObserver(wakeObservation) }
    }
}
