# Публикация ClipMind из VS Code

Проект уже опубликован: [Nirzzii777/clipmind-macos](https://github.com/Nirzzii777/clipmind-macos). Ветка — `main`, приложение — **ClipMind**, лицензия — MIT.

## Отправить изменения

Открой папку проекта в VS Code и **Terminal → New Terminal**:

```bash
git status
git add .
git commit -m "Describe the change"
git push origin main
```

Посмотри `git status` перед добавлением файлов. Локальные базы, сборка, `.env` и настройки VS Code исключены из Git. Если изменений нет, новый коммит не нужен.

`origin` уже настроен. Повторять `git init` и `git remote add origin` не нужно. Если адрес был случайно изменён:

```bash
git remote set-url origin https://github.com/Nirzzii777/clipmind-macos.git
git remote -v
```

Если VS Code запросит вход в GitHub, пройди предложенную авторизацию. Пароль аккаунта не используется для Git по HTTPS; секреты не добавляй в файлы проекта.

## Выпустить новую версию

1. Обнови `CFBundleShortVersionString` и `CFBundleVersion` в `Resources/Info.plist`.
2. Добавь запись в `CHANGELOG.md` и `Docs/RELEASE-vНОМЕР.md`.
3. Проверь `bash Scripts/test.sh` и `bash Scripts/package-release.sh`.
4. Зафиксируй и отправь изменения в `main`.
5. Создай и отправь новый тег. Например, для будущей версии `0.1.2`:

```bash
git tag -a v0.1.2 -m "ClipMind v0.1.2"
git push origin v0.1.2
```

Открой **Actions → Publish macOS release**. После зелёного результата в **Releases** появятся универсальный ZIP для Apple Silicon и Intel, SHA-256 и описание из файла Release. Версии `0.x` отмечаются как Pre-release. Уже опубликованные теги не переиспользуй.

## Готовое приложение

Пользователь скачивает `ClipMind-vНОМЕР-macOS-universal.zip`, распаковывает и переносит `.app` в «Программы». Swift, Xcode и Homebrew ему не нужны. Ollama устанавливается отдельно только для локального AI.

Тестовые сборки подписаны ad-hoc. GitHub-публикация сама по себе не добавляет подпись Apple. `.sha256` — дополнительная проверка целостности скачивания, а не файл для установки.

About, ссылка на Releases и Topics настраиваются отдельно в GitHub через шестерёнку рядом с **About**. Теги версий `v0.1.1` и Topics вроде `macos` — разные настройки.

Официальные инструкции: [загрузка проекта](https://docs.github.com/en/migrations/importing-source-code/using-the-command-line-to-import-source-code/adding-locally-hosted-code-to-github), [создание Release](https://cli.github.com/manual/gh_release_create).
