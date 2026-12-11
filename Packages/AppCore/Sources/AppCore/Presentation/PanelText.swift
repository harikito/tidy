import Foundation

/// Texts of the one panel screen (the notch panel and the popover share it), kept in one place so they can
/// move to translation files together.
public enum PanelText {
    /// Nothing to show: every editor is empty or not installed.
    public static var allCleanTitle: String { L10n.string("panel.allClean.title") }
    public static var allCleanDetail: String { L10n.string("panel.allClean.detail") }

    /// Short status at the right end of an editor row, in place of its size.
    public static var rowRunning: String { L10n.string("panel.row.running") }
    public static var rowNoAccess: String { L10n.string("panel.row.noAccess") }
    public static var rowFailed: String { L10n.string("panel.row.failed") }
    /// VoiceOver value of a row's checkbox.
    public static var rowChecked: String { L10n.string("panel.row.checked") }
    public static var rowUnchecked: String { L10n.string("panel.row.unchecked") }

    /// Why "Очистить" is unavailable.
    public static var nothingChecked: String { L10n.string("panel.disabled.nothingChecked") }
    public static var nothingToClean: String { L10n.string("panel.disabled.nothingToClean") }
    public static var cleaningInProgress: String { L10n.string("panel.disabled.cleaning") }
    public static var waitForUndoWindow: String { L10n.string("panel.disabled.waitForUndo") }
    public static var pleaseWait: String { L10n.string("panel.disabled.pleaseWait") }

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
    public static var cleaningStartAmount: String { L10n.string("panel.cleaning.startAmount") }
    /// Shown before the first real progress, while the files are being prepared.
    public static var cleaningPreparing: String { L10n.string("panel.cleaning.preparing") }

    /// Right-click menu of the menu bar icon.
    public static var menuSettings: String { L10n.string("menu.settings") }
    public static var menuShowWelcome: String { L10n.string("menu.showWelcome") }
    public static var menuAbout: String { L10n.string("menu.about") }
    public static var menuReportBug: String { L10n.string("menu.reportBug") }
    public static var menuSaveDiagnostics: String { L10n.string("menu.saveDiagnostics") }
    public static var menuRefresh: String { L10n.string("menu.refresh") }
    public static var menuQuit: String { L10n.string("menu.quit") }

    /// Settings window.
    public static var settingsTitle: String { L10n.string("settings.title") }
    public static var settingsShowNotchPanel: String { L10n.string("settings.showNotchPanel") }
    public static var settingsOpenOnHover: String { L10n.string("settings.openOnHover") }
    public static var settingsConfirmWithTwoClicks: String { L10n.string("settings.confirmWithTwoClicks") }
    public static var settingsHaptics: String { L10n.string("settings.haptics") }
    public static var settingsLaunchAtLogin: String { L10n.string("settings.launchAtLogin") }
    public static var settingsFolderAccess: String { L10n.string("settings.folderAccess") }
    /// Under a chip that says "нет доступа" when nothing else can be cleaned: where to fix it.
    public static var noAccessHint: String { L10n.string("settings.noAccessHint") }
    /// Result of a menu action that has no window of its own.
    public static var diagnosticsAlertTitle: String { L10n.string("diagnostics.alert.title") }
}
