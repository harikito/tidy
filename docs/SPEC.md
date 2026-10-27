# ТЗ (кратко)

Нативная macOS-утилита (Swift/SwiftUI) для видеомонтажеров. Показывает кеш видеопроектов по проектам (сначала CapCut) и безопасно очищает его, не трогая исходники.

- Интерфейс: меню-бар + панель, выезжающая из Notch, жесты тачпада.
- macOS 14.0+, Apple Silicon и Intel. Без App Sandbox, menu bar agent (без иконки в Dock).
- Логика — в пакете `AppCore`, приложение — тонкая UI-обёртка.
- Удаление: только whitelist известных папок кеша, dry-run → `.pending` с Undo → удаление, журнал операций.

## Не входит в v1
- DaVinci Resolve, Premiere
- Пейволл, Paddle
- Sparkle (автообновления)
- Нотаризация
- Dropzone
- Авто-правила очистки

## Маскот у выреза (`MascotView` / `MascotState`)
Glassmorphism-персонаж в шапке панели Notch (справа от чипов редакторов), реагирует на суммарный объём кеша и на действия пользователя.
- `MascotState` (AppCore, чистая функция от `totalCleanableBytes` и `CleaningStageModel.Stage`): `.sleeping` — кеш всех редакторов 0 Б; `.awake` — кеш > 0, взгляд следует за выбранным чипом; `.interacting` — свайп (`dragging`) и очистка (`committing`/`progress`); `.celebrating` — `success`, пока открыто окно Undo. После Undo или конца окна — снова `.awake`/`.sleeping`.
- `MascotView` (App): капсула `.ultraThinMaterial` + градиент тёмно-серый → сине-фиолетовый, inner glow, лицо из `Shape` (глаза, рот). Переходы — `.spring(response: 0.35, dampingFraction: 0.7)`; единственная бесконечная анимация — «дыхание» 1.0…1.03 в `.sleeping`, при Reduce Motion отключена.
