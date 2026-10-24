# Редакторы: выводы по замерам путей (Фаза 2–3)

Источник: `Scripts/measure-editors.sh` → сырой отчёт `docs/research/editors-paths.md`, дополнительные read-only `du`/`ls`/`find` по именам и расширениям (2026-10-24, macOS 27.0.1). Только имена папок, размеры и расширения файлов; содержимое проектов не открывалось.

Ограничение выборки: замер на одной машине. Установлен только Premiere Pro 2026 (26.5.2, `com.adobe.PremierePro.26`) и Media Encoder 2026 (`com.adobe.ame.application.26`). After Effects удалён, но его кеш остался. **DaVinci Resolve и Final Cut Pro не установлены**, их следов нет. Всё про них ниже остаётся `unknown` до замера на машине с этими редакторами.

## Adobe — подтверждено замером

| Путь | Размер | Что это | Статус |
|---|---|---|---|
| `~/Library/Caches/Adobe/After Effects/<версия>/Disk Cache - <имя Mac>.noindex` | 6.5 ГБ | Disk Cache AE (258 подпапок) | подтверждён; кандидат на очистку |
| `~/Library/Application Support/Adobe/Common/Media Cache Files` | 92 МБ | `.cfa` ×10, `.ims` ×59 (расширения `.pek` в этой выборке нет) | подтверждён; кандидат |
| `~/Library/Application Support/Adobe/Common/Media Cache` | 76 КБ | БД кеша (`*.mcdb`) | подтверждён; чистить только вместе с `Media Cache Files` |
| `~/Library/Application Support/Adobe/Common/Peak Files` | 612 КБ | peak-файлы аудио | подтверждён; кандидат |
| `~/Library/Application Support/Adobe/Common/Analyzer Cache Files` | 2 МБ | `.mfdc` (эмбеддинги, транскрипты Text-Based Editing) | подтверждён; назначение ясно по имени, но решить отдельно |
| `~/Library/Application Support/Adobe/Common/Metadata Cache` | 208 КБ | кеш метаданных | подтверждён; кандидат |
| `~/Library/Caches/com.adobe.PremierePro.26` | 520 МБ | системный кеш приложения | подтверждён; ID включает версию |
| `~/Library/Caches/com.adobe.AfterEffects.application` | 46 МБ | системный кеш приложения | подтверждён |
| `~/Library/Caches/Adobe/Premiere Pro/<версия>` | 476 КБ | Typesupport, SentryIO | мелочь, не включать |

Наблюдения, влияющие на дизайн провайдера:

1. **Имя Disk Cache AE зависит от имени компьютера** и содержит не-ASCII (длинное тире), суффикс `.noindex`. Сопоставление только по префиксу `Disk Cache` и суффиксу `.noindex` внутри `…/After Effects/<версия>/`, не по точному имени.
2. **Версии в путях и bundle ID**: `26.0`, `com.adobe.PremierePro.26`. Нужны шаблоны (префикс `com.adobe.PremierePro.`, `com.adobe.AfterEffects`) и перечисление версий, а не жёсткие строки. Allowlist-правила в `CacheRootDeclaring` придётся задавать как «родитель + шаблон имени», а не точный путь.
3. **Не кеш, хоть и лежит рядом**: `Common/Motion Graphics Templates` (215 МБ), `Common/Plug-ins` (29 МБ), `Common/LUTs`, `Common/ExportSettings`, `Team Projects Local Hub`, `~/Documents/Adobe` (22 МБ, содержит пользовательские данные Premiere). Эти пути protected.
4. `Adobe After Effects Audio Previews` в `Common` пуст (0 Б). Audio/Video Previews по роадмапу лежат у проекта или на Scratch Disk, то есть вне стандартных путей и в этой выборке не проверены.
5. Spotlight: `.prproj` ×14, `.aep` ×1 в системе. Файлы проектов не читались (правило 9).

## Adobe — не подтверждено

- Preview-файлы рядом с проектом / на Scratch Disk: путь задаёт проект, читать проект нельзя → только ручной выбор папки пользователем с проверкой структуры. `unknown`.
- Auto-Save: лежит рядом с проектом, protected всегда.
- Media Encoder: `~/Library/Application Support/Adobe/Adobe Media Encoder` отсутствует, собственного кеша не обнаружено.
- Путь `~/Library/Preferences/Adobe Premiere Pro Prefs` отсутствует (прежняя гипотеза неверна для 2026).
- Disk Cache AE при установленном AE может быть переопределён в настройках приложения (читать настройки нельзя) → путь по умолчанию подтверждён, пользовательский `unknown`.

## DaVinci Resolve — всё unknown

Проверены и отсутствуют: `~/Library/Application Support/Blackmagic Design/DaVinci Resolve`, `~/Movies/CacheClip`, `~/Movies/ProxyMedia`, `~/Library/Caches/Blackmagic Design`, `~/Library/Caches/com.blackmagic-design.DaVinciResolve`, preferences plist, `/Library/Application Support/Blackmagic Design/DaVinci Resolve`. Гипотезы из роадмапа (`CacheClip`, `ProxyMedia`, Gallery stills; путь хранится в базе Resolve) не подтверждены. Нужен замер на машине с Resolve. Базу проектов, `.drp` и бэкапы не читаем в любом случае.

## Final Cut Pro — всё unknown

Нет установленного приложения, нет `.fcpbundle` (Spotlight: 0), нет `~/Library/Application Support/Final Cut Pro`, `com.apple.FinalCut` в Caches/Containers/Preferences. Гипотезы (`Render Files`, `Transcoded Media`, `Analysis Files` внутри `.fcpbundle`) не подтверждены. Замер на машине с FCP и тестовой библиотекой; внутренности `.fcpbundle` смотреть только по именам папок первого уровня Events.

## Вывод для Фазы 2

Можно проектировать провайдер Adobe по подтверждённым путям (AE Disk Cache, Common Media Cache Files + Media Cache БД вместе, Peak Files, Metadata Cache), с шаблонами версий и имён. Для Resolve и FCP сначала нужны замеры на машинах с этими редакторами; провайдеры до этого — только `unknown`, без очистки.
