import AppKit
import SwiftUI
import AppCore

/// The one big thing on screen: "7,2" large with "ГБ" small and muted next to it. Also used for the
/// percentage while cleaning ("42 %"). Digits are monospaced and roll when the value changes.
struct HeroAmount: View {
    /// A formatted amount with the unit after the last space, e.g. "432 МБ".
    let text: String
    var isCompact = false
    /// False for a value that changes many times a second (the cleaning counter): no digit roll, no animation.
    var animatesChanges = true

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
                .contentTransition(animatesChanges ? .numericText() : .identity)
            if !parts.unit.isEmpty {
                Text(parts.unit)
                    .font(isCompact ? type.heroCompactUnit : type.heroUnit)
                    .foregroundStyle(NotchTheme.Palette.textSecondary)
            }
        }
        .lineLimit(1)
        .fixedSize()
        .animation(reduceMotion || !animatesChanges ? nil : NotchMotion.counter, value: text)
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
    @Environment(\.notchSurface) private var surface

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(NotchTheme.Typography.bodyStrong)
            .lineLimit(1)
            .foregroundStyle(isEnabled ? foreground : NotchTheme.Palette.textTertiary)
            .padding(.horizontal, NotchTheme.Spacing.buttonSide)
            .frame(maxWidth: fillsWidth ? .infinity : nil, minHeight: NotchTheme.Size.minHit)
            .modifier(ControlCapsule(isOn: isEnabled, onFill: background, surface: surface))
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
        case .quiet: surface == .notch ? NotchTheme.Palette.controlOn : NotchTheme.Palette.fillStrong
        case .danger: NotchTheme.Palette.cleanZone
        }
    }
}

/// The capsule behind a control. "On" (enabled, selected) is filled; "off" is a hairline outline without a
/// fill in the notch panel, and the quiet grey in the popover, which keeps its look.
struct ControlCapsule: ViewModifier {
    let isOn: Bool
    let onFill: Color
    var surface: NotchSurface = .notch

    private var isOutlined: Bool { !isOn && surface == .notch }

    func body(content: Content) -> some View {
        content
            .background(isOn ? onFill : (isOutlined ? Color.clear : NotchTheme.Palette.fill), in: Capsule())
            .overlay {
                if isOutlined {
                    // Circular ends: the continuous capsule's path has tiny segments whose joins spike out
                    // past a thin stroke.
                    Capsule(style: .circular).strokeBorder(NotchTheme.Palette.controlOff, lineWidth: NotchTheme.Size.hairline)
                }
            }
    }
}

/// The notch panel's editors in ONE row of small chips (icon, name, size or a short status, check). A tap
/// toggles the editor like the checkbox of the popover's rows. The row is a fixed 28 pt tall and scrolls
/// sideways (no indicators) when the chips do not fit, so the panel's height never depends on the count.
struct EditorChips: View {
    let coordinator: CleaningCoordinator

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isLocked: Bool { coordinator.isAnyBusy || coordinator.isCleaningAll || coordinator.isConfirmingClean }

    var body: some View {
        let rows = coordinator.shownEditorRows
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: NotchTheme.Spacing.xs) {
                ForEach(rows) { row in chip(row) }
            }
        }
        .frame(height: NotchTheme.Size.editorChip)
        .animation(NotchMotion.choose(NotchMotion.row, reduceMotion: reduceMotion), value: rows)
    }

    @ViewBuilder
    private func chip(_ row: CleaningCoordinator.EditorRow) -> some View {
        let ids = Array((coordinator.model(forProviderID: row.id)?.provider.location.allBundleIDs ?? []).prefix(1))
        let label = EditorChipLabel(row: row, bundleIDs: ids)
        Group {
            if row.canBeChecked {
                Button { coordinator.toggleChecked(providerID: row.id) } label: {
                    label.opacity(isLocked ? NotchTheme.Opacity.locked : 1)
                }
                .buttonStyle(ChipButtonStyle())
                .disabled(isLocked)
                .accessibilityValue(row.isChecked ? PanelText.rowChecked : PanelText.rowUnchecked)
                .accessibilityAddTraits(row.isChecked ? .isSelected : [])
            } else {
                label
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(row.title), \(row.statusText ?? row.detail)")
    }
}

/// A chip answers a press with the same soft scale as the capsule buttons; the fill changes with the selection.
private struct ChipButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? NotchMotion.pressScale : 1)
            .animation(NotchMotion.press, value: configuration.isPressed)
    }
}

