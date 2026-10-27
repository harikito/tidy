# Roadmap: поддержка редакторов, FileWatcher, меню-бар

Составлен 2026-10-24 по аудиту кода. Фазы 0, 1, 2 (Adobe), 4 реализованы; фаза 3 (Final Cut Pro, DaVinci Resolve) ждёт замеров.

> Пути кеша Adobe, Final Cut Pro и DaVinci Resolve ниже взяты из общих знаний и **не проверены замерами**.
> Перед кодом каждой фазы 2–3 нужен read-only замер (как `docs/research/capcut-paths.md`, скрипты `Scripts/measure-*`).
> Путь, не подтверждённый замером, остаётся `unknown`: удалять по нему нельзя.

> Замеры 2026-10-24: пути Adobe частично подтверждены, Resolve и FCP на машине не установлены (остаются `unknown`) — см. `docs/research/editors-summary.md`.

## Исходное состояние (находки аудита)

1. Меню-бар уже есть: `MenuBarExtra(.window)` в `AppMain.swift`; `MenuBarPanel` и панель у выреза делят одну модель.
2. Движок был жёстко завязан на один провайдер: `CacheRootAllowlist.standard` содержал только CapCut и sandbox, `.pending` создавался рядом с корнем (`root.deletingLastPathComponent()`), один `rootURL`, один bundle ID, фабрика `CleaningViewModel.capCut`.
3. `rescan()` сбрасывал `selection`, `preview` и `isConfirming`, поэтому фоновое обновление затёрло бы выбор пользователя.

## Фаза 0. Фундамент — сделана

| Задача | Результат |
|---|---|
| 0.1 Реестр | `ProviderRegistry` (уникальные id и корни) и `CleaningCoordinator` (по модели на провайдера, активный провайдер, общий замок «идёт очистка»). |
| 0.2 Allowlist из деклараций | Провайдер статически объявляет свои корни (`CacheRootDeclaring.allowlistRules`); `CacheRootAllowlist.standard` собирается из деклараций встроенных провайдеров, а не из рантайм-данных. |
| 0.3 `reservoirPolicy` | `.pending` не может оказаться внутри бандла проекта (`.fcpbundle`, `.prproj`, `.drp`, `.aep` и т. п.); для таких корней нужна явная папка-резервуар вне бандла на том же томе. |
| 0.4 Тихий `refresh(reason:)` | Сохраняет выбор, диалог подтверждения и превью; применяет результат только если он изменился и не устарел. |

Не вошло в фазу 0 (перенесено): общий `ProviderError` вместо `CapCutScannerError` в `CleaningViewModel.state(for:)`, `scan(only:)` для инкрементального рескана, набор bundle ID вместо одного (нужно Adobe).

## Фаза 1. FileWatcher (M) — сделана, кроме `scan(only:)`

Реализовано (`Packages/AppCore/Sources/AppCore/Watching/`): `CacheWatching` + `FSEventsCacheWatcher`, `CacheEventMapper` (путь → верхнеуровневая категория), `RefreshScheduler` (дебаунс 3 с / максимум 30 с, не чаще раза в 15 с при запущенном редакторе, растяжение при Low Power / thermal), `CacheWatchController` (подключён в `AppDelegate`, панели сообщают видимость через `panelVisibilityChanged`).

Отложено: `scan(only:)`. Сейчас грязные категории копятся и передаются планировщиком, но рескан полный (`refresh(reason: .fileSystemChange)`); инкрементальный рескан требует изменения `CapCutScanner` и `CacheProvider`. Если одна модель показана и в меню-баре, и у выреза, закрытие одной панели считается закрытием обеих (обновление просто откладывается до следующего открытия).

План фазы (как был задан):

- FSEvents (`FSEventStreamCreate` + dispatch queue), а не `DispatchSourceFileSystemObject` (один fd, нерекурсивен).
- `CacheWatching` в `AppCore` с `AsyncStream<WatchEvent>`, реализация на FSEvents и фейк для тестов.
- Путь события → верхнеуровневая категория → dirty; рескан только грязных категорий (`scan(only:)`), результат применяется через `refresh(reason: .fileSystemChange)`.
- Дебаунс: trailing 3 с, максимум ожидания 30 с. `MustScanSubDirs` / `UserDropped` / `RootChanged` → полный рескан. Корня нет → следим за родителем. Отключение тома → `NSWorkspace.didUnmountNotification`.
- Нагрузка: пока редактор запущен, очистка заблокирована, размеры обновляем не чаще раза в 15 с; панель закрыта → копим dirty-флаги и пересчитываем при открытии; Low Power Mode и thermal state удлиняют интервалы; собственные события stage / commit / undo игнорируются (счётчик поколений); состояние запуска редактора — через `didLaunch` / `didTerminateApplicationNotification`, а не опрос.

## Фаза 2. Adobe: Premiere Pro и After Effects (L)

Одна «семья» с общим Media Cache.

