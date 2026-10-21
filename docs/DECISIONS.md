# Журнал решений

## 2026-10-21
- macOS 14.0+, Apple Silicon и Intel; Swift 6 toolchain в language mode 5, strict concurrency = complete.
- Без App Sandbox. Сейчас локальная сборка с ad-hoc подписью (`codesign -s -`); Developer ID позже.
- Menu bar agent (`LSUIElement = YES`), без иконки в Dock.
- Xcode-проект генерируется XcodeGen (`project.yml`), `.xcodeproj` в .gitignore.
- Вся логика в локальном Swift Package `AppCore`, тесты через `swift test`; приложение — тонкая UI-обёртка.
- Внешние зависимости пока не добавляем.
- Временный bundle ID `dev.placeholder.app`, видимое имя `Untitled App`.
- Название: TBD, переименование = правка `project.yml`.
