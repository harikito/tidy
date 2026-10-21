import SwiftUI
import AppCore

/// What the notch window shows; owned by `NotchController`.
@MainActor
@Observable
final class NotchState {
    var isExpanded = false
    var kind: NotchKind = .virtual
    var notchSize = CGSize(width: NotchGeometry.virtualPillWidth, height: NotchGeometry.fallbackPillHeight)
    var panelSize = NotchGeometry.defaultExpandedSize
    var notchOffsetX: CGFloat = 0

    func apply(_ layout: NotchLayout) {
        kind = layout.kind
        notchSize = layout.notchRect.size
        panelSize = layout.panelFrame.size
        notchOffsetX = layout.notchOffsetX
    }
}

/// Root view of the notch window. The window never moves or resizes; only this content animates.
struct NotchRootView: View {
    let state: NotchState
    let model: CleaningViewModel

    private var collapsedRadius: CGFloat {
        state.kind == .virtual ? state.notchSize.height / 2 : 9
    }

    var body: some View {
        let size = state.isExpanded ? state.panelSize : state.notchSize
        let radius = state.isExpanded ? 22 : collapsedRadius
        ZStack(alignment: .top) {
            UnevenRoundedRectangle(bottomLeadingRadius: radius, bottomTrailingRadius: radius)
                .fill(.black)
                .frame(width: size.width, height: size.height)
                .offset(x: state.isExpanded ? 0 : state.notchOffsetX)

            if state.isExpanded {
                NotchPanelContent(model: model)
                    .padding(.top, state.notchSize.height + 8)
                    .padding([.horizontal, .bottom], 16)
                    .frame(width: state.panelSize.width, height: state.panelSize.height, alignment: .top)
                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
            } else {
                DiskRingView(usedFraction: model.diskSpace?.usedFraction ?? 0, notchSize: state.notchSize, radius: collapsedRadius)
                    .offset(x: state.notchOffsetX)
                    .transition(.opacity)
            }
        }
        .frame(width: state.panelSize.width, height: state.panelSize.height, alignment: .top)
        .animation(.spring(response: 0.36, dampingFraction: 0.82), value: state.isExpanded)
        .environment(\.colorScheme, .dark)
    }
}

/// Thin disk-usage indicator along the sides and bottom of the notch / pill.
struct DiskRingView: View {
    let usedFraction: Double
    let notchSize: CGSize
    let radius: CGFloat

    private static let gap: CGFloat = 2.5
    private static let lineWidth: CGFloat = 2

    var body: some View {
        let fraction = DiskRingLevel.clampedFraction(usedFraction)
        let outline = NotchOutline(radius: radius + Self.gap)
        ZStack {
            outline.stroke(.white.opacity(0.12), style: StrokeStyle(lineWidth: Self.lineWidth, lineCap: .round))
            outline.trim(from: 0, to: fraction)
                .stroke(Self.color(for: DiskRingLevel(usedFraction: fraction)), style: StrokeStyle(lineWidth: Self.lineWidth, lineCap: .round))
        }
        .frame(width: notchSize.width + Self.gap * 2, height: notchSize.height + Self.gap)
        .allowsHitTesting(false)
    }

    static func color(for level: DiskRingLevel) -> Color {
        switch level {
        case .normal: .green
        case .warning: .yellow
        case .critical: .red
        }
    }
}

/// Open "U" path: down the left side, along the bottom, up the right side.
struct NotchOutline: Shape {
    var radius: CGFloat

    func path(in rect: CGRect) -> Path {
        let r = min(radius, rect.width / 2, rect.height)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - r))
        path.addQuadCurve(to: CGPoint(x: rect.minX + r, y: rect.maxY), control: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX - r, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.maxY - r), control: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        return path
    }
}

/// Same data and actions as the menu bar, on the shared `CleaningViewModel`.
struct NotchPanelContent: View {
    let model: CleaningViewModel

    var body: some View {
        let fraction = model.diskSpace?.usedFraction ?? 0
        VStack(alignment: .leading, spacing: 10) {
            Text(model.diskSpace?.text ?? "Свободное место неизвестно").font(.headline)
            ProgressView(value: DiskRingLevel.clampedFraction(fraction))
                .tint(DiskRingView.color(for: DiskRingLevel(usedFraction: fraction)))

            if let banner = model.undoBanner {
                UndoBannerView(banner: banner) { Task { await model.undo() } }
            }

            switch model.state {
            case .loading:
                ProgressView().controlSize(.small)
            case .ready:
                Text(model.cleanableText).font(.subheadline)
                ScrollView { CleanControlsView(model: model) }
            case .empty:
                Text("Кеш пуст, очищать нечего.").font(.subheadline).foregroundStyle(.secondary)
            case .notFound:
                Text("\(model.provider.displayName) не найден.").font(.subheadline).foregroundStyle(.secondary)
            case .noAccess:
                Text("Нет доступа к папке. Откройте меню в строке меню.").font(.subheadline).foregroundStyle(.secondary)
            case .failed(let detail):
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
