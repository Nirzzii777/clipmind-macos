# Публикация ClipMind на GitHub

## Названия и описание

**Приложение:** ClipMind, читается «Клипмайнд».

**Репозиторий:** `clipmind-macos`.

**Короткая фраза:** «Скопировал. Нашёл. Вставил.»

**Description для GitHub:**

```text
Lightweight native macOS clipboard manager with history, search, pinned snippets, OCR and optional AI.
```

**Topics:** `macos`, `swift`, `swiftui`, `clipboard-manager`, `clipboard`, `menu-bar`, `productivity`, `ocr`, `ollama`.

## Создать пустой репозиторий

В GitHub выбери **New repository**, укажи имя `clipmind-macos` и вставь Description выше. Для открытой публикации выбери **Public**. README, .gitignore и License при создании не добавляй: README и .gitignore уже есть локально, лицензия пока не выбрана.

В этом проекте уже есть Git и ветка `main`. Повторный `git init` не нужен. Если VS Code попросит авторизацию при Push, войди в свой аккаунт GitHub через предложенное им окно.

## Команды в терминале VS Code

В **Terminal → New Terminal** вставляй команды по порядку. Замени `YOUR_GITHUB_LOGIN` на свой логин GitHub. Эти команды рассчитаны на первую публикацию этого проекта в новый пустой репозиторий.

```bash
cd ~/Documents/bufer

git remote add origin https://github.com/YOUR_GITHUB_LOGIN/clipmind-macos.git
git push -u origin main

git tag -a v0.1.0 -m "ClipMind v0.1.0"
git push origin v0.1.0
```

Первые две команды после `cd` загружают исходники. Отправка тега запускает workflow **Publish macOS release**. Дождись зелёного результата в **Actions**: GitHub выполнит проверки, соберёт универсальное приложение и создаст Release. При красном статусе открой упавший шаг — релиз не считается готовым.

Если GitHub попросил пароль в обычной командной строке, пароль аккаунта для Git по HTTPS не подходит. Используй вход VS Code в GitHub; также можно настроить GitHub CLI через `gh auth login` и `gh auth setup-git`. Токены в файлы проекта не добавляй.

Если при повторном вводе указано, что `origin` уже существует, посмотри `git remote -v`. При верном адресе повторять `git remote add` не нужно. Если тег уже существует локально, после успешного Push ветки повтори только `git push origin v0.1.0`.

## Что появится в Releases

- **Tag:** `v0.1.0`.
- **Title:** `ClipMind v0.1.0`.
- **Target:** коммит, на который указывает отправленный тег.
- **Pre-release:** включён для первой тестовой версии.
- **Description:** текст из `Docs/RELEASE-v0.1.0.md`.
- **Assets:** `ClipMind-v0.1.0-macOS-universal.zip` и файл `.sha256` с контрольной суммой.
- **Source code (zip / tar.gz):** GitHub добавит архивы исходников автоматически.

Личные ключи API и платные сервисы для workflow не нужны. Он использует временный `GITHUB_TOKEN` текущего репозитория с разрешением `contents: write`. Сборка не получает Developer ID и notarization только от публикации в GitHub: скачанный файл остаётся с локальной подписью ad-hoc.

## Релиз вручную

Если хочешь создать Release через сайт, сначала собери его локально:

```bash
cd ~/Documents/bufer
bash Scripts/package-release.sh v0.1.0
```

Затем в **Releases → Draft a new release** укажи тег `v0.1.0` и заголовок `ClipMind v0.1.0`, вставь текст из `Docs/RELEASE-v0.1.0.md`, отметь **Set as a pre-release** и приложи из `dist` ZIP и соответствующий `.sha256`. Не запускай ручную и автоматическую публикацию одного тега одновременно.

## Для следующих версий

Обнови версию в `Resources/Info.plist`, `CHANGELOG.md` и подготовь `Docs/RELEASE-v0.1.1.md`. Зафиксируй изменения, отправь `main`, затем создай и отправь новый тег `v0.1.1`. Уже опубликованные теги не переиспользуй.

Официальные инструкции: [загрузка локального проекта](https://docs.github.com/en/migrations/importing-source-code/using-the-command-line-to-import-source-code/adding-locally-hosted-code-to-github), [события GitHub Actions](https://docs.github.com/en/actions/reference/workflows-and-actions/events-that-trigger-workflows), [создание Release через CLI](https://cli.github.com/manual/gh_release_create).
