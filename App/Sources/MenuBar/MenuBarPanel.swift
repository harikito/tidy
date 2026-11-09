import SwiftUI
import AppCore

/// Root of the menu bar panel: the editor list (when there is more than one editor) above the active editor's panel.
struct MenuBarPanel: View {
    let coordinator: CleaningCoordinator
    @Bindable var settings: AppSettings
    let haptics: any HapticsProviding
    let windows: WindowPresenter?
    let launchAtLogin: LaunchAtLoginModel?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if coordinator.hasChoice {
                VStack(alignment: .leading, spacing: NotchTheme.Spacing.m) {
                    if AppEnvironment.isSandbox { SandboxBanner() }
                    EditorListView(coordinator: coordinator)
                    CleanAllView(coordinator: coordinator)
                }
                .padding(.horizontal, NotchTheme.Spacing.popover)
                .padding(.top, NotchTheme.Spacing.popover)
                Divider().padding(.top, NotchTheme.Spacing.m)
            }
            EditorPanel(
                model: coordinator.activeModel, settings: settings, haptics: haptics,
                windows: windows, launchAtLogin: launchAtLogin,
                // With several editors the big number above is their total; with one, it is this editor's.
                isStandalone: !coordinator.hasChoice
            )
            // A fresh panel per editor: its own undo gesture, scroll position and lifecycle.
            .id(coordinator.activeModel.provider.id)
        }
        .frame(width: NotchTheme.Size.popoverWidth)
        .task { await coordinator.prepareAll() }
    }
}

/// The panel for one editor. Renders `CleaningViewModel` state; contains no logic of its own.
struct EditorPanel: View {
    let model: CleaningViewModel
    @Bindable var settings: AppSettings
    let haptics: any HapticsProviding
    let windows: WindowPresenter?
    let launchAtLogin: LaunchAtLoginModel?
    /// The only editor: the panel carries the big number and the sandbox banner itself.
    let isStandalone: Bool
    /// Swipe right on the undo banner, same gesture as in the notch panel.
    @State private var undoSwipe: SwipeCleaner
    @State private var diagnosticsNotice: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        model: CleaningViewModel, settings: AppSettings, haptics: any HapticsProviding,
        windows: WindowPresenter? = nil, launchAtLogin: LaunchAtLoginModel? = nil, isStandalone: Bool = true
    ) {
        self.model = model
        self.settings = settings
        self.haptics = haptics
        self.windows = windows
        self.launchAtLogin = launchAtLogin
        self.isStandalone = isStandalone
        _undoSwipe = State(initialValue: SwipeCleaner(
            direction: .right, tuning: .standard, haptics: haptics, isEnabled: { model.canUndo }
        ) { await model.undo() })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: NotchTheme.Spacing.m) {
            if isStandalone, AppEnvironment.isSandbox { SandboxBanner() }
            if isStandalone, model.state == .ready { hero }
            content
            Divider()
            DiskHeaderView(diskSpace: model.diskSpace, freedNotice: model.freedNotice)
            Divider()
            footer
        }
        .padding(NotchTheme.Spacing.popover)
        .frame(width: NotchTheme.Size.popoverWidth)
        .task { await model.panelDidAppear() }
        .onDisappear { model.panelDidClose() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            Task { await model.panelDidAppear() }
        }
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 0) {
            HeroAmount(text: SizeFormatter.string(fromBytes: model.cleanableBytes))
            Text("можно освободить")
                .font(NotchTheme.Typography.caption)
                .foregroundStyle(NotchTheme.Palette.textSecondary)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .loading:
            LoadingSkeleton()
        case .notFound:
            StatusBlock(
                systemImage: "questionmark.folder",
                title: "\(model.provider.displayName) не найден",
                detail: "Папка кеша не найдена. Установите \(model.provider.displayName) и откройте его хотя бы раз.",
                tone: .muted
            )
        case .noAccess:
            NoAccessView(isChecking: model.isScanning) { await model.rescan() }
        case .failed(let detail):
            StatusBlock(
                systemImage: "exclamationmark.triangle.fill", title: "Не удалось прочитать кеш", detail: detail,
                tone: .danger
            )
        case .empty:
            StatusBlock(systemImage: "checkmark", title: "Кеш пуст")
            ProjectsSectionView(rows: model.projectRows)
        case .ready:
            HintedScrollView(maxHeight: NotchTheme.Size.popoverListHeight) {
                VStack(alignment: .leading, spacing: NotchTheme.Spacing.l) {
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
            Button("Обновить") { Task { await model.rescan() } }
                .disabled(model.isScanning)
            if model.isScanning { ProgressView().controlSize(.small) }
            Spacer()
            Button("Выйти") { NSApplication.shared.terminate(nil) }
                .keyboardShortcut("q")
        }
    }
}
