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

## v1.0 завершена, старт v2.0 Multi-Editor Support (2026-10-24)
- **Версия v1.0 (CapCut) полностью завершена.**
- **Переходим к разработке v2.0 (Multi-Editor Support):** Adobe Premiere Pro, After Effects, DaVinci Resolve, Final Cut Pro (фазы 2–3 в `docs/ROADMAP.md`).
- Начало фазы 2: read-only обнаружение путей кеша, без удалений. Скрипт `Scripts/measure-editors.sh`, выводы в `docs/research/editors-summary.md` (сырой отчёт — `editors-paths.md`). Подтверждены только пути Adobe (Premiere Pro 2026 установлен; кеш AE остался); DaVinci Resolve и Final Cut Pro на этой машине не установлены, их пути остаются `unknown` до замера на машине с этими редакторами.
- Для Adobe выявлено: имя Disk Cache AE содержит имя компьютера и `.noindex`, версии зашиты в пути и bundle ID (`26.0`, `com.adobe.PremierePro.26`) — allowlist-правила должны быть шаблонами «родитель + шаблон имени», а не точными путями.

## Решения CEO по релизу v2.0 (2026-10-24)
- **Состав v2.0**: CapCut + Adobe (Premiere Pro, After Effects). DaVinci Resolve и Final Cut Pro остаются `unknown` до замеров на машинах с этими редакторами и в релиз не входят.
- **Подпись**: аккаунта Apple Developer нет, используем локальную подпись (ad-hoc, `Scripts/build.sh`). Notarization откладывается до этапа перед публичным запуском.
- **Adobe проверен на живых данных** dry-run'ом: 7,03 ГБ к очистке (Media Cache 96,8 МБ вместе с БД + AE Disk Cache 6,93 ГБ), protected-папки (шаблоны, плагины) не затронуты.

## Фаза 4 (начало): список редакторов в меню-баре (2026-10-24)
- `MenuBarPanel` теперь корень: над панелью активного редактора (`EditorPanel`, прежний `MenuBarPanel`) показывается список редакторов (`EditorListView`), если провайдеров больше одного. Строка: название, размер к очистке или статус («Проверяем…», «Не найден», «Кеш пуст»), метка «запущен». Строки блокируются, пока активный редактор чистит кеш (окно отмены нельзя спрятать переключением).
- Логика строк живёт в AppCore: `CleaningCoordinator.editorRows` / `hasChoice` / `prepareAll()` (сканирует ещё не сканированные редакторы при открытии панели, чтобы размеры были видны до выбора). `EditorPanel` пересоздаётся при смене редактора (`.id`): свой жест отмены и жизненный цикл.
- Adobe подключается только на реальной домашней папке: `CleaningCoordinator.standard(adobeHomeURL:)`; при отладочном запуске на тестовой копии CapCut (`APP_CAPCUT_USER_DATA`) Adobe не добавляется.
- Завершение фазы 4 (2026-10-24): 
  - **`NSStatusItem` + `NSPopover`** вместо `MenuBarExtra` (`StatusItemController`): иконка + суммарный размер к очистке по всем редакторам («7,0 ГБ», пусто при < 1 МБ, «SANDBOX» на тестовой копии), левый клик — панель, правый — меню («Обновить размеры», «Выйти»). Размер popover следует за SwiftUI-содержимым. `AppMain` содержит только пустую сцену `Settings`.
  - **Панель у выреза следует за `coordinator.activeModel`**: выбор редактора в меню-баре переключает и вырез (отдельное состояние жестов на каждый редактор, открытая панель передаётся как «закрыть + открыть»).
  - **«Очистить всё безопасное»** (`CleaningCoordinator.requestCleanAll` / `confirmCleanAll` / `cancelCleanAll`): подтверждение со списком и суммой → редакторы по очереди, каждый через обычный plan → `.pending` → окно отмены → commit; следующий начинается после окончания окна отмены предыдущего. Запущенный редактор пропускается и показывается в итоге; «Остановить» прекращает после текущего; отмена внутри окна одного редактора не мешает остальным. Пока идёт проход, остальные редакторы заблокированы («Идёт очистка всех редакторов»).
  - Не сделано: кнопка «Очистить всё» не вынесена в панель у выреза; отдельное окно настроек из футера; визуальная проверка popover, правого клика и переключения выреза в живом приложении не проводилась (без UI-снимков по правилам проекта).

