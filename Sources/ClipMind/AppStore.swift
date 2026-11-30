import AppKit
import SwiftUI
import ClipCore
import ServiceManagement

enum LibrarySection: String, CaseIterable, Identifiable {
    case history, favorites
    var id: String { rawValue }
    var title: String { self == .history ? "История" : "Избранное" }
    var icon: String { self == .history ? "clock.arrow.circlepath" : "pin" }
}

@MainActor
final class AppStore: ObservableObject {
    @Published var settings: ClipSettings { didSet { settingsChanged(oldValue) } }
    @Published var items: [ClipItem] = []
    @Published var collections: [String] = []
    @Published var totalCount = 0
    @Published var selectedID: UUID? { didSet { if oldValue != selectedID { loadSelection() } } }
    @Published private var selectedFullItem: ClipItem?
    @Published var selectedImage: NSImage?
    @Published var search = "" { didSet { scheduleRefresh() } }
    @Published var section: LibrarySection = .history { didSet { collection = nil; scheduleRefresh() } }
    @Published var kind: ClipKind? { didSet { scheduleRefresh() } }
    @Published var collection: String? { didSet { scheduleRefresh() } }
    @Published var showSettings = false
    @Published var errorMessage: String?
    @Published var toast: String?
    @Published var isLoading = false
    @Published var shortcutAvailable = true
    @Published var loginStatus = ""
    @Published var loginNeedsApproval = false
    @Published var transformItem: ClipItem?
    @Published var exportItems: [ClipItem]?
    @Published var editorItem: ClipItem?
    @Published var creatingSnippet = false
    @Published var isClearing = false
    let monitor = PasteboardMonitor()
    let shortcut = GlobalShortcut()
    let repository: ContentRepository?
    let demo: Bool
    var onOpen: (() -> Void)?
    var onHide: (() -> Void)?
    var presentationVisible = false
    private var refreshTask: Task<Void, Never>?
    private var imageTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?
    private var retentionTimer: Timer?
    private let defaults: UserDefaults
    private var historyGeneration: UInt64 = 0
    private var refreshGeneration: UInt64 = 0
    private var pendingCaptureNotice: String?

    init(demo: Bool = false) {
        self.demo = demo
        defaults = demo ? UserDefaults(suiteName: "app.clipmind.preview")! : .standard
        if !demo, let data = defaults.data(forKey: "settings.v1"), let saved = try? JSONDecoder().decode(ClipSettings.self, from: data) {
            settings = saved
        } else { settings = ClipSettings() }
        let root = demo ? FileManager.default.temporaryDirectory.appendingPathComponent("ClipMind-Demo-\(ProcessInfo.processInfo.processIdentifier)") :
            FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("ClipMind", isDirectory: true)
        do { repository = try ContentRepository(root: root) }
        catch { repository = nil; errorMessage = error.localizedDescription }
        monitor.onCapture = { [weak self] item, data in self?.capture(item, image: data) }
        monitor.onNotice = { [weak self] message in
            guard let self else { return }
            if self.presentationVisible { self.notify(message) }
            else { self.pendingCaptureNotice = message }
        }
        shortcut.onOpen = { [weak self] in self?.onOpen?() }
        if demo {
            settings.hasConsented = true
            Task { await seedDemo() }
        } else {
            shortcutAvailable = shortcut.register(settings.shortcut)
            if repository != nil { monitor.configure(settings) }
            updateLoginStatus()
            configureRetention()
            Task {
                do { if let repository { try await repository.prune(settings: settings) } }
                catch { errorMessage = error.localizedDescription }
            }
        }
    }

