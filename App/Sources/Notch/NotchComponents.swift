import AppKit
import SwiftUI
import AppCore

/// The one big thing on screen: "7,2" large with "ГБ" small and muted next to it. Also used for the
/// percentage while cleaning ("42 %"). Digits are monospaced and roll when the value changes.
struct HeroAmount: View {
    /// A formatted amount with the unit after the last space, e.g. "432 МБ".
    let text: String
    var isCompact = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func split(_ text: String) -> (number: String, unit: String) {
        guard let space = text.lastIndex(of: " ") else { return (text, "") }
        return (String(text[..<space]), String(text[text.index(after: space)...]))
    }

    var body: some View {
        let parts = Self.split(text)
        let type = NotchTheme.Typography.self
        HStack(alignment: .firstTextBaseline, spacing: NotchTheme.Spacing.xs) {
            Text(parts.number)
                .font(isCompact ? type.heroCompact : type.hero)
                .tracking(isCompact ? type.heroCompactTracking : type.heroTracking)
                .foregroundStyle(NotchTheme.Palette.textPrimary)
                .contentTransition(.numericText())
            if !parts.unit.isEmpty {
                Text(parts.unit)
                    .font(isCompact ? type.heroCompactUnit : type.heroUnit)
                    .foregroundStyle(NotchTheme.Palette.textSecondary)
            }
        }
        .lineLimit(1)
        .fixedSize()
        .animation(reduceMotion ? nil : NotchMotion.counter, value: text)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
    }
}

/// Capsule buttons: the one prominent action (ink on the surface), a quiet secondary one, and the
/// destructive confirmation. All are at least `Size.minHit` tall.
struct CapsuleButtonStyle: ButtonStyle {
    enum Kind { case primary, quiet, danger }

    var kind: Kind = .primary
    var fillsWidth = false

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(NotchTheme.Typography.bodyStrong)
            .lineLimit(1)
            .foregroundStyle(isEnabled ? foreground : NotchTheme.Palette.textTertiary)
            .padding(.horizontal, NotchTheme.Spacing.buttonSide)
            .frame(maxWidth: fillsWidth ? .infinity : nil, minHeight: NotchTheme.Size.minHit)
            .background(isEnabled ? background : NotchTheme.Palette.fill, in: Capsule())
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed ? NotchMotion.pressScale : 1)
            .animation(NotchMotion.press, value: configuration.isPressed)
    }

    private var foreground: Color {
        switch kind {
        case .primary: NotchTheme.Palette.onAction
        case .quiet: NotchTheme.Palette.textPrimary
        case .danger: NotchTheme.Palette.onZone
        }
    }

    private var background: Color {
        switch kind {
        case .primary: NotchTheme.Palette.action
        case .quiet: NotchTheme.Palette.fillStrong
        case .danger: NotchTheme.Palette.cleanZone
        }
    }
}

/// The editors the app knows, one compact row each: the app's own icon, its name and what it can free.
/// Tapping a row shows that editor; rows are locked while the shown editor is cleaning, so a switch cannot
/// hide an undo window. Shared by the notch panel and the popover, which follow the same coordinator.
struct EditorRows: View {
    let coordinator: CleaningCoordinator

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isLocked: Bool { coordinator.activeModel.isBusy || coordinator.isCleaningAll }

    var body: some View {
        let rows = coordinator.editorRows
        if rows.count > NotchTheme.Size.maxEditorRows {
            ScrollView { list(rows) }
                .frame(height: CGFloat(NotchTheme.Size.maxEditorRows) * NotchTheme.Size.editorRow)
        } else {
            list(rows)
        }
    }

    /// Only the app the cache belongs to (the first ID): another app that merely shares the cache must not
    /// lend its icon to an editor that is not installed.
    private func iconBundleIDs(forProviderID id: String) -> [String] {
        Array((coordinator.model(forProviderID: id)?.provider.location.allBundleIDs ?? []).prefix(1))
    }

    private func list(_ rows: [CleaningCoordinator.EditorRow]) -> some View {
        VStack(spacing: 0) {
            ForEach(rows) { row in
                let isDisabled = isLocked && !row.isActive
                Button {
                    coordinator.select(providerID: row.id)
                } label: {
                    EditorRowLabel(
                        row: row,
                        bundleIDs: iconBundleIDs(forProviderID: row.id)
                    )
                    .opacity(isDisabled ? NotchTheme.Opacity.locked : 1)
                }
                .buttonStyle(.plain)
                .disabled(isDisabled)
                .help(row.detail)
                .accessibilityLabel("\(row.title), \(row.detail)\(row.isRunning ? ", запущен" : "")")
                .accessibilityAddTraits(row.isActive ? .isSelected : [])
            }
        }
        // On the list, not per row: the selection and the sizes move on the same spring.
        .animation(NotchMotion.choose(NotchMotion.row, reduceMotion: reduceMotion), value: rows)
    }
}