## Фаза 4 принята (2026-10-24)
- Владелец проверил UI в живом приложении: результат отличный. Фаза 4 считается выполненной.
- На этап финальной полировки отложено (косметика): приветственное окно, переключатель редакторов в панели у выреза, а также кнопка «Очистить всё» в вырезе, отдельное окно настроек, бейдж на иконке.
- Состояние релиза v2.0: CapCut + Adobe готовы; DaVinci Resolve и Final Cut Pro — `unknown`; подпись локальная (ad-hoc), notarization перед публичным запуском.

## Фаза 2B: AdobeCacheProvider (2026-10-24)
- **Два вида провайдера, а не один**: `adobe-media` (корень `~/Library/Application Support/Adobe/Common`) и по одному `adobe-ae-<версия>` (корень `~/Library/Caches/Adobe/After Effects/<версия>`). `CleaningService` принимает только прямых потомков корня, а Disk Cache лежит в другой ветке, поэтому один корень на оба не годится. `ProviderRegistry.addingAdobe(homeURL:)` добавляет найденные на диске.
- **Очищается только**: `Media Cache Files` вместе с БД `Media Cache` и `Disk Cache - <имя Mac>.noindex` (префикс `Disk Cache` + суффикс `.noindex`, без привязки к имени компьютера). `Peak Files`, `Metadata Cache`, `Analyzer Cache Files` пока `unknown` (не предлагаются). Шаблоны, плагины, LUTs, ExportSettings, любые имена с `preset/template/plug/lut/setting/project/script/workspace/profile` в `Common` — `protected`. В папке AE эти фрагменты не применяются (имя компьютера может содержать что угодно).
- **Файлы и БД вместе**: `CacheProvider.companionItemNames` (по умолчанию пусто); `CleaningService.plan` сам добавляет `Media Cache` к `Media Cache Files`, БД отдельной категорией не показывается и не выбирается.
- **Allowlist**: новое правило `.versionedChild(of:)` — корень обязан быть прямым потомком папки, с именем из цифр и точек (`26.0`); символическая ссылка наружу не проходит (проверка после resolve).
- **Запущенные приложения**: `CacheLocation.additionalBundleIDs`, суффикс `*` = префикс (`com.adobe.PremierePro.*`, `com.adobe.AfterEffects*`, `com.adobe.ame.application.*`, `com.adobe.Audition*`, `com.adobe.CharacterAnimator*`). Очистка блокируется, пока работает любое из них; Creative Cloud и его хелперы не блокируют. Подтверждены замером только ID Premiere и Media Encoder; остальные взяты как префиксы (блокируют с запасом).
- Не сделано: подключение в UI (меню-бар / панель сейчас по-прежнему только CapCut — это Фаза 4), Preview-файлы у проекта и пользовательские пути кеша (остаются `unknown`), Resolve и FCP.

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

## Кастомные пути и исключения (2026-10-24)
- **Кастомный путь = корень кеша выбранного вида** (`CustomCachePath(kind, path)`: `capCut`, `adobeMediaCache`, `afterEffectsDiskCache`). Прямые потомки классифицирует политика этого вида, остальное `unknown` и не трогается. Провайдер `CustomCacheProvider` создаётся только после `CustomPathValidator` (failable init).
- **Валидация** (`CustomPathValidator`): абсолютный `file:`-путь без `..`, существующая настоящая папка (не симлинк, родители резолвятся); запрещены системные каталоги, `/Volumes` и корень тома, домашняя папка и её предки, стандартные папки (`Documents`, `Movies`, `Library`, `Library/<x>`, dot-папки), компоненты `Projects` / `draft_*` / контейнеры проектов, пересечение с уже занятыми корнями. Временная папка пользователя допускается (фикстуры).
- **Allowlist**: корень принимается `SafeDeleter` только через `CacheRootAllowlist.adding(customProviders:)` — точное правило `.exactly(корень)`. Конфиг на диске (`CustomPathsConfig`, JSON) не доверенный: пути перепроверяются в `ProviderRegistry.addingCustom`.
- **Исключения** (`ExclusionRules`: пути и имена) только убирают элементы из плана (`RejectionReason.excluded`). Элемент пропускается, если он совпадает с исключённым путём, лежит внутри него или содержит его. Проверка повторяется в `stage`, поэтому план, построенный до добавления исключения, не исполнится. Если исключён companion (Adobe `Media Cache`), основной элемент тоже остаётся.
- **Подключено**: `AppDelegate` читает `CustomPathsConfig.load()` (`Application Support/<bundle id>/custom-paths.json`) и передаёт в `CleaningCoordinator.standard(customPaths:)`: валидные пути становятся провайдерами (модель, наблюдатель, строка в списке редакторов), их корни попадают в allowlist `SafeDeleter` каждой модели, исключения — в `CleaningService`. Отклонённые записи — в `coordinator.rejectedCustomPaths`. На тестовой копии CapCut (`APP_CAPCUT_USER_DATA`) конфиг не применяется.
- Не сделано: UI для добавления путей и исключений (пока только правка JSON), показ `rejectedCustomPaths` пользователю.

