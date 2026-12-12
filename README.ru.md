[English](README.md)

# Tidy

Утилита для macOS: показывает кеш видеопроектов (сначала CapCut) и безопасно очищает его, не трогая исходники.
Сборка: `Scripts/build.sh` (нужны Xcode и xcodegen); тесты: `swift test --package-path Packages/AppCore`.
Переименование — правка `project.yml`.

## Как безопасно тестировать очистку
Никогда не проверяйте очистку на реальном кеше. Порядок: `Scripts/dev-sandbox.sh setup` (APFS-клон `~/Movies/CapCut/User Data` в `~/capcut-sandbox-data`, места почти не занимает) → `fill` (≈700 МБ фейкового кеша из случайных файлов по 5 МБ, только внутри песочницы) → `run` (Debug на песочнице, в строке меню и в панели оранжевая пометка «SANDBOX»).
После очистки `Scripts/dev-sandbox.sh reset` клонирует данные заново и стирает фейковые файлы; `status` показывает размеры, ничего не меняя.
Release-сборка (`Scripts/build.sh`) переменную `APP_CAPCUT_USER_DATA` не читает и работает только с реальными данными.

## Как посмотреть все состояния панели
`APP_DEBUG_STATE_GALLERY_DIR="$PWD/docs/screenshots" Scripts/dev-sandbox.sh run` рисует каждое состояние панели у выреза и поповера в PNG и выходит; ничего не очищает. Оформление (цвета, шрифты, отступы, тайминги) — в `App/Sources/Notch/NotchTheme.swift`.

## Лицензия
MIT, см. [LICENSE](LICENSE).
