import AppKit
import SwiftUI
import AppCore

/// A card or row that can be swiped left with two fingers to clean. The content slides with the fingers
/// over a red-orange zone with a trash can; the zone's label changes past the threshold.
struct SwipeToClean<Content: View>: View {
    enum Kind { case clean, undo }

    let cleaner: SwipeCleaner
    var kind: Kind = .clean
    var cornerRadius: CGFloat = 12
    var compact = false
    /// Names the capture view (debug gesture simulation finds targets by it).
    var identifier = "swipe"
    @ViewBuilder let content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        // The zone is a background, so it takes exactly the content's size (a gradient alone would grow).
        content
            .background(Color.black, in: shape)
            .offset(x: cleaner.offset)
            .background { zone.opacity(min(1, cleaner.progress * 2.5)) }
            .clipShape(shape)
        .overlay { ScrollCapture(identifier: identifier, onScroll: cleaner.handle) }
        .background {
            GeometryReader { proxy in
                Color.clear
                    .onAppear { cleaner.width = proxy.size.width }
                    .onChange(of: proxy.size.width) { _, width in cleaner.width = width }
            }
        }
    }

    private var zone: some View {
        let clean = kind == .clean
        let colors = clean
            ? [Color(red: 0.95, green: 0.42, blue: 0.16), Color(red: 0.88, green: 0.16, blue: 0.2)]
            : [Color(red: 0.16, green: 0.42, blue: 0.95), Color(red: 0.28, green: 0.58, blue: 0.98)]
        return LinearGradient(colors: clean ? colors : colors.reversed(), startPoint: .leading, endPoint: .trailing)
            .overlay(alignment: clean ? .trailing : .leading) {
                HStack(spacing: 6) {
                    if !clean { zoneIcon }
                    Text(label)
                        .font(compact ? .caption.weight(.semibold) : .callout.weight(.semibold))
                        .contentTransition(.opacity)
                    if clean { zoneIcon }
                }
                .foregroundStyle(.white)
                .padding(clean ? .trailing : .leading, compact ? 10 : 16)
                .lineLimit(1)
                .fixedSize()
                .animation(.smooth(duration: 0.2), value: cleaner.isBeyondThreshold)
            }
            .accessibilityHidden(true)
    }

    private var label: String {
        switch kind {
        case .clean: cleaner.isBeyondThreshold ? "Отпусти, чтобы очистить" : "Очистить"
        case .undo: cleaner.isBeyondThreshold ? "Отпусти, чтобы отменить" : "Отменить"
        }
    }

    private var zoneIcon: some View {
        Image(systemName: kind == .clean ? "trash.fill" : "arrow.uturn.backward")
            .font(compact ? .caption : .title3)
            .scaleEffect(cleaner.isBeyondThreshold ? 1.15 : 1)
    }
}

/// Transparent AppKit view on top of a swipe target. It is hit only by scroll events (clicks and hover fall
/// through to the content underneath) and passes on whatever the swipe does not take, so vertical scrolls
/// still reach the enclosing scroll view.
struct ScrollCapture: NSViewRepresentable {
    let identifier: String
    let onScroll: (ScrollGestureEvent) -> Bool

    func makeNSView(context: Context) -> CaptureView {
        let view = CaptureView()
        view.identifier = NSUserInterfaceItemIdentifier(identifier)
        view.onScroll = onScroll
        return view
    }

    func updateNSView(_ view: CaptureView, context: Context) {
        view.identifier = NSUserInterfaceItemIdentifier(identifier)
        view.onScroll = onScroll
    }

    final class CaptureView: NSView {
        var onScroll: ((ScrollGestureEvent) -> Bool)?

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard NSApp.currentEvent?.type == .scrollWheel else { return nil }
            return super.hitTest(point)
        }

        override func scrollWheel(with event: NSEvent) {
            if onScroll?(ScrollGestureEvent(event)) == true { return }
            super.scrollWheel(with: event)
        }
    }
}
