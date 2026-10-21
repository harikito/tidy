import CoreGraphics

/// The open outline of a notch: down the left side, around the rounded bottom, up the right side.
///
/// Coordinates are top-left based (SwiftUI). Built from straight lines and circular quarter arcs, so its
/// length is exact and a length-based trim (`Path.trim(from:to:)`) grows evenly along it.
public struct NotchContour: Sendable, Equatable {
    public let width: CGFloat
    public let height: CGFloat
    public let bottomRadius: CGFloat

    public init(width: CGFloat, height: CGFloat, bottomRadius: CGFloat) {
        self.width = max(0, width)
        self.height = max(0, height)
        self.bottomRadius = max(0, min(bottomRadius, width / 2, height))
    }

    /// Total length: two sides, the flat bottom and two quarter circles.
    public var length: CGFloat {
        2 * (height - bottomRadius) + (width - 2 * bottomRadius) + .pi * bottomRadius
    }

    public func path(origin: CGPoint = .zero) -> CGPath {
        let r = bottomRadius
        let x0 = origin.x, y0 = origin.y
        let path = CGMutablePath()
        path.move(to: CGPoint(x: x0, y: y0))
        path.addLine(to: CGPoint(x: x0, y: y0 + height - r))
        path.addArc(
            center: CGPoint(x: x0 + r, y: y0 + height - r), radius: r,
            startAngle: .pi, endAngle: .pi / 2, clockwise: true
        )
        path.addLine(to: CGPoint(x: x0 + width - r, y: y0 + height))
        path.addArc(
            center: CGPoint(x: x0 + width - r, y: y0 + height - r), radius: r,
            startAngle: .pi / 2, endAngle: 0, clockwise: true
        )
        path.addLine(to: CGPoint(x: x0 + width, y: y0))
        return path
    }
}
