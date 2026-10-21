Утилита для macOS: показывает кеш видеопроектов (сначала CapCut) и безопасно очищает его, не трогая исходники.
Сборка: `Scripts/build.sh` (нужны Xcode и xcodegen); тесты: `swift test --package-path Packages/AppCore`.
Название: TBD (переименование — правка `project.yml`).

## Как безопасно тестировать очистку
Никогда не проверяйте очистку на реальном кеше: `Scripts/dev-sandbox.sh setup` делает APFS-клон `~/Movies/CapCut/User Data` в `~/capcut-sandbox-data` (места почти не занимает).
`Scripts/dev-sandbox.sh run` собирает Debug и запускает его на песочнице: в строке меню и в панели видна оранжевая пометка «SANDBOX».
После очистки `Scripts/dev-sandbox.sh reset` клонирует данные заново; `status` показывает размеры, ничего не меняя.
Release-сборка (`Scripts/build.sh`) переменную `APP_CAPCUT_USER_DATA` не читает и работает только с реальными данными.
