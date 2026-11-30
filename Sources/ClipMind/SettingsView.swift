import SwiftUI
import ClipCore
import ServiceManagement

struct OnboardingView: View {
    @ObservedObject var store: AppStore
    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            Image(systemName: "square.on.square.fill").font(.system(size: 43, weight: .medium)).foregroundStyle(.white)
                .frame(width: 92, height: 92).background(Palette.accent.gradient, in: RoundedRectangle(cornerRadius: 26))
                .shadow(color: Palette.accent.opacity(0.18), radius: 25, y: 10)
            Text("Скопировал. Нашёл. Вставил.").font(.system(size: 29, weight: .semibold, design: .rounded)).padding(.top, 28)
            Text("Твой супербуфер для Mac").font(.system(size: 16)).foregroundStyle(.secondary).padding(.top, 10)
            VStack(alignment: .leading, spacing: 20) {
                feature("clock.arrow.circlepath", "Текст, ссылки и картинки", "История сохраняется на этом Mac. Открыть — \(store.settings.shortcut.title).")
                feature("leaf", "Лёгкий и всегда рядом", "Работает в строке меню. Закрытие окна не завершает приложение.")
                feature("lock.shield", "Контроль у тебя", "Пауза, исключения и фильтр секретов. AI выключен по умолчанию.")
            }.frame(width: 485).padding(.top, 33)
            Toggle("Запускать при входе в macOS", isOn: $store.settings.launchAtLogin)
                .toggleStyle(.checkbox).font(.system(size: 12)).padding(.top, 28)
            Button { store.consent() } label: {
                Text("Включить историю буфера").font(.system(size: 13, weight: .semibold)).padding(.horizontal, 35).padding(.vertical, 9)
            }.buttonStyle(.borderedProminent).controlSize(.large).padding(.top, 20).disabled(store.repository == nil)
            Text("Включая историю, ты разрешаешь сохранять новое скопированное.\nФильтры не распознают все секреты. Запись можно приостановить в любой момент.")
                .font(.system(size: 10)).foregroundStyle(.tertiary).multilineTextAlignment(.center).lineSpacing(4).padding(.top, 15)
            Spacer()
        }.frame(maxWidth: .infinity, maxHeight: .infinity).padding(.top, 28)
    }
    private func feature(_ icon: String, _ title: String, _ subtitle: String) -> some View {
        HStack(alignment: .top, spacing: 15) {
            Image(systemName: icon).font(.system(size: 20, weight: .light)).foregroundStyle(Palette.accent).frame(width: 27)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.system(size: 13, weight: .medium))
                Text(subtitle).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct SettingsView: View {
    @ObservedObject var store: AppStore
    @State private var key = ""
    @State private var bundleID = ""
    @State private var tab = 0
    @State private var confirmDelete = false
    @State private var keyMessage: String?
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button { store.showSettings = false } label: { Image(systemName: "chevron.left").frame(width: 25, height: 25) }
                    .buttonStyle(.plain).accessibilityLabel("Назад к истории")
                Text("Настройки").font(.system(size: 21, weight: .semibold))
                Spacer()
                Text("ClipMind \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev")")
                    .font(.system(size: 11)).foregroundStyle(.tertiary)
            }.padding(.horizontal, 30).padding(.top, 44).padding(.bottom, 22)
            TabView(selection: $tab) {
                general.tabItem { Label("Основные", systemImage: "slider.horizontal.3") }.tag(0)
                privacy.tabItem { Label("Приватность", systemImage: "lock.shield") }.tag(1)
                ai.tabItem { Label("AI", systemImage: "wand.and.stars") }.tag(2)
            }.padding(.horizontal, 28).padding(.bottom, 22)
        }
    }
    private var general: some View {
        Form {
            Section("Всегда под рукой") {
                Toggle("Запускать при входе в macOS", isOn: Binding(get: { store.settings.launchAtLogin }, set: { store.setLoginItem($0) }))
                LabeledContent("Статус автозапуска", value: store.loginStatus)
                if store.loginNeedsApproval { Button("Открыть «Объекты входа»") { store.openLoginSettings() } }
                Text("Приложение остаётся в строке меню после закрытия окна. Завершить его можно через меню ClipMind.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Быстрый вызов") {
                Picker("Открыть супербуфер", selection: $store.settings.shortcut) {
                    ForEach(Shortcut.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Text(store.settings.shortcut.note).font(.caption).foregroundStyle(.secondary)
                if !store.shortcutAvailable {
                    Label("Сочетание занято. Выбери другое или открывай ClipMind через строку меню.", systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(.orange)
                }
            }
            Section("Хранение") {
                Stepper("Обычных записей: \(store.settings.maxItems)", value: $store.settings.maxItems, in: 100...10000, step: 100)
                Picker("Хранить историю", selection: $store.settings.retentionDays) {
                    ForEach([1, 7, 14, 30, 90, 365], id: \.self) { Text("\($0) дн.").tag($0) }
                }
                Toggle("Сохранять изображения", isOn: $store.settings.saveImages)
                Stepper("Максимум на изображение: \(store.settings.maxImageMB) МБ", value: $store.settings.maxImageMB, in: 1...50)
                Text("Закреплённые шаблоны не удаляются по сроку и лимиту. Изображения ограничены также 16 млн пикселей. Новые лимиты применяются к новым изображениям.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.formStyle(.grouped)
    }
    private var privacy: some View {
        Form {
            Section("Запись") {
                Toggle("Пауза / инкогнито", isOn: $store.settings.paused)
                Button("Пропустить следующее копирование") {
                    store.monitor.skipNext = true; store.notify("Следующее копирование не сохранится")
                }
                Toggle("Пропускать возможные пароли, коды и ключи", isOn: $store.settings.filterSecrets)
                Text("Эвристики могут ошибаться. Приватные типы буфера всегда пропускаются. Источник определяется по активному приложению и иногда может быть неточным.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Не сохранять из этих приложений") {
                ForEach(store.settings.excludedApps, id: \.self) { id in
                    HStack {
                        Text(id).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                        Spacer()
                        Button { store.settings.excludedApps.removeAll { $0 == id } } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless).accessibilityLabel("Убрать \(id) из исключений")
                    }
                }
                HStack {
                    TextField("Bundle ID приложения", text: $bundleID).textFieldStyle(.roundedBorder)
                    Button("Добавить") {
                        let id = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !id.isEmpty && !store.settings.excludedApps.contains(id) { store.settings.excludedApps.append(id) }
                        bundleID = ""
                    }.disabled(bundleID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Button("Выбрать .app…") { store.addExcludedApp() }
                }
            }
            Section("Твои данные") {
                Text("История: ~/Library/Application Support/ClipMind. Хранится локально, без отдельного шифрования базы. Для защиты диска используй FileVault.")
                    .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                HStack {
                    Button("Экспорт записей…") {
                        Task {
                            do { store.exportItems = try await store.repository?.items(previews: true).filter { $0.kind != .image } ?? [] }
                            catch { store.errorMessage = error.localizedDescription }
                        }
                    }
                    Button("Удалить всю историю…", role: .destructive) { confirmDelete = true }
                }
            }
        }.formStyle(.grouped)
        .confirmationDialog("Удалить все записи, включая избранное и файлы изображений?", isPresented: $confirmDelete) {
            Button("Удалить всё", role: .destructive) { store.clear() }
        }
    }
    private var ai: some View {
        Form {
            Section("Преобразования по запросу") {
                Picker("Режим", selection: $store.settings.aiMode) {
                    ForEach(AIMode.allCases, id: \.self) { Text($0.title).tag($0) }
                }.disabled(store.demo)
                Text("Без AI доступны очистка пробелов, удаление повторов строк, смена регистра и OCR. Никаких фоновых запросов и отправки истории.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if store.settings.aiMode == .ollama {
                Section("Ollama") {
                    TextField("Название установленной модели", text: $store.settings.ollamaModel)
                    Text("Адрес: http://127.0.0.1:11434/api/chat. Установи и запусти Ollama отдельно. Модель загружается по запросу; после ответа ClipMind просит выгрузить её из памяти.")
                        .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    Text("Работа модели потребляет CPU и память. Для самого лёгкого режима оставь AI выключенным.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if store.settings.aiMode == .cloud {
                Section("Совместимый с OpenAI Chat Completions API") {
                    TextField("HTTPS endpoint", text: $store.settings.cloudEndpoint)
                    TextField("Название модели", text: $store.settings.cloudModel)
                    SecureField("Ключ API", text: $key)
                    HStack {
                        Button("Сохранить ключ в Связку ключей") {
                            do { try APIKeychain.save(key.trimmingCharacters(in: .whitespacesAndNewlines)); key = ""; keyMessage = "Ключ сохранён" }
                            catch { store.errorMessage = error.localizedDescription }
                        }.disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        Button("Удалить ключ", role: .destructive) {
                            do { try APIKeychain.save(""); key = ""; keyMessage = "Ключ удалён" }
                            catch { store.errorMessage = error.localizedDescription }
                        }
                    }
                    if let keyMessage { Text(keyMessage).font(.caption).foregroundStyle(Palette.accent) }
                    Text("Перед каждым запросом ты увидишь отправляемый фрагмент и подтвердить отправку нужно будет отдельно. Запрос может тарифицироваться провайдером.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }.formStyle(.grouped)
    }
}
