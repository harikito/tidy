import Foundation

/// Texts of the one panel screen (the notch panel and the popover share it), kept in one place so they can
/// move to translation files together.
public enum PanelText {
    /// Nothing to show: every editor is empty or not installed.
    public static let allCleanTitle = L10n.string("panel.allClean.title")
    public static let allCleanDetail = L10n.string("panel.allClean.detail")

    /// Short status at the right end of an editor row, in place of its size.
    public static let rowRunning = L10n.string("panel.row.running")
    public static let rowNoAccess = L10n.string("panel.row.noAccess")
    public static let rowFailed = L10n.string("panel.row.failed")
    /// VoiceOver value of a row's checkbox.
    public static let rowChecked = L10n.string("panel.row.checked")
    public static let rowUnchecked = L10n.string("panel.row.unchecked")

    /// Why "Очистить" is unavailable.
    public static let nothingChecked = L10n.string("panel.disabled.nothingChecked")
    public static let nothingToClean = L10n.string("panel.disabled.nothingToClean")
    public static let cleaningInProgress = L10n.string("panel.disabled.cleaning")
    public static let waitForUndoWindow = L10n.string("panel.disabled.waitForUndo")
    public static let pleaseWait = L10n.string("panel.disabled.pleaseWait")

    /// The two-click confirmation on the card, e.g. "Удалить 432 МБ?".
    public static func confirmShort(bytes: Int64) -> String { L10n.string("panel.confirm.short \(SizeFormatter.string(fromBytes: bytes))") }

    /// Counter while cleaning: the big number is what is freed so far, this is the small "из 729 МБ" next to it.
    public static func cleaningOutOf(total: Int64) -> String {
        L10n.string("panel.cleaning.outOf \(SizeFormatter.string(fromBytes: total))")
    }
    /// The big number while cleaning, in the unit of the total.
    public static func cleaningFreed(bytes: Int64, total: Int64) -> String {
        SizeFormatter.string(fromBytes: bytes, matching: total)
    }
    /// The big number before the total is known (the stage just started).
    public static let cleaningStartAmount = L10n.string("panel.cleaning.startAmount")
    /// Shown before the first real progress, while the files are being prepared.
    public static let cleaningPreparing = L10n.string("panel.cleaning.preparing")

    /// Right-click menu of the menu bar icon.
    public static let menuSettings = L10n.string("menu.settings")
    public static let menuShowWelcome = L10n.string("menu.showWelcome")
    public static let menuAbout = L10n.string("menu.about")
    public static let menuReportBug = L10n.string("menu.reportBug")
    public static let menuSaveDiagnostics = L10n.string("menu.saveDiagnostics")
    public static let menuRefresh = L10n.string("menu.refresh")
    public static let menuQuit = L10n.string("menu.quit")

    /// Settings window.
    public static let settingsTitle = L10n.string("settings.title")
    public static let settingsShowNotchPanel = L10n.string("settings.showNotchPanel")
    public static let settingsOpenOnHover = L10n.string("settings.openOnHover")
    public static let settingsConfirmWithTwoClicks = L10n.string("settings.confirmWithTwoClicks")
    public static let settingsHaptics = L10n.string("settings.haptics")
    public static let settingsLaunchAtLogin = L10n.string("settings.launchAtLogin")
    public static let settingsFolderAccess = L10n.string("settings.folderAccess")
    /// Under a chip that says "нет доступа" when nothing else can be cleaned: where to fix it.
    public static let noAccessHint = L10n.string("settings.noAccessHint")
    /// Result of a menu action that has no window of its own.
    public static let diagnosticsAlertTitle = L10n.string("diagnostics.alert.title")
}