## Решения CEO по релизу v2.0 (2026-10-24)
- **Состав v2.0**: строго CapCut и Adobe (Premiere Pro, After Effects). Final Cut Pro и DaVinci Resolve переносятся на v2.1+ после замеров на железе, где они установлены.
- **Подпись**: Apple Developer аккаунт пока не оформляем, остаёмся на ad-hoc. Notarization и официальный сертификат — на финальный этап перед публичным запуском.
- **Название**: «Tidy». Дата релиза — после финальной полировки.
- **Отложено на Polish Phase**: экран добавления кастомных путей и исключений, обновление приветственного окна.

## QA-аудит кастомных путей: исправления (2026-10-24)
Вердикт QA был «БЛОКИРОВАТЬ»; исправлено:
- **Whitelist верхних каталогов** вместо blacklist: корень допустим только в домашней папке аккаунта, на диске под `/Volumes/<том>/…` или во временной папке. `/.nofollow`, `/.vol`, чужие домашние папки отклоняются. Сравнение с домом регистронезависимое.
- **Стандартные папки пользователя закрыты на любой глубине** (`~/Movies/X`, `~/Documents/a/b`): там лежат исходники.
- **Содержимое корня проверяется** (`validate(_:kind:)`): есть хотя бы одна папка, которую вид кеша считает безопасной (`notACache`); нет детей `Projects` / `*draft*`; в безопасных папках (2 уровня) нет контейнеров проектов.
- **Скан** кастомного корня измеряет только безопасные папки; остальные показываются по имени с нулём байт и не обходятся (`Projects` не открывается).
- **Подмена корня симлинком** после проверки: `CustomCacheProvider.isRootStillTrusted` проверяется в scan, plan и stage; иначе элемент отклоняется.
- Исключения: нормализация Unicode; stage перепроверяет исключённых companion-ов.
- **Не сделано**: привязка к тому (volume UUID / bookmark) — другой диск с тем же именем сейчас считается тем же корнем; отказы `.excluded`/protected от `CleaningService` не пишутся в журнал; `$TMPDIR` в production-allowlist (было до Фазы 3).

## Повторный QA-аудит кастомных путей (2026-10-24)
Исправлено: **N1** — корень принимается, только если есть папка со *специфичным* именем кеша (для CapCut не `music`/`image`/`effect`/`onlineMaterial`); аудио/изображения (`wav, mp3, jpg, png, …`) прямо в корне → `userSourceFiles`. **N4** — файлы проектов и видео прямо в корне → `projectData`. **N5** — папки с безопасным именем, являющиеся симлинками, не читаются и не считаются. **N7** — `addingCustom` и `CustomPathsConfig.adding` проверяют с `kind` и отдают точную причину. **N2** — все отказы `CleaningService` (protected, unknown, excluded, outsideWhitelist / `untrusted_root`, на stage с префиксом `stage:`) пишутся в журнал (`SafeDeleter.recordRejections`).
Осознанный технический долг:
- **N3**: `SafeRename` нормализует родителя через `realpath`, поэтому подмена родителя симлинком между проверкой и переносом не срабатывает как защита (комментарий в коде преувеличивает). Нужен перенос на файловые дескрипторы (`open O_NOFOLLOW|O_DIRECTORY` + `renameatx_np`) и сверка с проверенным корнем. Требует параллельного процесса с правом записи, вероятность низкая.
- **N8**: на томах без `RENAME_EXCL` (exFAT, HFS) используется неатомарный `rename` с проверкой «не существует», без NOFOLLOW. Решается вместе с N3.
- **N6** (до Фазы 3): `Scripts/dev-sandbox.sh` удаляет песочницу рекурсивной командой оболочки и клонирует `Projects`, что противоречит CLAUDE.md; решение владельца.

