import SwiftUI
import AppCore

/// Root of the menu bar popover: the same screen as the notch panel (the checked amount with "Очистить",
/// or "Всё чисто"; the shown editors with their checkboxes), then the projects, the free space and the
/// settings. Renders `CleaningCoordinator` state; contains no logic of its own.
struct MenuBarPanel: View {
    let coordinator: CleaningCoordinator
    @Bindable var settings: AppSettings
    let haptics: any HapticsProviding
    let windows: WindowPresenter?
    let launchAtLogin: LaunchAtLoginModel?

    @State private var diagnosticsNotice: String?

    /// The editor whose cleaning stages and free space are shown: the one being cleaned, if any.
    private var model: CleaningViewModel { coordinator.activeModel }
    private var projectRows: [ProjectRow] { coordinator.models.flatMap(\.projectRows) }
    private var isScanning: Bool { coordinator.models.contains(where: \.isScanning) }

    /// The first shown editor whose folder cannot be read: the popover explains how to give access.
    private var lockedModel: CleaningViewModel? {
        coordinator.shownEditorRows.first { $0.status == .noAccess }.flatMap { coordinator.model(forProviderID: $0.id) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: NotchTheme.Spacing.m) {
            if AppEnvironment.isSandbox { SandboxBanner() }
            PopoverCleaningArea(
                coordinator: coordinator, model: model, haptics: haptics,
                confirmWithTwoClicks: settings.confirmWithTwoClicks
            )
            // A fresh area per editor: its own undo gesture and lifecycle.
            .id(model.provider.id)
            if coordinator.panelContent == .editors {
                EditorRows(coordinator: coordinator)
                    .padding(.horizontal, -NotchTheme.Spacing.cardInset)
            }
            if let lockedModel {
                NoAccessView(isChecking: lockedModel.isScanning) { await lockedModel.rescan() }
            }
            if !projectRows.isEmpty {
                HintedScrollView(maxHeight: NotchTheme.Size.popoverListHeight) {
                    ProjectsSectionView(rows: projectRows)
                }
            }
            Divider()
            DiskHeaderView(diskSpace: model.diskSpace, freedNotice: model.freedNotice)
            Divider()
            footer
        }
        .padding(NotchTheme.Spacing.popover)
        .frame(width: NotchTheme.Size.popoverWidth)
        .task { await appear() }
        .onDisappear { for editor in coordinator.models { editor.panelDidClose() } }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            Task { await appear() }
        }
    }

    /// Every editor's row is on screen: each one refreshes its running state and scans once.
    private func appear() async {
        for editor in coordinator.models { await editor.panelDidAppear() }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: NotchTheme.Spacing.s) {
            Group {
                Toggle("Показывать панель у выреза (⌥⌘K)", isOn: $settings.showNotchPanel)
                Toggle("Открывать при наведении в полноэкранных приложениях", isOn: $settings.openOnHoverInFullScreen)
                    .disabled(!settings.showNotchPanel)
                Toggle("Подтверждать двумя нажатиями вместо удержания", isOn: $settings.confirmWithTwoClicks)
                Toggle("Тактильный отклик при жестах", isOn: $settings.hapticsEnabled)
                    .disabled(!settings.showNotchPanel)
                if let launchAtLogin {
                    Toggle("Запускать при входе в систему", isOn: Binding(
                        get: { launchAtLogin.isOn }, set: { launchAtLogin.setOn($0) }
                    ))
                    LoginItemNotes(model: launchAtLogin)
                }
            }
            .toggleStyle(.checkbox)
            .font(NotchTheme.Typography.caption)
            HStack {
                Button("Показать приветствие") { windows?.showWelcome() }
                Button("О программе") { windows?.showAbout() }
            }
            .buttonStyle(.link)
            .font(NotchTheme.Typography.caption)
            diagnosticsSection
            footerButtons
        }
    }

    private var diagnosticsSection: some View {
        let actions = DiagnosticsActions(model: model, settings: settings)
        return VStack(alignment: .leading, spacing: NotchTheme.Spacing.xs) {
            HStack {
                Button("Сообщить об ошибке…") { diagnosticsNotice = actions.reportBug() }
                Button("Сохранить диагностику на рабочий стол") { diagnosticsNotice = actions.saveToDesktop() }
            }
            .buttonStyle(.link)
            .font(NotchTheme.Typography.caption)
            if let diagnosticsNotice {
                Text(diagnosticsNotice)
                    .font(NotchTheme.Typography.caption)
                    .foregroundStyle(NotchTheme.Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var footerButtons: some View {
        HStack {
            Button("Обновить") {
                Task { for editor in coordinator.models { await editor.rescan() } }
            }
            .disabled(isScanning)
            if isScanning { ProgressView().controlSize(.small) }
            Spacer()
            Button("Выйти") { NSApplication.shared.terminate(nil) }
                .keyboardShortcut("q")
        }
    }
}
