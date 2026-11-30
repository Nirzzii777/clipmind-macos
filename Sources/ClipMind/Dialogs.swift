import SwiftUI
import ClipCore

struct TransformationView: View {
    @ObservedObject var store: AppStore
    let item: ClipItem
    @Environment(\.dismiss) private var dismiss
    @State private var operation: TextOperation = .trim
    @State private var result = ""
    @State private var busy = false
    @State private var allowed = false
    @State private var error: String?
    @State private var task: Task<Void, Never>?

    private var cloud: Bool { operation.usesAI && store.settings.aiMode == .cloud && item.kind != .image }
    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            HStack {
                Label(item.kind == .image ? "Распознать текст" : "Преобразовать текст", systemImage: item.kind == .image ? "text.viewfinder" : "wand.and.stars")
                    .font(.system(size: 20, weight: .semibold))
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(.plain).accessibilityLabel("Закрыть")
            }
            if item.kind != .image {
                Picker("Действие", selection: $operation) {
                    Section("На этом Mac") { ForEach(TextOperation.allCases.filter { !$0.usesAI }) { Text($0.title).tag($0) } }
                    Section("AI по запросу") { ForEach(TextOperation.allCases.filter(\.usesAI)) { Text($0.title).tag($0) } }
                }.disabled(busy)
                Text(cloud ? "Этот текст будет отправлен: \(store.settings.cloudEndpoint)" : "Исходный текст")
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).textSelection(.enabled)
                ScrollView { Text(item.text ?? "").font(.system(size: 12)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(12) }
                    .frame(height: 130).background(Palette.subtle, in: RoundedRectangle(cornerRadius: 8))
                if cloud {
                    Toggle("Разрешаю отправить этот фрагмент внешнему AI для выбранной операции", isOn: $allowed)
                        .font(.system(size: 11)).toggleStyle(.checkbox).disabled(busy)
                } else if operation.usesAI {
                    Text(store.settings.aiMode == .off ? "Подключи локальную модель или внешний API в настройках AI." : "Запрос уйдёт только в Ollama на этом Mac.")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
            } else {
                Text("OCR выполняется на этом Mac через Apple Vision, без отправки изображения.").font(.system(size: 12)).foregroundStyle(.secondary)
            }
            HStack {
                Text("Результат").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                Spacer()
                if busy { ProgressView().controlSize(.small); Text("Обработка…").font(.system(size: 11)).foregroundStyle(.secondary) }
            }
            TextEditor(text: $result).font(.system(size: 13)).scrollContentBackground(.hidden).padding(8)
                .frame(minHeight: 140).background(Palette.subtle, in: RoundedRectangle(cornerRadius: 8))
                .disabled(busy)
                .accessibilityLabel("Результат преобразования, можно отредактировать")
            if let error { Text(error).font(.system(size: 11)).foregroundStyle(.red).textSelection(.enabled) }
            HStack {
                Text("Оригинал сохранится без изменений").font(.system(size: 10)).foregroundStyle(.tertiary)
                Spacer()
                if busy { Button("Отменить") { task?.cancel(); busy = false; allowed = false } }
                else {
                    Button(item.kind == .image ? "Распознать" : "Выполнить") { run() }
                        .disabled(cloud && !allowed || operation.usesAI && store.settings.aiMode == .off && item.kind != .image)
                }
                Button("Копировать результат") { store.copyResult(result); dismiss() }
                    .buttonStyle(.borderedProminent).disabled(result.isEmpty || busy)
            }
        }.padding(28).frame(width: 690, height: item.kind == .image ? 425 : 620).tint(Palette.accent)
            .onChange(of: operation) { _, _ in result = ""; error = nil; allowed = false }
            .onDisappear { task?.cancel() }
    }
    private func run() {
        error = nil; result = ""; busy = true
        let mode = store.settings.aiMode
        let selectedOperation = operation
        let model = mode == .ollama ? store.settings.ollamaModel : store.settings.cloudModel
        let endpoint = mode == .ollama ? "http://127.0.0.1:11434/api/chat" : store.settings.cloudEndpoint
        let consented = allowed
        task = Task {
            do {
                let output: String
                if item.kind == .image { output = try await store.recognizeText(item) }
                else if !selectedOperation.usesAI { output = selectedOperation.apply(to: item.text ?? "") }
                else {
                    guard !store.demo else { throw ClipError.unavailable("В демонстрации доступны офлайн-преобразования и OCR. Подключение AI выполняется в обычном режиме.") }
                    guard mode != .off, mode != .cloud || consented else { throw ClipError.invalidInput("Разреши отправку выбранного текста.") }
                    let request = AIRequest(content: item.text ?? "", operation: selectedOperation)
                    try request.validate()
                    let provider = HTTPAIProvider(mode: mode, endpoint: endpoint, model: model, apiKey: mode == .cloud ? APIKeychain.read() : "")
                    output = try await provider.complete(request)
                }
                guard !Task.isCancelled else { return }
                result = output
            } catch {
                guard !Task.isCancelled else { return }
                if let urlError = error as? URLError {
                    self.error = urlError.code == .timedOut ? "Модель не ответила за 60 секунд. Попробуй более короткий текст." : "Не удалось подключиться. Проверь сеть, адрес API или запуск Ollama."
                } else { self.error = error.localizedDescription }
            }
            busy = false; allowed = false
        }
    }
}

