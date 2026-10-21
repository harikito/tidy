import SwiftUI
import AppCore

/// First-run welcome: what the app does, whether it can read CapCut's folder, and the launch-at-login switch.
struct WelcomeView: View {
    let access: CapCutAccessModel
    let launchAtLogin: LaunchAtLoginModel
    let onFinish: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                Image(nsImage: NSApplication.shared.applicationIconImage)
                    .resizable()
                    .frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Добро пожаловать в \(AppEnvironment.displayName)").font(.title2.weight(.semibold))
                    Text("Кеш CapCut под контролем").foregroundStyle(.secondary)
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                point("internaldrive", "Показывает, сколько места занимает кеш CapCut, и очищает его одним жестом.")
                point("lock.shield", "Трогает только папки кеша. Исходники и файлы проектов остаются нетронутыми.")
                point("arrow.uturn.backward", "Любую очистку можно отменить в течение 5 секунд.")
                point("menubar.rectangle", "Значок в меню-баре и панель у выреза (⌥⌘K).")
            }
            Divider()
            AccessCheckView(access: access)
            Toggle("Запускать при входе в систему", isOn: Binding(
                get: { launchAtLogin.isOn }, set: { launchAtLogin.setOn($0) }
            ))
            LoginItemNotes(model: launchAtLogin)
            HStack {
                Spacer()
                Button("Начать", action: onFinish).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 460)
        .task { await access.recheck() }
    }

    private func point(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol).frame(width: 22).foregroundStyle(Color.accentColor)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// "Доступ к ~/Movies/CapCut": status, the shortcut to Full Disk Access, and a re-check.
struct AccessCheckView: View {
    let access: CapCutAccessModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: symbol).foregroundStyle(tint).frame(width: 20)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Доступ к ~/Movies/CapCut").font(.headline)
                    Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack {
                if access.access == .denied, let url = PrivacySettings.fullDiskAccessURL {
                    Button("Открыть настройки конфиденциальности") { NSWorkspace.shared.open(url) }
                }
                Button("Проверить снова") { Task { await access.recheck() } }
                    .disabled(access.isChecking)
                if access.isChecking { ProgressView().controlSize(.small) }
            }
        }
    }

    private var symbol: String {
        switch access.access {
        case nil: return "hourglass"
        case .granted?: return "checkmark.circle.fill"
        case .notInstalled?: return "questionmark.folder"
        case .denied?: return "lock.fill"
        case .unreadable?: return "exclamationmark.triangle.fill"
        }
    }

    private var tint: Color {
        switch access.access {
        case .granted?: return .green
        case .denied?, .unreadable?: return .orange
        default: return .secondary
        }
    }

    private var detail: String {
        switch access.access {
        case nil:
            return "Проверяем…"
        case .granted?:
            return "Доступ есть."
        case .notInstalled?:
            return "Папка не найдена. Установите CapCut и откройте его хотя бы раз."
        case .denied?:
            return "macOS не пускает приложение в папку. Включите его в «Конфиденциальность и безопасность» → "
                + "«Полный доступ к диску», затем нажмите «Проверить снова»."
        case .unreadable(let reason)?:
            return "Не удалось прочитать папку: \(reason)"
        }
    }
}

/// Hints under the launch-at-login switch: approval pending or a failed registration.
struct LoginItemNotes: View {
    let model: LaunchAtLoginModel

    var body: some View {
        if model.needsApproval {
            Text("Разрешите запуск в «Системные настройки» → «Основные» → «Объекты входа».")
                .font(.caption).foregroundStyle(.secondary)
        }
        if let message = model.errorMessage {
            Text("Не удалось изменить автозапуск: \(message)").font(.caption).foregroundStyle(.orange)
        }
    }
}
