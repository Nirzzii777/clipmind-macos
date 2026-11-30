import SwiftUI
import ClipCore

enum Palette {
    static let accent = Color(red: 0.12, green: 0.53, blue: 0.44)
    static let subtle = Color.primary.opacity(0.045)
}

struct LibraryView: View {
    @ObservedObject var store: AppStore
    @FocusState private var searching: Bool
    @State private var confirmClear = false

    var body: some View {
        Group {
            if !store.settings.hasConsented { OnboardingView(store: store) }
            else if store.showSettings { SettingsView(store: store) }
            else { library }
        }
        .frame(minWidth: 920, minHeight: 590)
        .background(Color(nsColor: .windowBackgroundColor))
        .tint(Palette.accent)
        .alert("Не получилось", isPresented: Binding(get: { store.errorMessage != nil }, set: { if !$0 { store.errorMessage = nil } })) {
            Button("Понятно") { store.errorMessage = nil }
        } message: { Text(store.errorMessage ?? "") }
        .sheet(item: $store.transformItem) { item in TransformationView(store: store, item: item) }
        .sheet(isPresented: $store.creatingSnippet) { SnippetView(store: store, item: nil) }
        .sheet(item: $store.editorItem) { item in SnippetView(store: store, item: item) }
        .sheet(isPresented: Binding(get: { store.exportItems != nil }, set: { if !$0 { store.exportItems = nil } })) {
            ExportView(store: store, items: store.exportItems ?? [])
        }
        .onReceive(NotificationCenter.default.publisher(for: .clipMindFocusSearch)) { _ in searching = true }
    }