## Решение CEO по QA-аудиту: F1, F2, F6, F7 (2026-10-24)
- **F1**: в кастомных корнях CapCut `music`, `image`, `effect`, `onlineMaterial` — `unknown`, не очищаются и не считаются признаком кеша (имя не отличает скачанное от своих файлов пользователя). Чистятся только специфичные папки (`prerender`, `segmentPrerenderCache`, `frameThumbnail`, `audioWave`, `RemuxCache`, `MotionBlurCache`, `mediaSearch`, `ttsTemp`, `VENetworkPlayer`). Цена: у перенесённого кеша освобождается меньше места. Встроенный CapCut (`~/Movies/CapCut/User Data/Cache`) не меняется. Закрывает F3, F4, F5 для этих папок.
- **F2** (правило 9): `ProjectReader` читает только имя и дату изменения папок первого уровня; `DirectorySizer` на проектах не вызывается, `allocatedBytes` проекта всегда 0 (в UI проекты показываются как нетрогаемые).
- **F6**: `invalidLocation` на stage пишется в журнал. **F7**: `addingCustom` отдаёт фактическую причину (`CustomPathRejection` повторной проверки), `.overlapsExistingRoot` — только при дубле id/пересечении корней.
- Остаётся известным: F8 (`$TMPDIR` в боевом allowlist), N3/N8, N6.

## Правило 9: исключение для списка проектов (2026-10-24)
Решение CEO по замечаниям QA (M1–M5). `User Data/Projects` по-прежнему не читается, не сканируется, не копируется и не удаляется, кроме одного исключения: `ProjectReader` перечисляет папки первого уровня `Projects/com.lveditor.draft` и берёт только имя и дату изменения. Содержимое черновиков не обходится, не измеряется (`allocatedBytes = 0`) и не открывается; в UI вместо размера «Не трогаем». Правило 9 в `CLAUDE.md` обновлено.
- **M1**: `Scripts/measure-capcut-projects.sh` больше не читает `Projects`, только размеры папок `Cache`. Старый отчёт `docs/research/capcut-projects.md` остался как исторический снимок и не обновляется.
- **M3** (остаточный риск): аудио/фото внутри специфичных папок кастомного корня не проверяются; защита — только окно Undo. Принято.
- **M5**: ручной тест `RUN_REAL_CAPCUT_TESTS` читает реальный кеш CapCut и, через `ProjectReader`, имена папок проектов; по умолчанию пропущен.
- **Q1** (QA, 2026-10-24): `Scripts/measure-capcut.sh` тоже обходил `Projects` (`du`, `find`). Теперь `du -I Projects` и `find -prune`; проверено на синтетическом дереве во временной папке. Старые отчёты `docs/research/capcut-paths.md` / `capcut-projects.md` — исторические снимки. **Q2** (метаданные проектов в этих отчётах) оставлен на усмотрение владельца. Как проверять, что скрипты не трогают `Projects`: `grep -n "Projects" Scripts/*.sh` перед коммитом (авто-проверки в pre-commit нет).

## Итоговый вердикт QA по Фазе 3 и замечания (2026-10-24)
- **Вердикт QA: ПРОПУСТИТЬ С ЗАМЕЧАНИЯМИ** (HEAD `df63b29`). CRITICAL/HIGH нет, 388 тестов проходят.
- **N-MED-1** закрыто: `Scripts/dev-sandbox.sh` считает размеры через `du -sh -I Projects`. Само клонирование `User Data` вместе с `Projects` и удаление песочницы остаются принятым долгом N6.
- **N-LOW-3** закрыто: `Tools/TelegramBot/bot.py` убирает `RUN_REAL_CAPCUT_TESTS` из окружения всех запускаемых процессов. Ограничение путей для агента дайджеста остаётся на промпте и списке разрешённых инструментов.
- **N-LOW-2** (регистр `Projects` в `du -I` / `find -name`) — принято: CapCut пишет `Projects`, риск теоретический. Если появится другое написание, добавить второй `-I`/`-iname`.
- **N-LOW-4** (проверка скриптов на `Projects`) — принято как ручная: `grep -rn Projects Scripts Tools` перед коммитом; автопроверка в pre-commit не добавляется (хук лежит вне git).
