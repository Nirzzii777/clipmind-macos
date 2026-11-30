import AppKit
import SwiftUI
import ClipCore
import Combine

@main
struct ClipMindApp {
    @MainActor static func main() {
        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)
        if CommandLine.arguments.contains("--self-test") {
            Task { exit(await IntegrationChecks.run() ? 0 : 1) }
            application.run()
            return
        }
        let delegate = AppDelegate()
        application.delegate = delegate
        withExtendedLifetime(delegate) { application.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private var store: AppStore!
    private var statusItem: NSStatusItem!
    private var window: NSPanel?
    private var keyHandler: Any?
    private var previousApp: NSRunningApplication?
    private var menuShowing = false
    private var benchmarkMonitor: PasteboardMonitor?
    private var statusObservation: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMainMenu()
        let demo = CommandLine.arguments.contains("--demo") || CommandLine.arguments.contains("--benchmark")
        if demo, CommandLine.arguments.contains("--dark") { NSApp.appearance = NSAppearance(named: .darkAqua) }
        if demo, CommandLine.arguments.contains("--light") { NSApp.appearance = NSAppearance(named: .aqua) }
        store = AppStore(demo: demo)
        store.onOpen = { [weak self] in self?.toggleWindow() }
        store.onHide = { [weak self] in self?.hideWindow() }
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "square.on.square", accessibilityDescription: "ClipMind — супербуфер")
        statusItem.button?.target = self; statusItem.button?.action = #selector(statusClicked)
        statusItem.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        statusItem.button?.toolTip = "ClipMind · \(store.settings.shortcut.title)"
        statusObservation = store.$settings.receive(on: RunLoop.main).sink { [weak self] settings in
            guard let self else { return }
            let paused = !settings.hasConsented || settings.paused || self.store.repository == nil
            self.statusItem.button?.image = NSImage(systemSymbolName: paused ? "pause.rectangle" : "square.on.square", accessibilityDescription: "ClipMind — \(self.store.statusTitle)")
            self.statusItem.button?.toolTip = "ClipMind · \(self.store.statusTitle) · \(settings.shortcut.title)"
        }
        keyHandler = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.handleKey(event)
        }
        if CommandLine.arguments.contains("--benchmark") {
            showWindow()
            let board = NSPasteboard(name: .init("app.clipmind.benchmark.\(ProcessInfo.processInfo.processIdentifier)"))
            let monitor = PasteboardMonitor(pasteboard: board)
            var settings = ClipSettings(); settings.hasConsented = true
            monitor.configure(settings); benchmarkMonitor = monitor
            Task {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                hideWindow()
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                let start = PerformanceSnapshot.take()
                try? await Task.sleep(nanoseconds: 12_000_000_000)
                let end = PerformanceSnapshot.take()
                let cpu = (end.cpuSeconds - start.cpuSeconds) / 12 * 100
                print(String(format: "BENCHMARK idle_cpu=%.3f%% physical_memory=%.1fMiB rss=%.1fMiB interval=12s private_pasteboard=true", cpu, end.footprintMB, end.rssMB))
                monitor.stop(); board.releaseGlobally(); NSApp.terminate(nil)
            }
        } else if !CommandLine.arguments.contains("--background"), !store.settings.hasConsented || demo || CommandLine.arguments.contains("--show") {
            showWindow()
        }
        if demo, let index = CommandLine.arguments.firstIndex(of: "--snapshot"), CommandLine.arguments.indices.contains(index + 1) {
            let path = CommandLine.arguments[index + 1]
            Task {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                if let view = window?.contentView, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                    view.cacheDisplay(in: view.bounds, to: bitmap)
                    if let data = bitmap.representation(using: .png, properties: [:]) {
                        do { try data.write(to: URL(fileURLWithPath: path)); print("SNAPSHOT \(path)") }
                        catch { print("SNAPSHOT FAILED") }
                    }
                }
                NSApp.terminate(nil)
            }
        }
    }

    private func installMainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem(); main.addItem(appItem)
        let appMenu = NSMenu(); appItem.submenu = appMenu
        appMenu.addItem(withTitle: "Скрыть ClipMind", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Завершить ClipMind", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let editItem = NSMenuItem(); main.addItem(editItem)
        let edit = NSMenu(title: "Правка"); editItem.submenu = edit
        for (title, action, key) in [("Отменить", "undo:", "z"), ("Вырезать", "cut:", "x"), ("Копировать", "copy:", "c"), ("Вставить", "paste:", "v"), ("Выбрать всё", "selectAll:", "a")] {
            edit.addItem(withTitle: title, action: Selector(action), keyEquivalent: key)
        }
        NSApp.mainMenu = main
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow(); return true
    }
    func applicationDidBecomeActive(_ notification: Notification) {
        if let store, !store.demo { store.updateLoginStatus() }
    }

    private func createWindow() -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 1040, height: 680),
                            styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        panel.title = "ClipMind"
        panel.titleVisibility = .hidden; panel.titlebarAppearsTransparent = true
        panel.isFloatingPanel = true; panel.level = .floating
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false; panel.isReleasedWhenClosed = false
        panel.minSize = NSSize(width: 940, height: 620)
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.delegate = self
        panel.contentView = NSHostingView(rootView: LibraryView(store: store))
        panel.center()
        return panel
    }
    private func showWindow() {
        // Flush the latest copy while its source app is still frontmost.
        if !store.demo { store.monitor.prepareForPresentation() }
        if NSWorkspace.shared.frontmostApplication?.bundleIdentifier != Bundle.main.bundleIdentifier {
            previousApp = NSWorkspace.shared.frontmostApplication
        }
        if window == nil { window = createWindow() }
        store.showPresentation()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        NotificationCenter.default.post(name: .clipMindFocusSearch, object: nil)
    }
    private func hideWindow(restoreFocus: Bool = true) {
        window?.orderOut(nil)
        store.releasePresentation()
        // Release the entire SwiftUI view tree and its image/text caches in the background.
        window?.contentView = nil; window?.delegate = nil; window = nil
        if restoreFocus { previousApp?.activate(options: []) }
        previousApp = nil
    }
    private func toggleWindow() {
        if window?.isVisible == true, window?.isKeyWindow == true { hideWindow() }
        else { showWindow() }
    }
    @objc private func statusClicked() {
        if NSApp.currentEvent?.type == .rightMouseUp { showMenu() }
        else { toggleWindow() }
    }
    private func showMenu() {
        menuShowing = true
        let menu = NSMenu()
        menu.delegate = self
        let title = NSMenuItem(title: store.statusTitle, action: nil, keyEquivalent: ""); title.isEnabled = false; menu.addItem(title)
        menu.addItem(.separator())
        addMenu(menu, "Открыть супербуфер  \(store.settings.shortcut.title)", #selector(openFromMenu))
        addMenu(menu, store.settings.paused ? "Возобновить запись" : "Приостановить запись", #selector(pauseFromMenu))
        addMenu(menu, "Пропустить следующее копирование", #selector(skipFromMenu))
        addMenu(menu, "Настройки…", #selector(settingsFromMenu))
        menu.addItem(.separator())
        addMenu(menu, "Завершить ClipMind", #selector(quitFromMenu))
        statusItem.menu = menu; statusItem.button?.performClick(nil); statusItem.menu = nil
        menuShowing = false
    }
    private func addMenu(_ menu: NSMenu, _ title: String, _ action: Selector) {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: ""); item.target = self; menu.addItem(item)
    }
    @objc private func openFromMenu() { showWindow() }
    @objc private func pauseFromMenu() { store.togglePause() }
    @objc private func skipFromMenu() { store.monitor.skipNext = true }
    @objc private func settingsFromMenu() { store.showSettings = true; store.updateLoginStatus(); showWindow() }
    @objc private func quitFromMenu() { NSApp.terminate(nil) }

    private func handleKey(_ event: NSEvent) -> NSEvent? {
        guard window?.isKeyWindow == true, window?.attachedSheet == nil, NSApp.modalWindow == nil else { return event }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags.contains(.command), event.charactersIgnoringModifiers == "," { store.showSettings = true; store.updateLoginStatus(); return nil }
        if event.keyCode == 53 {
            if store.showSettings { store.showSettings = false }
            else { hideWindow() }
            return nil
        }
        guard store.settings.hasConsented, !store.showSettings, store.transformItem == nil, !store.creatingSnippet,
              store.editorItem == nil, store.exportItems == nil else { return event }
        if flags.contains(.command), event.charactersIgnoringModifiers == "f" {
            NotificationCenter.default.post(name: .clipMindFocusSearch, object: nil); return nil
        }
        // Preserve composition in input methods and modified navigation shortcuts.
        if let editor = window?.firstResponder as? NSTextView, editor.hasMarkedText() { return event }
        guard flags.intersection([.command, .control, .option, .shift]).isEmpty else { return event }
        if event.keyCode == 125 { store.moveSelection(1); return nil }
        if event.keyCode == 126 { store.moveSelection(-1); return nil }
        if [36, 76].contains(event.keyCode), let selected = store.selected { store.copy(selected); return nil }
        return event
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool { hideWindow(); return false }
    func windowDidResignKey(_ notification: Notification) {
        guard !menuShowing, !store.showSettings, window?.attachedSheet == nil, NSApp.modalWindow == nil,
              store.transformItem == nil, !store.creatingSnippet, store.editorItem == nil, store.exportItems == nil else { return }
        // Delay through AppKit's responder transition, so sheets and menus can attach first.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.window?.isKeyWindow == false, self.window?.attachedSheet == nil, NSApp.modalWindow == nil, !self.menuShowing else { return }
            self.hideWindow(restoreFocus: false)
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationWillTerminate(_ notification: Notification) {
        store.monitor.stop()
        if let keyHandler { NSEvent.removeMonitor(keyHandler) }
        if store.demo, let root = store.repository?.root { try? FileManager.default.removeItem(at: root) }
    }
}