    private var library: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                sidebar
                Divider()
                VStack(spacing: 0) {
                    searchBar
                    Divider()
                    filterBar
                    Divider()
                    HSplitView {
                        itemList.frame(minWidth: 280, idealWidth: 320, maxWidth: 430)
                        detail.frame(minWidth: 330, maxWidth: .infinity)
                    }
                }
            }
            Divider()
            footer
        }
        .padding(.top, 28)
        .overlay(alignment: .bottom) {
            if let toast = store.toast {
                Label(toast, systemImage: "checkmark.circle.fill")
                    .font(.system(size: 12, weight: .medium)).padding(.horizontal, 16).padding(.vertical, 11)
                    .background(.regularMaterial, in: Capsule()).shadow(color: .black.opacity(0.1), radius: 12, y: 4)
                    .padding(.bottom, 48).allowsHitTesting(false)
            }
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "square.on.square.fill").font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(.white).frame(width: 36, height: 36)
                    .background(Palette.accent.gradient, in: RoundedRectangle(cornerRadius: 11))
                VStack(alignment: .leading, spacing: 2) {
                    Text("ClipMind").font(.system(size: 17, weight: .bold, design: .rounded))
                    Text("Всё под рукой").font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }.padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 30)

            Text("БИБЛИОТЕКА").font(.system(size: 9, weight: .semibold)).tracking(1.2).foregroundStyle(.tertiary)
                .padding(.horizontal, 22).padding(.bottom, 10)
            ForEach(LibrarySection.allCases) { section in
                Button {
                    store.section = section; store.collection = nil
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: section.icon).frame(width: 17)
                        Text(section.title).fontWeight(store.section == section && store.collection == nil ? .semibold : .regular)
                        Spacer(minLength: 0)
                        if section == .history { Text("\(store.totalCount)").font(.system(size: 10, weight: .medium)).monospacedDigit().foregroundStyle(.secondary) }
                    }.font(.system(size: 12)).padding(.horizontal, 12).padding(.vertical, 11)
                        .foregroundStyle(store.section == section && store.collection == nil ? Palette.accent : .primary)
                        .background(store.section == section && store.collection == nil ? Palette.accent.opacity(0.11) : .clear,
                                    in: RoundedRectangle(cornerRadius: 8))
                }.buttonStyle(.plain).padding(.horizontal, 10)
            }
            if !store.collections.isEmpty {
                Text("КОЛЛЕКЦИИ").font(.system(size: 9, weight: .semibold)).tracking(1.2).foregroundStyle(.tertiary)
                    .padding(.horizontal, 22).padding(.top, 27).padding(.bottom, 10)
                ForEach(store.collections, id: \.self) { name in
                    Button {
                        store.section = .favorites; store.collection = name
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "folder").foregroundStyle(Palette.accent)
                            Text(name).lineLimit(1); Spacer(minLength: 0)
                        }.font(.system(size: 12)).padding(.horizontal, 12).padding(.vertical, 10)
                            .background(store.collection == name ? Palette.subtle : .clear, in: RoundedRectangle(cornerRadius: 8))
                    }.buttonStyle(.plain).padding(.horizontal, 10)
                }
            }
            Button { store.creatingSnippet = true } label: {
                Label("Новый шаблон", systemImage: "plus").font(.system(size: 11)).foregroundStyle(.secondary)
            }.buttonStyle(.plain).padding(.leading, 22).padding(.top, 18)
            Spacer()
            VStack(alignment: .leading, spacing: 6) {
                Label("Только на этом Mac", systemImage: "internaldrive").font(.system(size: 10, weight: .medium))
                Text("История хранится локально").font(.system(size: 9)).foregroundStyle(.tertiary)
            }.foregroundStyle(.secondary).padding(.horizontal, 20).padding(.bottom, 20)
            Divider().padding(.horizontal, 16)
            Button { store.showSettings = true; store.updateLoginStatus() } label: {
                Label("Настройки", systemImage: "gearshape").font(.system(size: 12)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(20)
            }.buttonStyle(.plain).help("Настройки — ⌘,")
        }
        .frame(width: 178).background(Palette.subtle)
    }

    private var searchBar: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass").font(.system(size: 17, weight: .medium)).foregroundStyle(.secondary)
            TextField("Найти в скопированном…", text: $store.search)
                .textFieldStyle(.plain).font(.system(size: 15)).focused($searching)
                .onSubmit { if let item = store.selected { store.copy(item) } }
                .accessibilityLabel("Поиск по истории буфера")
            if !store.search.isEmpty {
                Button { store.search = ""; searching = true } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }
                    .buttonStyle(.plain).accessibilityLabel("Очистить поиск")
            }
            KeyCap(text: store.settings.shortcut.title)
        }.padding(.horizontal, 24).frame(height: 65)
        .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { searching = true } }
    }

    private var filterBar: some View {
        HStack(spacing: 4) {
            filterChip("Всё", icon: "square.grid.2x2", kind: nil)
            ForEach(ClipKind.allCases, id: \.self) { kind in filterChip(kind.title, icon: kind.icon, kind: kind) }
            Spacer()
            Menu {
                Button("Экспортировать записи…") { store.exportItems = store.items.filter { $0.kind != .image } }
                    .disabled(!store.items.contains { $0.kind != .image })
                Divider()
                Button("Удалить записи за последний час", role: .destructive) { store.clear(since: Date().addingTimeInterval(-3600)) }
                Button("Очистить всю историю…", role: .destructive) { confirmClear = true }
            } label: { Image(systemName: "ellipsis").frame(width: 26, height: 26) }
                .menuStyle(.borderlessButton).fixedSize().accessibilityLabel("Действия с историей")
        }.padding(.horizontal, 16).frame(height: 50)
        .confirmationDialog("Удалить всю историю, включая избранное и изображения?", isPresented: $confirmClear) {
            Button("Удалить всю историю", role: .destructive) { store.clear() }
        } message: { Text("Экспортированные ранее файлы останутся на диске.") }
    }
    private func filterChip(_ title: String, icon: String, kind: ClipKind?) -> some View {
        Button { store.kind = kind } label: {
            HStack(spacing: 5) { Image(systemName: icon).font(.system(size: 10)); Text(title) }
                .font(.system(size: 11, weight: store.kind == kind ? .semibold : .regular))
                .padding(.horizontal, 10).padding(.vertical, 7)
                .foregroundStyle(store.kind == kind ? Palette.accent : .secondary)
                .background(store.kind == kind ? Palette.accent.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 7))
        }.buttonStyle(.plain).accessibilityAddTraits(store.kind == kind ? .isSelected : [])
    }

    private var itemList: some View {
        Group {
            if store.isLoading && store.items.isEmpty { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
            else if store.items.isEmpty {
                VStack(spacing: 13) {
                    Image(systemName: store.search.isEmpty ? "square.on.square" : "magnifyingglass").font(.system(size: 32, weight: .light)).foregroundStyle(.tertiary)
                    Text(store.search.isEmpty ? (store.section == .favorites ? "Твои шаблоны — здесь" : "Здесь появится скопированное") : "Ничего не найдено")
                        .font(.system(size: 14, weight: .medium)).multilineTextAlignment(.center)
                    Text(store.search.isEmpty ? "Скопируй текст, ссылку или картинку.\nЧтобы найти их, нажми \(store.settings.shortcut.title)." : "Попробуй другой запрос или тип записи.")
                        .font(.system(size: 11)).foregroundStyle(.secondary).multilineTextAlignment(.center).lineSpacing(4)
                    if store.settings.paused { Button("Возобновить запись") { store.togglePause() } }
                }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 4) {
                            HStack {
                                Text(store.collection ?? store.section.title).font(.system(size: 10, weight: .medium))
                                Spacer(); Text("\(store.items.count)").font(.system(size: 10)).monospacedDigit()
                            }.foregroundStyle(.tertiary).padding(.horizontal, 10).padding(.top, 14).padding(.bottom, 9)
                            ForEach(store.items) { item in
                                ClipRow(item: item, selected: item.id == store.selectedID)
                                    .contentShape(Rectangle())
                                    .onTapGesture(count: 2) { store.copy(item) }
                                    .onTapGesture { store.selectedID = item.id }
                                    .accessibilityAction { store.selectedID = item.id }
                                    .accessibilityAction(named: Text("Копировать")) { store.copy(item) }
                                    .contextMenu {
                                        Button("Копировать") { store.copy(item, close: false) }
                                        Button(item.pinned ? "Открепить" : "В избранное") { store.togglePin(item) }
                                        Button("В коллекцию…") { store.editorItem = item }
                                        Divider()
                                        Button("Удалить", role: .destructive) { store.delete(item) }
                                    }
                                    .id(item.id)
                            }
                        }.padding(.horizontal, 10).padding(.bottom, 12)
                    }
                    .onChange(of: store.selectedID) { _, id in if let id { withAnimation(.easeOut(duration: 0.1)) { proxy.scrollTo(id) } } }
                }
            }
        }.background(Color(nsColor: .controlBackgroundColor).opacity(0.45))
    }

    private var detail: some View {
        Group {
            if let item = store.selected { ClipDetail(store: store, item: item) }
            else {
                VStack(spacing: 14) {
                    Image(systemName: "rectangle.on.rectangle").font(.system(size: 40, weight: .ultraLight)).foregroundStyle(Palette.accent.opacity(0.5))
                    Text("Нужное всегда рядом").font(.system(size: 16, weight: .medium))
                    Text("Выбери запись, чтобы посмотреть её целиком.").font(.system(size: 12)).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
    private var footer: some View {
        HStack(spacing: 8) {
            Circle().fill(store.recording || store.demo ? Palette.accent : Color.orange).frame(width: 6, height: 6)
            Text(store.statusTitle).font(.system(size: 10))
            Button(store.settings.paused ? "Продолжить" : "Пауза") { store.togglePause() }
                .buttonStyle(.plain).font(.system(size: 10)).foregroundStyle(.secondary)
            Spacer()
            HStack(spacing: 5) { KeyCap(text: "↑ ↓"); Text("выбрать"); KeyCap(text: "↩"); Text("копировать"); KeyCap(text: "esc"); Text("закрыть") }
                .font(.system(size: 10)).foregroundStyle(.secondary)
        }.padding(.horizontal, 20).frame(height: 37)
    }
}

struct KeyCap: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 10, weight: .medium, design: .monospaced)).foregroundStyle(.secondary)
            .padding(.horizontal, 6).padding(.vertical, 3).background(Palette.subtle, in: RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.primary.opacity(0.06)))
    }
}