private struct EditorChipLabel: View {
    let row: CleaningCoordinator.EditorRow
    let bundleIDs: [String]

    private var isOn: Bool { row.canBeChecked && row.isChecked }

    var body: some View {
        let palette = NotchTheme.Palette.self
        HStack(spacing: NotchTheme.Spacing.xs) {
            EditorIcon(bundleIDs: bundleIDs)
                .frame(width: NotchTheme.Size.chipIcon, height: NotchTheme.Size.chipIcon)
                .clipped()
            Text(row.title)
                .font(NotchTheme.Typography.chipLabel)
                .foregroundStyle(isOn || !row.canBeChecked ? palette.textPrimary : palette.textSecondary)
                .lineLimit(1)
                .fixedSize()
            if let status = row.statusText {
                Text(status)
                    .font(NotchTheme.Typography.chipDetail)
                    .foregroundStyle(row.status == .failed ? palette.danger : palette.warning)
                    .lineLimit(1)
                    .fixedSize()
            } else {
                Text(row.detail)
                    .font(NotchTheme.Typography.chipDigits)
                    .foregroundStyle(isOn ? palette.textPrimary : palette.textTertiary)
                    .lineLimit(1)
                    .fixedSize()
            }
            if row.canBeChecked {
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .font(NotchTheme.Typography.chipDetail)
                    .foregroundStyle(isOn ? palette.textPrimary : palette.textTertiary)
                    .accessibilityHidden(true)
            }
        }
        .padding(.leading, NotchTheme.Spacing.chipLeading)
        .padding(.trailing, NotchTheme.Spacing.chipTrailing)
        .frame(height: NotchTheme.Size.editorChip)
        // A capsule like every other control of the panel (one row of buttons next to "Очистить").
        .modifier(ControlCapsule(isOn: isOn, onFill: palette.controlOn))
        .contentShape(Capsule())
    }
}

/// The editors the panel shows (`CleaningCoordinator.shownEditorRows`), one row each: the app's own icon,
/// its name, what it can free (or a short status such as "запущен") and a checkbox. The checked editors are
/// what "Очистить" cleans. Rows are locked while a confirmation, a clean or an undo window is in progress.
/// Shared by the notch panel and the popover, which follow the same coordinator.
struct EditorRows: View {
    let coordinator: CleaningCoordinator

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isLocked: Bool { coordinator.isAnyBusy || coordinator.isCleaningAll || coordinator.isConfirmingClean }

    var body: some View {
        let rows = coordinator.shownEditorRows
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
                let label = EditorRowLabel(row: row, bundleIDs: iconBundleIDs(forProviderID: row.id))
                Group {
                    if row.canBeChecked {
                        Button {
                            coordinator.toggleChecked(providerID: row.id)
                        } label: {
                            label.opacity(isLocked ? NotchTheme.Opacity.locked : 1)
                        }
                        .buttonStyle(.plain)
                        .disabled(isLocked)
                        .accessibilityValue(row.isChecked ? PanelText.rowChecked : PanelText.rowUnchecked)
                        .accessibilityAddTraits(row.isChecked ? .isSelected : [])
                    } else {
                        label
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(row.title), \(row.statusText ?? row.detail)")
            }
        }
        // On the list, not per row: sizes, checkboxes and rows coming and going move on the same spring.
        .animation(NotchMotion.choose(NotchMotion.row, reduceMotion: reduceMotion), value: rows)
    }
}

