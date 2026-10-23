import SwiftUI
import AppCore

/// Root of the menu bar panel. Renders `CleaningViewModel` state; contains no logic of its own.
struct MenuBarPanel: View {
    let model: CleaningViewModel
    @Bindable var settings: AppSettings
    let haptics: any HapticsProviding
    let windows: WindowPresenter?
    let launchAtLogin: LaunchAtLoginModel?
    /// Swipe right on the undo banner, same gesture as in the notch panel.
    @State private var undoSwipe: SwipeCleaner
    @State private var diagnosticsNotice: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        model: CleaningViewModel, settings: AppSettings, haptics: any HapticsProviding,
        windows: WindowPresenter? = nil, launchAtLogin: LaunchAtLoginModel? = nil
    ) {
        self.model = model
        self.settings = settings
        self.haptics = haptics
        self.windows = windows
        self.launchAtLogin = launchAtLogin
        _undoSwipe = State(initialValue: SwipeCleaner(
            direction: .right, tuning: .standard, haptics: haptics, isEnabled: { model.canUndo }
        ) { await model.undo() })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if AppEnvironment.isSandbox { SandboxBanner() }
            DiskHeaderView(diskSpace: model.diskSpace, freedNotice: model.freedNotice)
            Divider()
            content
            Divider()
            footer
        }
        .padding(14)
        .frame(width: 340)
        .task { await model.panelDidAppear() }
        .onDisappear { model.panelDidClose() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            Task { await model.panelDidAppear() }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .loading:
            LoadingSkeleton()
        case .notFound:
            StatusMessage(
                systemImage: "questionmark.folder",
                title: "\(model.provider.displayName) не найден",
                detail: "Папка кеша не найдена. Установите \(model.provider.displayName) и откройте его хотя бы раз."
            )
        case .noAccess:
            NoAccessView(isChecking: model.isScanning) { await model.rescan() }
        case .failed(let detail):
            StatusMessage(systemImage: "exclamationmark.triangle", title: "Не удалось прочитать кеш", detail: detail)
        case .empty:
            StatusMessage(systemImage: "checkmark.circle", title: "Кеш пуст", detail: "Очищать нечего.")
            ProjectsSectionView(rows: model.projectRows)
        case .ready:
            HintedScrollView(maxHeight: 420) {
                VStack(alignment: .leading, spacing: 14) {
                    CacheSectionView(model: model)
                    ProjectsSectionView(rows: model.projectRows)
                }
            }
            CleanControlsView(
                model: model, haptics: haptics, undoSwipe: undoSwipe,
                confirmMode: ConfirmMode.current(twoClicksSetting: settings.confirmWithTwoClicks, reduceMotion: reduceMotion)
            )
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Показывать панель у выреза (⌥⌘K)", isOn: $settings.showNotchPanel)
                .toggleStyle(.checkbox)
                .font(.caption)
            Toggle("Открывать при наведении в полноэкранных приложениях", isOn: $settings.openOnHoverInFullScreen)
                .toggleStyle(.checkbox)
                .font(.caption)
                .disabled(!settings.showNotchPanel)
            Toggle("Подтверждать двумя нажатиями вместо удержания", isOn: $settings.confirmWithTwoClicks)
                .toggleStyle(.checkbox)
                .font(.caption)
            Toggle("Тактильный отклик при жестах", isOn: $settings.hapticsEnabled)
                .toggleStyle(.checkbox)
                .font(.caption)
                .disabled(!settings.showNotchPanel)
            if let launchAtLogin {
                Toggle("Запускать при входе в систему", isOn: Binding(
                    get: { launchAtLogin.isOn }, set: { launchAtLogin.setOn($0) }
                ))
                .toggleStyle(.checkbox)
                .font(.caption)
                LoginItemNotes(model: launchAtLogin)
            }
            HStack {
                Button("Показать приветствие") { windows?.showWelcome() }
                Button("О программе") { windows?.showAbout() }
            }
            .buttonStyle(.link)
            .font(.caption)
            diagnosticsSection
            footerButtons
        }
    }

    private var diagnosticsSection: some View {
        let actions = DiagnosticsActions(model: model, settings: settings)
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Button("Сообщить об ошибке…") { diagnosticsNotice = actions.reportBug() }
                Button("Сохранить диагностику на рабочий стол") { diagnosticsNotice = actions.saveToDesktop() }
            }
            .buttonStyle(.link)
            .font(.caption)
            if let diagnosticsNotice {
                Text(diagnosticsNotice)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var footerButtons: some View {
        HStack {
            Button("Обновить") { Task { await model.rescan() } }
                .disabled(model.isScanning)
            if model.isScanning { ProgressView().controlSize(.small) }
            Spacer()
            Button("Выйти") { NSApplication.shared.terminate(nil) }
                .keyboardShortcut("q")
        }
    }
}