private struct ClipRow: View {
    let item: ClipItem
    let selected: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 7) {
                Image(systemName: item.kind.icon).font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(item.kind == .url ? Color.blue : Palette.accent)
                Text(item.kind.title).font(.system(size: 10)).foregroundStyle(.secondary)
                Spacer()
                if item.pinned { Image(systemName: "pin.fill").font(.system(size: 9)).foregroundStyle(Palette.accent) }
                Text(item.capturedAt, style: .relative).font(.system(size: 9)).foregroundStyle(.tertiary).lineLimit(1)
            }
            Text(item.kind == .image ? "Скопированное изображение" : String((item.text ?? "").prefix(210)))
                .font(.system(size: 12, weight: .medium)).lineSpacing(3).lineLimit(3).frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 5) {
                Circle().fill(.primary.opacity(0.2)).frame(width: 3, height: 3)
                Text(item.sourceName ?? "Источник не определён").font(.system(size: 9)).foregroundStyle(.tertiary)
                if !item.collection.isEmpty { Text(" / " + item.collection).font(.system(size: 9)).foregroundStyle(Palette.accent) }
            }
        }.padding(13).frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? Palette.accent.opacity(0.09) : .clear, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? Palette.accent.opacity(0.22) : .clear))
            .accessibilityElement(children: .combine).accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
            .accessibilityLabel("\(item.kind.title), \(item.title), \(item.pinned ? "в избранном" : "")")
    }
}

