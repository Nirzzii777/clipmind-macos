import AppKit
import ClipCore
import Darwin

struct PerformanceSnapshot {
    let cpuSeconds: Double
    let footprintMB: Double
    let rssMB: Double
    static func take() -> PerformanceSnapshot {
        var usage = rusage(); getrusage(RUSAGE_SELF, &usage)
        let cpu = Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1_000_000
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return PerformanceSnapshot(cpuSeconds: cpu, footprintMB: status == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0,
                                   rssMB: status == KERN_SUCCESS ? Double(info.resident_size) / 1_048_576 : 0)
    }
}

enum IntegrationChecks {
    @MainActor static func run() async -> Bool {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ClipMind-SelfTest-\(UUID().uuidString)")
        let board = NSPasteboard(name: .init("app.clipmind.selftest.\(UUID().uuidString)"))
        defer { board.releaseGlobally(); try? FileManager.default.removeItem(at: root) }
        do {
            let repo = try ContentRepository(root: root)
            let text = "Проверка буфера: текст, ссылка и изображение"
            let item = ClipItem(kind: .text, text: text, contentHash: ClipItem.hash(Data(text.utf8)))
            try await repo.insert(item)
            guard try await repo.items().first?.text == text else { throw ClipError.database }
            board.clearContents(); board.setString(text, forType: .string)
            guard board.string(forType: .string) == text else { throw ClipError.invalidInput("Pasteboard roundtrip failed") }
            var source = "app.clipmind.fixture"
            let monitor = PasteboardMonitor(pasteboard: board, sourceProvider: { (source, "Тест") })
            var captured: [ClipItem] = []
            monitor.onCapture = { item, _ in captured.append(item) }
            var settings = ClipSettings()
            monitor.configure(settings)
            board.clearContents(); board.setString("До согласия", forType: .string); monitor.poll()
            guard captured.isEmpty else { throw ClipError.invalidInput("Captured before consent") }
            settings.hasConsented = true; monitor.configure(settings)
            for n in 0..<10 { board.clearContents(); board.setString("Тестовое копирование \(n)", forType: .string); monitor.poll() }
            guard captured.count == 10 else { throw ClipError.invalidInput("Lost observed clipboard changes") }
            board.clearContents(); board.setString("Скопировано самим приложением", forType: .string); monitor.suppressOwnChange(); monitor.poll()
            guard captured.count == 10 else { throw ClipError.invalidInput("Own copy recaptured") }
            board.clearContents(); board.setString("123456", forType: .string); monitor.poll()
            guard captured.count == 10 else { throw ClipError.invalidInput("OTP captured") }
            source = settings.excludedApps[0]
            board.clearContents(); board.setString("Из исключённого приложения", forType: .string); monitor.poll()
            guard captured.count == 10 else { throw ClipError.invalidInput("Excluded source captured") }
            source = "app.clipmind.fixture"
            settings.paused = true; monitor.configure(settings)
            board.clearContents(); board.setString("Во время паузы", forType: .string); monitor.poll()
            settings.paused = false; monitor.configure(settings); monitor.poll()
            guard captured.count == 10 else { throw ClipError.invalidInput("Paused item captured after resume") }
            monitor.skipNext = true
            board.clearContents(); board.setString("Пропустить", forType: .string); monitor.poll()
            guard captured.count == 10 else { throw ClipError.invalidInput("Skip-next ignored") }
            monitor.stop()
            let image = NSImage(size: NSSize(width: 32, height: 32))
            image.lockFocus(); NSColor.systemGreen.setFill(); NSBezierPath(rect: NSRect(x: 0, y: 0, width: 32, height: 32)).fill(); image.unlockFocus()
            guard let tiff = image.tiffRepresentation, let png = PasteboardMonitor.normalizedPNG(tiff, limit: 1_048_576) else { throw ClipError.corruptData }
            monitor.configure(settings)
            board.clearContents(); board.setString("Копирование перед быстрым открытием", forType: .string)
            monitor.prepareForPresentation()
            guard captured.count == 11 else { throw ClipError.invalidInput("Latest copy missed before presentation") }
            for policy in ["pause", "clear", "images"] {
                settings.saveImages = true; monitor.configure(settings)
                board.clearContents(); board.setData(png, forType: .png); monitor.poll()
                if policy == "pause" {
                    settings.paused = true; monitor.configure(settings)
                    settings.paused = false; monitor.configure(settings)
                } else if policy == "clear" {
                    monitor.invalidatePendingCaptures()
                } else {
                    settings.saveImages = false; monitor.configure(settings)
                }
                await monitor.waitForPendingCaptures()
                guard captured.count == 11 else { throw ClipError.invalidInput("Pending image survived privacy change: \(policy)") }
            }
            settings.saveImages = true; monitor.configure(settings)
            board.clearContents(); board.setData(png, forType: .png); monitor.poll()
            await monitor.waitForPendingCaptures()
            guard captured.count == 12, captured.last?.kind == .image else { throw ClipError.invalidInput("Image capture did not recover") }
            monitor.stop()

            let ocrImage = NSImage(size: NSSize(width: 640, height: 180))
            ocrImage.lockFocus()
            NSColor.white.setFill(); NSBezierPath(rect: NSRect(x: 0, y: 0, width: 640, height: 180)).fill()
            NSAttributedString(string: "CLIPMIND", attributes: [.font: NSFont.systemFont(ofSize: 54, weight: .semibold), .foregroundColor: NSColor.black])
                .draw(at: NSPoint(x: 28, y: 65))
            ocrImage.unlockFocus()
            guard let ocrTIFF = ocrImage.tiffRepresentation, let ocrPNG = PasteboardMonitor.normalizedPNG(ocrTIFF, limit: 1_048_576) else { throw ClipError.corruptData }
            let recognized = try await OCRService.recognize(ocrPNG)
            guard recognized.localizedCaseInsensitiveContains("clipmind") else { throw ClipError.invalidInput("OCR fixture was not recognized") }
            let cancelledOCR = Task { try await OCRService.recognize(ocrPNG) }
            cancelledOCR.cancel()
            do { _ = try await cancelledOCR.value; throw ClipError.invalidInput("OCR cancellation ignored") }
            catch is CancellationError {}

            let imageItem = ClipItem(kind: .image, contentHash: ClipItem.hash(png))
            try await repo.insert(imageItem, imageData: png)
            guard let saved = try await repo.items().first(where: { $0.kind == .image }), try await repo.imageData(for: saved) == png else { throw ClipError.corruptData }
            try await repo.clear()
            guard try await repo.count() == 0, try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("Images").path).isEmpty else { throw ClipError.storage }
            print("SELF-TEST PASS: consent, 10 observed copies, own-copy suppression, OTP filter, excluded source, pause/resume, skip-next, immediate presentation capture, pending-image privacy cancellation, image recovery, OCR and cancellation, SQLite, private pasteboard, payload roundtrip, complete deletion.")
            return true
        } catch { print("SELF-TEST FAIL: \(error.localizedDescription)"); return false }
    }
}
