import Foundation

/// Texts of the one panel screen (the notch panel and the popover share it), kept in one place so they can
/// move to translation files together.
public enum PanelText {
    /// Nothing to show: every editor is empty or not installed.
    public static let allCleanTitle = "Всё чисто"
    public static let allCleanDetail = "Кеш видеоредакторов пуст"

    /// Short status at the right end of an editor row, in place of its size.
    public static let rowRunning = "запущен"
    public static let rowNoAccess = "нет доступа"
    public static let rowFailed = "ошибка чтения"
    /// VoiceOver value of a row's checkbox.
    public static let rowChecked = "отмечен"
    public static let rowUnchecked = "не отмечен"

    /// Why "Очистить" is unavailable.
    public static let nothingChecked = "Отметьте, что очистить"
    public static let nothingToClean = "Нет данных для очистки"
    public static let cleaningInProgress = "Идёт очистка"
    public static let waitForUndoWindow = "Дождитесь окончания окна отмены"
    public static let pleaseWait = "Подождите…"

    /// The two-click confirmation on the card, e.g. "Удалить 432 МБ?".
    public static func confirmShort(bytes: Int64) -> String { "Удалить \(SizeFormatter.string(fromBytes: bytes))?" }

    /// Counter while cleaning: the big number is what is freed so far, this is the small "из 729 МБ" next to it.
    public static func cleaningOutOf(total: Int64) -> String { "из \(SizeFormatter.string(fromBytes: total))" }
    /// The big number while cleaning, in the unit of the total.
    public static func cleaningFreed(bytes: Int64, total: Int64) -> String {
        SizeFormatter.string(fromBytes: bytes, matching: total)
    }
    /// The big number before the total is known (the stage just started).
    public static let cleaningStartAmount = "0 МБ"
    /// Shown before the first real progress, while the files are being prepared.
    public static let cleaningPreparing = "Очищаем…"

    /// Right-click menu of the menu bar icon.
    public static let menuSettings = "Настройки…"
    public static let menuShowWelcome = "Показать приветствие"
    public static let menuAbout = "О программе"
    public static let menuReportBug = "Сообщить об ошибке…"
    public static let menuSaveDiagnostics = "Сохранить диагностику на рабочий стол"
    public static let menuRefresh = "Обновить размеры"
    public static let menuQuit = "Выйти"

    /// Settings window.
    public static let settingsTitle = "Настройки"
    public static let settingsShowNotchPanel = "Показывать панель у выреза (⌥⌘K)"
    public static let settingsOpenOnHover = "Открывать при наведении в полноэкранных приложениях"
    public static let settingsConfirmWithTwoClicks = "Подтверждать двумя нажатиями вместо удержания"
    public static let settingsHaptics = "Тактильный отклик при жестах"
    public static let settingsLaunchAtLogin = "Запускать при входе в систему"
    public static let settingsFolderAccess = "Доступ к папкам"
    /// Under a chip that says "нет доступа" when nothing else can be cleaned: where to fix it.
    public static let noAccessHint = "Нет доступа к папке: откройте «Настройки…» в меню значка"
    /// Result of a menu action that has no window of its own.
    public static let diagnosticsAlertTitle = "Диагностика"
}