| Что | Путь (гипотеза) | Статус |
|---|---|---|
| Media Cache Files (`.cfa`, `.pek`) и Media Cache DB | `~/Library/Application Support/Adobe/Common/Media Cache Files`, `.../Media Cache` | очищаемо, БД вместе с файлами |
| Disk Cache After Effects | `~/Library/Caches/Adobe/After Effects/<версия>/Disk Cache` | очищаемо |
| Video / Audio Previews | рядом с проектом или на Scratch Disk | очищаемо; путь задаёт проект |
| Auto-Save, `.prproj`, `.aep` | рядом с проектом | protected всегда |

- Файлы проектов не читаем: Scratch Disk пользователь выбирает вручную, папка принимается только с ожидаемой структурой (`*Video Previews`, `*Audio Previews`).
- Bundle ID по префиксу `com.adobe.PremierePro.*`, `com.adobe.AfterEffects`, плюс Media Encoder и Dynamic Link.
- Масштаб (десятки ГБ, миллионы файлов): лимит глубины, стриминг размера.

## Фаза 3. Final Cut Pro и DaVinci Resolve (L, по одному) — перенесена на v2.1+

Решение CEO (2026-10-24): v2.0 выходит с CapCut и Adobe; FCP и Resolve — после замеров на железе с установленными редакторами.

**Final Cut Pro** (`com.apple.FinalCut`): кеш внутри `.fcpbundle`. Очищаемо: `Render Files`, `Transcoded Media/Proxy Media` и `Optimized Media`, `Analysis Files`. Никогда: `Original Media`. `.pending` — только в явной папке вне бандла на том же томе (`reservoirPolicy = .explicit`); если не получается — только показ без удаления.

**DaVinci Resolve** (`com.blackmagic-design.DaVinciResolve`): `CacheClip`, `ProxyMedia`, Gallery stills. Путь настраивается пользователем и хранится в базе Resolve, которую мы не читаем, поэтому папка выбирается вручную с проверкой структуры. База проектов, `.drp` и бэкапы — protected.

## Фаза 3Б. Кастомные пути и исключения (M) — ядро сделано (2026-10-24)

Кеш на внешнем SSD или в нестандартной папке. `CustomPathValidator`, `CustomCacheProvider`, `CustomPathsConfig`, `ExclusionRules`, `RejectionReason.excluded` в `CleaningService` (plan и stage) — сделано и покрыто тестами. Решения: `docs/DECISIONS.md`. Подключено в `CleaningCoordinator.standard` / `AppDelegate` (конфиг из `custom-paths.json`). UI добавления путей и показ отклонённых — отложены (Polish Phase). QA-аудит пройден: «ПРОПУСТИТЬ С ЗАМЕЧАНИЯМИ» (2026-10-24), остаточный долг — в `docs/DECISIONS.md` (N3/N8, N6, M3, M5, F8, Q2).

## Фаза 4. Меню-бар (M–L) — сделана (2026-10-24)

1. Динамический label: `NSStatusItem` с суммарным размером кеша по всем редакторам («7,0 ГБ»). Сделано.
2. Список редакторов в панели (`EditorListView`) и «Очистить всё безопасное» (`CleanAllView`, последовательно, с окном отмены у каждого). Сделано.
3. `NSStatusItem` + `NSPopover` вместо `MenuBarExtra`: правый клик с `NSMenu`, фокус при открытии. Сделано.
4. Панель у выреза следует за выбранным редактором. Сделано.
5. Полировка, этап 1 (2026-10-24) — сделано: приветственное окно и «О программе» в формате v2.0 («Кеш видеоредакторов под контролем», релиз 2.0.0), статус доступа к папкам Adobe в блоке проверки, плашка «Защищено» вместо размера у проектов (0 Б).
6. Полировка, этап 2 (2026-10-24) — сделано: компактный переключатель редакторов (чипы с размером) и «Очистить всё безопасное» в панели у выреза; бейдж с суммарным размером на иконке меню-бара (`StatusItemController`, обновляется по `totalCleanableBytes`, уже был с фазы 4, подтверждён).
7. Остаётся после v2.0: настройки из футера в отдельное окно, UI добавления кастомных путей и исключений, Final Cut Pro и DaVinci Resolve (фаза 3).

## Маскот у выреза (v2.0.0)

- [x] Feature: Интеграция реактивного маскота («Mochi/Mascot») в панель Notch для визуализации состояния кеша в реальном времени. `MascotState` (AppCore, покрыт тестами) + `MascotView` (App/Sources/Notch). Сделано 2026-10-27.

## Порядок

| # | Что | Размер | Зависит от |
|---|---|---|---|
| P0 | Фаза 0 | S–M | — |
| P1 | Фаза 1 | M | P0 |
| P1 | Замеры путей Adobe / FCP / Resolve | S | — |
| P2 | Фаза 2 | L | P0, замеры |
| P3 | Фаза 3 | L | P0, P2 |
| P3 | Фаза 4 | M–L | P1, P2 |

## Риски

- Правило 9 из `CLAUDE.md` (не читать CapCut `Projects`) распространяется на папки проектов каждого редактора.
- Внешние тома и Scratch Disk могут потребовать Full Disk Access или доступ к съёмным томам: `CapCutAccess` → общий `CacheAccess`.
- Стресс-тесты и `Debug*`-симуляции без явной просьбы не запускаем.