struct SnippetView: View {
    @ObservedObject var store: AppStore
    let item: ClipItem?
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var collection = ""
    @State private var saving = false
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(item == nil ? "Новый шаблон" : "Добавить в коллекцию").font(.system(size: 21, weight: .semibold))
            if item == nil {
                TextEditor(text: $text).font(.system(size: 13)).frame(height: 180).padding(8)
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.primary.opacity(0.1))).accessibilityLabel("Текст шаблона")
            } else { Text(item?.title ?? "").font(.system(size: 13)).lineLimit(4).foregroundStyle(.secondary) }
            TextField("Коллекция, например «Ответы»", text: $collection).textFieldStyle(.roundedBorder)
            Text("Запись будет закреплена. Название коллекции можно оставить пустым.").font(.system(size: 11)).foregroundStyle(.secondary)
            HStack {
                Spacer(); Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Сохранить") {
                    saving = true
                    Task {
                        if await store.saveSnippet(text: item?.text ?? (item?.kind == .image ? "Изображение" : text), collection: collection, existing: item) { dismiss() }
                        saving = false
                    }
                }.buttonStyle(.borderedProminent).disabled(saving || item == nil && text.isEmpty)
            }
        }.padding(28).frame(width: 520).tint(Palette.accent)
        .onAppear { collection = item?.collection ?? "" }
    }
}

struct ExportView: View {
    @ObservedObject var store: AppStore
    let items: [ClipItem]
    @Environment(\.dismiss) private var dismiss
    @State private var selected = Set<UUID>()
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Экспорт текстовых записей").font(.system(size: 20, weight: .semibold))
            Text("Выбери фрагменты для JSON-файла. Экспорт может содержать личные данные.").font(.system(size: 12)).foregroundStyle(.secondary)
            HStack {
                Button("Выбрать всё") { selected = Set(items.map(\.id)) }
                Button("Снять выбор") { selected = [] }
                Spacer(); Text("Выбрано: \(selected.count)").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            List(items) { item in
                Toggle(isOn: Binding(get: { selected.contains(item.id) }, set: { if $0 { selected.insert(item.id) } else { selected.remove(item.id) } })) {
                    Text(item.title).font(.system(size: 12)).lineLimit(2)
                }.toggleStyle(.checkbox).padding(.vertical, 4)
            }.frame(height: 290)
            HStack {
                Spacer(); Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Сохранить JSON…") { store.export(items.filter { selected.contains($0.id) }) }
                    .buttonStyle(.borderedProminent).disabled(selected.isEmpty)
            }
        }.padding(28).frame(width: 610).tint(Palette.accent)
    }
}