private struct EditorRowLabel: View {
    let row: CleaningCoordinator.EditorRow
    let bundleIDs: [String]

    private var titleColor: Color {
        switch row.status {
        case .notFound: NotchTheme.Palette.textTertiary
        case .empty, .checking: NotchTheme.Palette.textSecondary
        case .ready, .noAccess, .failed: NotchTheme.Palette.textPrimary
        }
    }

    var body: some View {
        HStack(spacing: NotchTheme.Spacing.s) {
            EditorIcon(bundleIDs: bundleIDs, isDimmed: row.status == .notFound)
            Text(row.title)
                .font(NotchTheme.Typography.body)
                .foregroundStyle(titleColor)
                .lineLimit(1)
            if row.isRunning {
                Text("запущен")
                    .font(NotchTheme.Typography.caption)
                    .foregroundStyle(NotchTheme.Palette.warning)
                    .fixedSize()
            }
            Spacer(minLength: NotchTheme.Spacing.s)
            EditorRowTrailing(row: row)
        }
        .padding(.horizontal, NotchTheme.Spacing.s)
        .frame(height: NotchTheme.Size.editorRow)
        .background(
            row.isActive ? NotchTheme.Palette.fill : .clear,
            in: RoundedRectangle(cornerRadius: NotchTheme.Radius.row, style: .continuous)
        )
        .contentShape(Rectangle())
    }
}

/// The right end of an editor row: the size when there is one, otherwise a small symbol instead of a status
/// phrase, and nothing at all for an editor that is not installed. The full wording ("Проверяем…",
/// "Нет доступа") stays in the tooltip and the VoiceOver label.
private struct EditorRowTrailing: View {
    let row: CleaningCoordinator.EditorRow

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            switch row.status {
            case .ready:
                Text(row.detail)
                    .font(NotchTheme.Typography.bodyDigits)
                    .foregroundStyle(row.isActive ? NotchTheme.Palette.textPrimary : NotchTheme.Palette.textSecondary)
                    .contentTransition(.numericText())
                    .fixedSize()
                    .transition(symbolTransition)
            case .checking: symbol("ellipsis", NotchTheme.Palette.textTertiary)
            case .empty: symbol("checkmark", NotchTheme.Palette.textTertiary)
            case .noAccess: symbol("lock.fill", NotchTheme.Palette.warning)
            case .failed: symbol("exclamationmark.triangle.fill", NotchTheme.Palette.danger)
            case .notFound: EmptyView()
            }
        }
        .accessibilityHidden(true)
    }

    private func symbol(_ name: String, _ color: Color) -> some View {
        Image(systemName: name)
            .font(NotchTheme.Typography.icon)
            .foregroundStyle(color)
            .id(name)
            .transition(symbolTransition)
    }

    private var symbolTransition: AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: NotchMotion.rowSymbolScale))
    }
}

/// The editor's own icon from its app bundle; a quiet placeholder when the app is not installed.
struct EditorIcon: View {
    let bundleIDs: [String]
    var isDimmed = false

    var body: some View {
        Group {
            if let icon = EditorIconCache.icon(for: bundleIDs) {
                Image(nsImage: icon).resizable().interpolation(.high)
            } else {
                RoundedRectangle(cornerRadius: NotchTheme.Radius.icon, style: .continuous)
                    .fill(NotchTheme.Palette.fill)
                    .overlay {
                        Image(systemName: "film")
                            .font(NotchTheme.Typography.caption)
                            .foregroundStyle(NotchTheme.Palette.textTertiary)
                    }
            }
        }
        .frame(width: NotchTheme.Size.appIcon, height: NotchTheme.Size.appIcon)
        .saturation(isDimmed ? 0 : 1)
        .opacity(isDimmed ? NotchTheme.Opacity.locked : 1)
        .accessibilityHidden(true)
    }
}

/// Looks an installed app up by bundle ID (Launch Services, read-only) and keeps its icon.
@MainActor
enum EditorIconCache {
    private static var icons: [String: NSImage?] = [:]
    /// Releases tried for an ID pattern ending in `*`: Adobe apps carry the release number in the ID.
    private static let releases = (20...32).reversed().map(String.init)

