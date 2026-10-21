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

## 2026-10-21 — CapCut scanner
- Сканируется только `User Data/Cache` (по замеру ~678 MB: effect/, template/ и др.); `User Data/Projects` не читается вообще.
- Размер = `totalFileAllocatedSizeKey` (→ `fileAllocatedSizeKey` → `fileSize`). Симлинки не разворачиваются и не считаются.
- `Cache`, ведущий через симлинк в `Projects` или за пределы `User Data`, отклоняется (`unsafeCacheLocation`).
- Кеш CapCut общий (effect/template), а не по проектам: привязка «кеш → проект» в этой задаче не делается, сканер отдаёт записи верхнего уровня. Известное ограничение: hardlink'и/APFS-клоны могут слегка завышать сумму.
