@APP_NAME@ — alpha @VERSION@
================================================================

РУССКИЙ
-------

Что это
  Утилита для видеомонтажёров на macOS 14+. Живёт в меню-баре (иконки в
  Dock нет), показывает, сколько места занимает кеш CapCut по проектам, и
  безопасно очищает его. Исходники и файлы проектов не затрагиваются:
  удаляется только известный кеш, сначала он переносится во временную папку
  с возможностью отмены (5 секунд), и только потом удаляется окончательно.
  Приложение ничего не отправляет по сети.

Установка
  1. Распакуйте архив двойным кликом.
  2. Перетащите приложение в папку «Программы».

Первый запуск (Gatekeeper)
  Сборка подписана ad-hoc и не нотаризована, поэтому macOS предупредит об
  этом. Любой из способов:
  а) Правый клик по приложению → «Открыть» → «Открыть».
  б) Попробуйте запустить обычным способом, затем откройте
     Системные настройки → Конфиденциальность и безопасность, прокрутите вниз
     и нажмите «Всё равно открыть» (Open Anyway).
  в) Если macOS пишет, что приложение «повреждено», выполните в Терминале:
       xattr -dr com.apple.quarantine "/Applications/@APP_NAME@.app"

Доступ к папке «Фильмы»
  Кеш CapCut лежит в ~/Movies/CapCut. При первом сканировании macOS может
  спросить разрешение на доступ к папке «Фильмы» — нажмите «Разрешить».
  Если вы отказали или окно не появилось:
    Системные настройки → Конфиденциальность и безопасность →
    «Файлы и папки» (или «Полный доступ к диску») → включите приложение.
  Затем нажмите «Обновить» в окне приветствия или в панели. Без доступа
  приложение покажет понятное сообщение и ничего не будет трогать.

Как пользоваться
  1. Закройте CapCut: пока он запущен, очистка недоступна.
  2. Откройте панель — клик по иконке в меню-баре или ⌥⌘K (на Mac с вырезом
     панель также открывается от выреза).
  3. Выберите категории кеша и удерживайте кнопку очистки.
  4. В течение 5 секунд можно нажать «Отменить» — всё вернётся на место.
     Иначе кеш удаляется, и вы увидите, сколько места освобождено.
  Журнал удалений: ~/Library/Logs/AppCore/deletions.jsonl

Сообщить об ошибке
  Меню приложения → «Сообщить об ошибке…». Откроется письмо, а диагностика
  будет скопирована в буфер обмена — вставьте её в письмо (⌘V). Можно
  также выбрать «Сохранить диагностику на рабочий стол». В диагностике нет
  имени пользователя, названий проектов и имён дисков; отправляете её вы
  сами, вручную.

Удаление
  1. Выберите «Выйти» в меню приложения.
  2. Перетащите приложение из «Программ» в Корзину.
  3. Если включали автозапуск: Системные настройки → Основные →
     Объекты входа — удалите приложение из списка.
  4. По желанию удалите журнал ~/Library/Logs/AppCore.


ENGLISH
-------

What it is
  A macOS 14+ utility for video editors. It lives in the menu bar (no Dock
  icon), shows how much disk space CapCut's cache takes per project, and
  clears it safely. Your source media and project files are never touched:
  only known cache folders are removed, first moved to a temporary folder
  with a 5-second Undo window, and only then deleted for good. The app makes
  no network requests.

Install
  1. Unzip the archive (double-click).
  2. Drag the app into your Applications folder.

First launch (Gatekeeper)
  This build is ad-hoc signed and not notarized, so macOS will warn you.
  Use any one of these:
  a) Right-click the app → Open → Open.
  b) Try to open it normally, then go to System Settings → Privacy &
     Security, scroll down and click "Open Anyway".
  c) If macOS says the app is "damaged", run in Terminal:
       xattr -dr com.apple.quarantine "/Applications/@APP_NAME@.app"

Access to the Movies folder
  CapCut's cache lives in ~/Movies/CapCut. On the first scan macOS may ask
  to allow access to the Movies folder — click Allow. If you declined or no
  prompt appeared:
    System Settings → Privacy & Security → Files and Folders (or Full Disk
    Access) → enable the app.
  Then click Refresh in the welcome window or the panel. Without access the
  app shows a clear message and touches nothing.

How to use
  1. Quit CapCut: cleaning is unavailable while it is running.
  2. Open the panel — click the menu bar icon or press ⌥⌘K (on notched Macs
     it also opens from the notch).
  3. Pick cache categories and press and hold the clean button.
  4. Within 5 seconds you can press Undo to put everything back. Otherwise
     the cache is deleted and you see how much space was freed.
  Deletion log: ~/Library/Logs/AppCore/deletions.jsonl

Reporting a bug
  App menu → "Report a Bug…" (Сообщить об ошибке…). An email opens and the
  diagnostics are copied to your clipboard — paste them into the message
  (⌘V). You can also choose "Save diagnostics to Desktop". Diagnostics
  contain no user name, project names or disk names, and nothing is sent
  automatically.

Uninstall
  1. Choose Quit from the app menu.
  2. Drag the app from Applications to the Trash.
  3. If you enabled launch at login: System Settings → General → Login
     Items — remove the app from the list.
  4. Optionally delete the log folder ~/Library/Logs/AppCore.