    static func icon(for bundleIDs: [String]) -> NSImage? {
        let key = bundleIDs.joined(separator: "|")
        if let known = icons[key] { return known }
        let workspace = NSWorkspace.shared
        let url = bundleIDs.lazy.flatMap(candidates)
            .compactMap { workspace.urlForApplication(withBundleIdentifier: $0) }
            .first
        let icon = url.map { workspace.icon(forFile: $0.path) }
        icons[key] = icon
        return icon
    }

    private static func candidates(_ bundleID: String) -> [String] {
        guard bundleID.hasSuffix("*") else { return [bundleID] }
        let prefix = String(bundleID.dropLast())
        let exact = prefix.hasSuffix(".") ? String(prefix.dropLast()) : prefix
        return [exact] + releases.map { prefix + $0 }
    }
}

/// A state with nothing to count: an icon in a quiet circle, a title and, only where it tells the user what
/// to do, one more line.
struct StatusBlock: View {
    enum Tone { case neutral, muted, warning, danger }

    let systemImage: String
    let title: String
    var detail: String?
    var tone: Tone = .neutral
    var minHeight: CGFloat = NotchTheme.Size.card

    private var tint: Color {
        switch tone {
        case .neutral: NotchTheme.Palette.textSecondary
        case .muted: NotchTheme.Palette.textTertiary
        case .warning: NotchTheme.Palette.warning
        case .danger: NotchTheme.Palette.danger
        }
    }

    var body: some View {
        HStack(spacing: NotchTheme.Spacing.m) {
            Image(systemName: systemImage)
                .font(NotchTheme.Typography.statusIcon)
                .foregroundStyle(tint)
                .frame(width: NotchTheme.Size.statusBadge, height: NotchTheme.Size.statusBadge)
                .background(NotchTheme.Palette.fill, in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: NotchTheme.Spacing.xxs) {
                Text(title)
                    .font(NotchTheme.Typography.title)
                    .foregroundStyle(tone == .muted ? NotchTheme.Palette.textSecondary : NotchTheme.Palette.textPrimary)
                if let detail {
                    Text(detail)
                        .font(NotchTheme.Typography.caption)
                        .foregroundStyle(NotchTheme.Palette.textSecondary)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: minHeight)
        .accessibilityElement(children: .combine)
    }
}

/// While the cache is being measured: the place of the big number breathes, with one line under it.
struct MeasuringPlaceholder: View {
    @State private var isDim = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: NotchTheme.Spacing.s) {
            RoundedRectangle(cornerRadius: NotchTheme.Radius.placeholder, style: .continuous)
                .fill(NotchTheme.Palette.fillStrong)
                .frame(width: NotchTheme.Size.heroSkeleton.width, height: NotchTheme.Size.heroSkeleton.height)
                .opacity(isDim ? NotchTheme.Opacity.skeletonLow : 1)
            Text("Считаем кеш…")
                .font(NotchTheme.Typography.caption)
                .foregroundStyle(NotchTheme.Palette.textSecondary)
        }
        .frame(maxWidth: .infinity, minHeight: NotchTheme.Size.card, alignment: .leading)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(NotchMotion.skeletonPulse.repeatForever(autoreverses: true)) { isDim = true }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Считаем кеш")
    }
}

/// A ring that drains over the undo window with the whole seconds left inside it. It warms up for the last
/// stretch of the window.
struct CountdownRing: View {
    let fraction: Double
    let warmth: Double
    let seconds: Int

    var body: some View {
        ZStack {
            Circle().stroke(NotchTheme.Palette.track, lineWidth: NotchTheme.Size.ringLine)
            arc(NotchTheme.Palette.textPrimary).opacity(1 - warmth)
            arc(NotchTheme.Palette.warning).opacity(warmth)
            Text("\(seconds)")
                .font(NotchTheme.Typography.ringDigits)
                .foregroundStyle(NotchTheme.Palette.textPrimary)
        }
        .frame(width: NotchTheme.Size.ring, height: NotchTheme.Size.ring)
    }

    private func arc(_ color: Color) -> some View {
        Circle()
            .trim(from: 0, to: fraction)
            .stroke(color, style: StrokeStyle(lineWidth: NotchTheme.Size.ringLine, lineCap: .round))
            .rotationEffect(.degrees(-90))
    }
}

extension DiskUsageLevel {
    /// Free-space bar: neutral while there is room, orange from 80 %, red from 90 %.
    var color: Color {
        switch self {
        case .normal: NotchTheme.Palette.meter
        case .warning: NotchTheme.Palette.warning
        case .critical: NotchTheme.Palette.danger
        }
    }
}