/// Icon, name, size (or a short status) and the checkbox at the right end. A row that needs attention has
/// no checkbox, only an empty slot of the same width, so the sizes stay aligned.
private struct EditorRowLabel: View {
    let row: CleaningCoordinator.EditorRow
    let bundleIDs: [String]

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isOn: Bool { row.canBeChecked && row.isChecked }

    var body: some View {
        let palette = NotchTheme.Palette.self
        HStack(spacing: NotchTheme.Spacing.s) {
            EditorIcon(bundleIDs: bundleIDs)
            Text(row.title)
                .font(NotchTheme.Typography.body)
                .foregroundStyle(isOn || !row.canBeChecked ? palette.textPrimary : palette.textSecondary)
                .lineLimit(1)
            Spacer(minLength: NotchTheme.Spacing.s)
            trailing
            Group {
                if row.canBeChecked {
                    Image(systemName: isOn ? "checkmark.square.fill" : "square")
                        .font(NotchTheme.Typography.icon)
                        .foregroundStyle(isOn ? palette.textPrimary : palette.textTertiary)
                        .contentTransition(.symbolEffect(.replace))
                } else {
                    Color.clear
                }
            }
            .frame(width: NotchTheme.Size.appIcon)
            .accessibilityHidden(true)
        }
        .padding(.horizontal, NotchTheme.Spacing.s)
        .frame(height: NotchTheme.Size.editorRow)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var trailing: some View {
        if let status = row.statusText {
            Text(status)
                .font(NotchTheme.Typography.caption)
                .foregroundStyle(row.status == .failed ? NotchTheme.Palette.danger : NotchTheme.Palette.warning)
                .fixedSize()
                .transition(.opacity)
        } else {
            Text(row.detail)
                .font(NotchTheme.Typography.bodyDigits)
                .foregroundStyle(isOn ? NotchTheme.Palette.textPrimary : NotchTheme.Palette.textTertiary)
                .contentTransition(.numericText())
                .fixedSize()
                .transition(.opacity)
        }
    }
}

/// The editor's own icon from its app bundle; a quiet placeholder when the app's icon cannot be found.
struct EditorIcon: View {
    let bundleIDs: [String]

    @Environment(\.notchSurface) private var surface

    var body: some View {
        Group {
            if let icon = EditorIconCache.icon(for: bundleIDs) {
                Image(nsImage: icon).resizable().interpolation(.high)
            } else {
                RoundedRectangle(cornerRadius: NotchTheme.Radius.icon, style: .continuous)
                    .fill(surface == .notch ? NotchTheme.Palette.controlOn : NotchTheme.Palette.fill)
                    .overlay {
                        Image(systemName: "film")
                            .font(NotchTheme.Typography.caption)
                            .foregroundStyle(NotchTheme.Palette.textTertiary)
                    }
            }
        }
        .frame(width: NotchTheme.Size.appIcon, height: NotchTheme.Size.appIcon)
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
    enum Tone { case neutral, muted, warning, danger, success }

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
        case .success: NotchTheme.Palette.success
        }
    }

    private var badge: Color { tone == .success ? NotchTheme.Palette.successBadge : NotchTheme.Palette.fill }

    var body: some View {
        HStack(spacing: NotchTheme.Spacing.m) {
            Image(systemName: systemImage)
                .font(NotchTheme.Typography.statusIcon)
                .foregroundStyle(tint)
                .frame(width: NotchTheme.Size.statusBadge, height: NotchTheme.Size.statusBadge)
                .background(badge, in: Circle())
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
    @Environment(\.notchSurface) private var surface

    var body: some View {
        VStack(alignment: .leading, spacing: NotchTheme.Spacing.s) {
            RoundedRectangle(cornerRadius: NotchTheme.Radius.placeholder, style: .continuous)
                .fill(surface == .notch ? NotchTheme.Palette.controlOn : NotchTheme.Palette.fillStrong)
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
