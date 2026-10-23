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

## 2026-10-21 — Notch panel (task 6)
- **DynamicNotchKit 1.1.0** (MIT, macOS 13+, last release 2026-04-05) — evaluated, **not added**. It destroys and recreates its window on every hide, shows a floating popover instead of a top pill on Macs without a notch, has no hover hit-zone or `ignoresMouseEvents` control, no `fullScreenAuxiliary`, and no compact mode without a notch. Own implementation instead: two borderless non-activating `NSPanel`s created once (hit zone + panel), only SwiftUI content animates.
- **KeyboardShortcuts 3.1.0** (MIT, macOS 10.15+) — evaluated, **not added**. ⌥⌘K uses Carbon `RegisterEventHotKey`: no dependency and no Accessibility / Input Monitoring permission (which `NSEvent.addGlobalMonitorForEvents` for key events would need). Limitation: fixed combination, not user-configurable; fails silently if another app owns ⌥⌘K.
- No third-party dependencies in the project.

## Кольцо SSD убрано (задача 7.1)
Кольцо заполненности диска вокруг выреза удалено вместе с настройкой, режимами показа и «дыханием»: оно мелькало при наведении и дублирует свободное место, которое и так видно внутри панели и в меню-баре. Свёрнутая панель на Mac с вырезом ничего не рисует; на экране без выреза остаётся виртуальная пилюля. Алерт о заполненном диске, возможно, вернём позже отдельной фичей. Старый ключ `diskRingMode` в UserDefaults просто игнорируется. `NotchContour` удалён (нужен был только кольцу); `DiskRingLevel` оставлен как `DiskUsageLevel` для цвета полосы диска в панели.

## Диагностика и «Сообщить об ошибке» (задача 8, этап 2)
- Никакой отправки: диагностика копируется в буфер или сохраняется `.txt` на Рабочий стол, пользователь отправляет её сам. `mailto:` несёт только короткий шаблон (диагностика в URL не кладётся — длина и приватность). Адрес — `FEEDBACK_URL` в `project.yml` → `FeedbackURL` в Info.plist; допустимы `mailto:` и `https://`.
- `DiagnosticsRedactor` чистит весь итоговый текст одним проходом: e-mail → `<email>`, домашняя папка → `~`, чужие `/Users/<имя>` и `/Volumes/<имя>` → плейсхолдеры, имя аккаунта целым словом (≥3 символов) → `<user>`. В сводку скана названия проектов не попадают.
- Проверка безопасности и чек-лист для второго Mac: `docs/ALPHA_CHECKLIST.md`.

## Исключение из правила 7: `Scripts/dev-sandbox.sh`
Рекурсивное удаление `$EXPECTED_SANDBOX` в этом скрипте остаётся единственным разрешённым исключением (решение владельца, 2026-10-22). Скрипт удаляет только собственную тестовую копию данных и перед этим проверяет владельца, маркер-файл и `pwd -P`. Приложение и его тесты этот путь не используют; в остальных местах такое удаление по-прежнему запрещено (в Swift его ловит правило `no_rm_rf` в `.swiftlint.yml`).

## Новые редакторы — версия 2.0 (2026-10-24)
- Поддержка Adobe (Premiere Pro, After Effects), DaVinci Resolve и Final Cut Pro официально планируется на **v2.0** (фазы 2–3 в `docs/ROADMAP.md`). Это заменяет строку «Не входит в v1: DaVinci Resolve, Premiere» в `docs/SPEC.md` для v2; v1 остаётся только с CapCut.
- Перед кодом каждого провайдера — read-only замер путей в `docs/research/`. Путь, не подтверждённый замером, остаётся `unknown` и не очищается.
- Файлы проектов редакторов (`.prproj`, `.aep`, `.drp`, `.fcpbundle`, Resolve DB) не читаются и не сканируются, как `Projects` у CapCut.

## Фаза 0 roadmap: фундамент мульти-провайдера (2026-10-24)
- **Allowlist объявляется провайдерами статически** (`CacheRootDeclaring.allowlistRules`), `CacheRootAllowlist.standard` собирается из деклараций встроенных провайдеров; корень, которого нет в декларациях, `SafeDeleter` не примет, даже если его вернул `CacheProvider.location`.
- **`ReservoirPolicy`** (в `CacheLocation`): `.siblingOfRoot` (как раньше, для CapCut) или `.explicit(папка)`. Любая папка-резервуар внутри бандла проекта (`.fcpbundle`, `.prproj`, `.aep`, `.drp` и т. д.) отклоняется (`DeletionError.unsafeReservoirLocation`) на этапах stage, commit, recover и purge.
- **`ProviderRegistry` / `CleaningCoordinator`**: у каждого провайдера своя модель и свой `CleaningService` (у `AsyncStream` прогресса один потребитель); очистка одновременно идёт только у одного провайдера.
- **`refresh(reason:)`** — тихое обновление для фоновых событий: сохраняет `selection` (новые безопасные категории выбираются, снятые пользователем остаются снятыми), `preview` и `isConfirming`; устаревший результат отбрасывается по номеру поколения.

## Укрепление движка очистки (2026-10-22)
- **Allowlist корней кеша** (`CacheRootAllowlist`): `SafeDeleter` работает только если разрешённый (после симлинков) корень — ровно `~/Movies/CapCut/User Data/Cache`, ровно `~/capcut-sandbox-data/Cache` или папка внутри пользовательского `$TMPDIR` (тесты). Домашняя папка берётся из `getpwuid`, не из `$HOME`. Ошибочный `APP_CAPCUT_USER_DATA` больше не может направить удаление в другую папку.
- **Перемещения** только через `SafeRename`: `renamex_np` с `RENAME_NOFOLLOW_ANY | RENAME_EXCL`, родители через `realpath` прямо перед вызовом. Подмена папки симлинком после проверки → ошибка, а не перенос в чужое место; undo никогда ничего не перезаписывает.
- **Пропуск занятых файлов**: элемент, который не удалось перенести (заблокирован, нет прав) или который исчез после dry-run, пропускается; остальное переносится, `DeletionReceipt.skipped` перечисляет оставшееся, журнал пишет `skip`. Если не перенесено ничего — `DeletionError.nothingStaged`, на диске без изменений. Любой другой отказ проверки на этапе stage по-прежнему останавливает всю операцию (план устарел или подделан).
- **Честный подсчёт**: «Освобождено» = только реально перенесённое; commit удаляет поэлементно, не останавливаясь на заблокированном элементе, и считает освобождённым только ушедшее с диска (остаток частично удалённой папки измеряется и вычитается).
- **Автоочистка резервов отмены — меняет прежнее правило «never deleted automatically»**: при первом открытии панели за сеанс `purgeStaleReservoirs` удаляет `.pending-<uuid>` старше 10 минут, которые не отслеживает текущий сеанс (выход/падение во время окна отмены, незавершённый commit). Условия: настоящая папка (не симлинк) нашего пользователя, имя ровно `.pending-<UUID>`, внутри только `<n>-<имя>`, где имя провайдер считает `.safeToClear`. Иначе папка не трогается и попадает в отчёт/журнал. Эти данные уже прошли dry-run и `.pending`, так что правило 3 соблюдено.