    var selected: ClipItem? { selectedFullItem?.id == selectedID ? selectedFullItem : nil }
    var recording: Bool { settings.hasConsented && !settings.paused && repository != nil && !demo }
    var statusTitle: String {
        if demo { return "Демонстрация" }
        if !settings.hasConsented { return "Запись выключена" }
        return recording ? "Запись включена" : "Запись на паузе"
    }
    func consent() {
        settings.hasConsented = true
        if settings.launchAtLogin { setLoginItem(true) }
        notify("Готово. Скопируй что-нибудь через ⌘C")
    }
    func togglePause() {
        if !settings.hasConsented { onOpen?(); return }
        settings.paused.toggle()
    }
    private func settingsChanged(_ previous: ClipSettings) {
        guard !demo else { return }
        if let data = try? JSONEncoder().encode(settings) { defaults.set(data, forKey: "settings.v1") }
        if repository != nil { monitor.configure(settings) }
        configureRetention()
        if previous.shortcut != settings.shortcut { shortcutAvailable = shortcut.register(settings.shortcut) }
        if previous.maxItems != settings.maxItems || previous.retentionDays != settings.retentionDays {
            Task {
                do { try await repository?.prune(settings: settings); await refresh() }
                catch { errorMessage = error.localizedDescription }
            }
        }
    }
    private func configureRetention() {
        guard !demo, settings.hasConsented, repository != nil, retentionTimer == nil else { return }
        let timer = Timer(timeInterval: 3600, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                do { try await self.repository?.prune(settings: self.settings); if self.presentationVisible { await self.refresh() } }
                catch { self.errorMessage = error.localizedDescription }
            }
        }
        timer.tolerance = 600
        RunLoop.main.add(timer, forMode: .common); retentionTimer = timer
    }
    func setLoginItem(_ enabled: Bool) {
        guard !demo else { return }
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
        } catch { errorMessage = "Не удалось изменить автозапуск. Проверь «Системные настройки → Основные → Объекты входа»." }
        updateLoginStatus()
    }
    func updateLoginStatus() {
        let status = SMAppService.mainApp.status
        loginNeedsApproval = status == .requiresApproval
        if settings.hasConsented {
            let enabled = status == .enabled || status == .requiresApproval
            if settings.launchAtLogin != enabled { settings.launchAtLogin = enabled }
        }
        switch status {
        case .enabled: loginStatus = "Включён"
        case .requiresApproval: loginStatus = "Разреши в системных настройках «Объекты входа»"
        case .notRegistered: loginStatus = "Выключен"
        case .notFound: loginStatus = "Открой собранное приложение .app"
        @unknown default: loginStatus = "Проверь системные настройки"
        }
    }
    func openLoginSettings() { SMAppService.openSystemSettingsLoginItems() }

    private func requiredRepository() throws -> ContentRepository {
        guard let repository else { throw ClipError.database }
        return repository
    }

    private func capture(_ item: ClipItem, image: Data?) {
        guard !isClearing else { return }
        let generation = historyGeneration
        Task {
            do {
                guard generation == historyGeneration, !isClearing else { return }
                let repository = try requiredRepository()
                try await repository.insert(item, imageData: image, captureGeneration: generation)
                guard generation == historyGeneration else { return }
                try await repository.prune(settings: settings)
                if presentationVisible { await refresh() }
            } catch { errorMessage = error.localizedDescription }
        }
    }
    func showPresentation() {
        presentationVisible = true
        if let message = pendingCaptureNotice { pendingCaptureNotice = nil; notify(message) }
        Task { await refresh() }
    }
    func releasePresentation() {
        presentationVisible = false
        refreshGeneration &+= 1
        refreshTask?.cancel(); imageTask?.cancel()
        selectedImage = nil; selectedFullItem = nil; items = []; selectedID = nil; collections = []
        transformItem = nil; exportItems = nil; editorItem = nil; creatingSnippet = false
        toastTask?.cancel(); toast = nil; isLoading = false
    }
    private func scheduleRefresh() {
        guard presentationVisible else { return }
        refreshTask?.cancel()
        refreshTask = Task {
            do { try await Task.sleep(nanoseconds: 120_000_000) } catch { return }
            await refresh()
        }
    }
    func refresh() async {
        guard let repository, presentationVisible else { return }
        refreshGeneration &+= 1
        let generation = refreshGeneration
        isLoading = items.isEmpty
        let query = HistoryQuery(search: search, kind: kind, pinnedOnly: section == .favorites, collection: collection)
        do {
            let result = try await repository.items(query, previews: true)
            let count = try await repository.count()
            let groups = try await repository.collections()
            guard !Task.isCancelled, presentationVisible, generation == refreshGeneration,
                  search == query.search, kind == query.kind, (section == .favorites) == query.pinnedOnly, collection == query.collection else { return }
            items = result; totalCount = count; collections = groups
            if !result.contains(where: { $0.id == selectedID }) { selectedID = result.first?.id }
            else { loadSelection(preserveImage: true) }
        } catch { errorMessage = error.localizedDescription }
        isLoading = false
    }
    private func loadSelection(preserveImage: Bool = false) {
        imageTask?.cancel()
        let previousPayload = preserveImage ? selectedFullItem?.payloadName : nil
        if !preserveImage { selectedImage = nil; selectedFullItem = nil }
        guard let id = selectedID, let repository else { return }
        imageTask = Task {
            do {
                guard let item = try await repository.item(id), !Task.isCancelled, selectedID == id else { return }
                selectedFullItem = item
                guard item.kind == .image else { return }
                if previousPayload == item.payloadName, selectedImage != nil { return }
                let data = try await repository.imageData(for: item)
                guard !Task.isCancelled, selectedID == item.id else { return }
                selectedImage = NSImage(data: data)
            } catch { errorMessage = error.localizedDescription }
        }
    }
    func moveSelection(_ delta: Int) {
        guard !items.isEmpty else { return }
        let current = items.firstIndex { $0.id == selectedID } ?? (delta > 0 ? -1 : items.count)
        selectedID = items[min(max(0, current + delta), items.count - 1)].id
    }
    func copy(_ item: ClipItem, close: Bool = true) {
        Task {
            do {
                guard let item = try await repository?.item(item.id) else { throw ClipError.database }
                if item.kind == .image {
                    guard let data = try await repository?.imageData(for: item) else { throw ClipError.corruptData }
                    NSPasteboard.general.clearContents(); NSPasteboard.general.setData(data, forType: .png)
                } else {
                    NSPasteboard.general.clearContents(); NSPasteboard.general.setString(item.text ?? "", forType: .string)
                }
                monitor.suppressOwnChange()
                if close { onHide?() } else { notify("Скопировано. Вставить — ⌘V") }
            } catch { errorMessage = error.localizedDescription }
        }
    }
    func copyResult(_ text: String) {
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string)
        monitor.suppressOwnChange(); notify("Результат скопирован")
    }
    func togglePin(_ item: ClipItem) {
        var changed = item; changed.pinned.toggle()
        Task {
            do { try await requiredRepository().update(changed); await refresh() }
            catch { errorMessage = error.localizedDescription }
        }
    }
    func saveSnippet(text: String, collection: String, existing: ClipItem?) async -> Bool {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, text.utf8.count <= 512_000 else {
            errorMessage = "Введи текст шаблона до 512 КБ."; return false
        }
        guard !SensitiveFilter().rejects(text: text) else { errorMessage = "Шаблон похож на пароль или секрет."; return false }
        do {
            let repository = try requiredRepository()
            if var existing {
                existing.collection = String(collection.prefix(80)); existing.pinned = true
                try await repository.update(existing)
            } else {
                let item = ClipItem(kind: ClipItem.kind(for: text), text: text, contentHash: ClipItem.hash(Data(text.utf8)), pinned: true,
                                    collection: String(collection.prefix(80)), byteCount: text.utf8.count)
                try await repository.insert(item)
                // Existing matching text should also become a pinned snippet.
                if var match = try await repository.item(withHash: item.contentHash) {
                    match.pinned = true; match.collection = item.collection; try await repository.update(match)
                }
            }
            await refresh(); return true
        } catch { errorMessage = error.localizedDescription; return false }
    }
    func delete(_ item: ClipItem) {
        Task {
            do { try await requiredRepository().delete(item.id); await refresh() }
            catch { errorMessage = error.localizedDescription }
        }
    }
    func clear(since: Date? = nil) {
        guard !isClearing else { return }
        isClearing = true
        historyGeneration &+= 1
        let generation = historyGeneration
        monitor.invalidatePendingCaptures()
        Task {
            do {
                try await requiredRepository().clear(since: since, invalidatingCapturesBefore: generation)
                monitor.suppressOwnChange(); await refresh(); notify("История очищена")
            }
            catch { errorMessage = error.localizedDescription }
            isClearing = false
        }
    }
    func export(_ selected: [ClipItem]) {
        guard let repository else { return }
        let panel = NSSavePanel(); panel.allowedContentTypes = [.json]; panel.nameFieldStringValue = "ClipMind-snippets.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            do {
                let data = try await repository.export(selected)
                try await Task.detached(priority: .utility) { try data.write(to: url, options: .atomic) }.value
                exportItems = nil; notify("Выбранные записи экспортированы")
            } catch { errorMessage = "Не удалось экспортировать записи. Проверь доступ к выбранной папке." }
        }
    }
    func notify(_ message: String) {
        // Avoid waking a hidden SwiftUI window for routine capture notices.
        guard presentationVisible else { return }
        toastTask?.cancel(); toast = message
        toastTask = Task {
            do { try await Task.sleep(nanoseconds: 3_000_000_000) } catch { return }
            toast = nil
        }
    }
    func addExcludedApp() {
        let panel = NSOpenPanel(); panel.allowedContentTypes = [.applicationBundle]; panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.canChooseDirectories = false; panel.canChooseFiles = true
        guard panel.runModal() == .OK, let url = panel.url, let bundle = Bundle(url: url)?.bundleIdentifier else { return }
        if !settings.excludedApps.contains(bundle) { settings.excludedApps.append(bundle) }
    }
    func recognizeText(_ item: ClipItem) async throws -> String {
        guard let data = try await repository?.imageData(for: item) else { throw ClipError.corruptData }
        return try await OCRService.recognize(data)
    }
    private func seedDemo() async {
        let demoItems: [(String, String, Bool, String)] = [
            ("Привет! Спасибо за обратную связь. Всё посмотрю и вернусь с ответом сегодня.", "Telegram", true, "Ответы"),
            ("https://developer.apple.com/design/human-interface-guidelines", "Safari", false, ""),
            ("Хорошие идеи не теряются.\nСкопируй сейчас — найди, когда понадобится.\n\nПлан на сегодня:\n• Подготовить макеты\n• Собрать обратную связь\n• Отправить обновление команде", "Заметки", false, ""),
            ("Спасибо, получил. Вернусь с ответом чуть позже.", "Mail", true, "Ответы"),
            ("Лёгкий, быстрый и всегда под рукой.", "Заметки", false, ""),
            ("https://www.figma.com/community", "Safari", false, "")
        ]
        for (index, row) in demoItems.enumerated() {
            let item = ClipItem(kind: ClipItem.kind(for: row.0), text: row.0, contentHash: ClipItem.hash(Data(row.0.utf8)),
                                capturedAt: Date().addingTimeInterval(-Double(index + 1) * 180), sourceName: row.1, pinned: row.2,
                                collection: row.3, byteCount: row.0.utf8.count)
            try? await repository?.insert(item)
        }
        await refresh()
    }
}