private struct ClipDetail: View {
    @ObservedObject var store: AppStore
    let item: ClipItem
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Label(item.kind == .image ? "ИЗОБРАЖЕНИЕ" : "ПРЕДПРОСМОТР", systemImage: item.kind.icon)
                    .font(.system(size: 9, weight: .semibold)).tracking(1).foregroundStyle(.tertiary)
                Spacer()
                Button { store.togglePin(item) } label: {
                    Image(systemName: item.pinned ? "pin.fill" : "pin").foregroundStyle(item.pinned ? Palette.accent : .secondary)
                }.buttonStyle(.plain).help(item.pinned ? "Открепить" : "В избранное").accessibilityLabel(item.pinned ? "Открепить" : "В избранное")
                Menu {
                    Button("Добавить в коллекцию…") { store.editorItem = item }
                    if item.kind != .image { Button("Экспортировать…") { store.exportItems = [item] } }
                    Divider()
                    Button("Удалить запись", role: .destructive) { store.delete(item) }
                } label: { Image(systemName: "ellipsis").frame(width: 20) }
                    .menuStyle(.borderlessButton).fixedSize().accessibilityLabel("Действия с записью")
            }.padding(.bottom, 24)

            if item.kind == .url {
                HStack(spacing: 10) {
                    Image(systemName: "link.circle.fill").font(.system(size: 29)).foregroundStyle(Palette.accent)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(URL(string: item.text ?? "")?.host ?? "Ссылка").font(.system(size: 17, weight: .semibold))
                        Text("Сохранено в буфер").font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                }.padding(.bottom, 20)
            }
            ScrollView {
                if item.kind == .image {
                    if let image = store.selectedImage { Image(nsImage: image).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 8)).accessibilityLabel("Скопированное изображение") }
                    else { ProgressView().frame(maxWidth: .infinity, minHeight: 150) }
                } else {
                    Text(item.text ?? "").font(.system(size: 14)).lineSpacing(6).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            VStack(alignment: .leading, spacing: 8) {
                Divider().padding(.bottom, 7)
                HStack {
                    Text(item.sourceName ?? "Источник не определён")
                    Spacer()
                    Text(item.capturedAt.formatted(date: .abbreviated, time: .shortened))
                }.font(.system(size: 9)).foregroundStyle(.tertiary)
                Text(item.kind == .image ? ByteCountFormatter.string(fromByteCount: Int64(item.byteCount), countStyle: .file) : "\((item.text ?? "").count) символов")
                    .font(.system(size: 9)).foregroundStyle(.tertiary)
                HStack(spacing: 9) {
                    Button { store.transformItem = item } label: {
                        Label(item.kind == .image ? "Распознать текст" : "Преобразовать", systemImage: item.kind == .image ? "text.viewfinder" : "wand.and.stars")
                            .font(.system(size: 11)).frame(maxWidth: .infinity).padding(.vertical, 4)
                    }.buttonStyle(.bordered)
                    Button { store.copy(item) } label: {
                        HStack(spacing: 9) { Text("Копировать"); Text("↩").opacity(0.65) }
                            .font(.system(size: 11, weight: .semibold)).frame(maxWidth: .infinity).padding(.vertical, 4)
                    }.buttonStyle(.borderedProminent)
                }.padding(.top, 14)
                Text("После выбора вставь в нужное место через ⌘V").font(.system(size: 9)).foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity).padding(.top, 5)
            }.padding(.top, 20)
        }.padding(25)
    }
}

extension Notification.Name { static let clipMindFocusSearch = Notification.Name("ClipMind.focusSearch") }
