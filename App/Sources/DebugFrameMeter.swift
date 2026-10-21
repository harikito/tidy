#if DEBUG
import AppKit
import QuartzCore

/// Debug-only frame timing for the stress run. Uses the panel view's display link (`NSView.displayLink`),
/// so it ticks at the real refresh rate of the panel's screen (120 Hz on ProMotion). A late callback means the
/// main thread missed a frame; intervals above 1.5× the display period are counted as slow.
@MainActor
final class DebugFrameMeter: NSObject {
    private var link: CADisplayLink?
    private var lastTimestamp: CFTimeInterval = 0
    private var period: CFTimeInterval = 1.0 / 60
    private var label: String?
    private var samples: [String: [Double]] = [:]
    private var order: [String] = []

    func start(on view: NSView) {
        let link = view.displayLink(target: self, selector: #selector(step(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func stop() {
        link?.invalidate()
        link = nil
    }

    func begin(_ label: String) {
        self.label = label
        lastTimestamp = 0
        if samples[label] == nil { order.append(label) }
    }

    func end() { label = nil }

    @objc private func step(_ link: CADisplayLink) {
        let duration = link.targetTimestamp - link.timestamp
        if duration > 0 { period = duration }
        guard let label else { return }
        if lastTimestamp > 0 { samples[label, default: []].append(link.timestamp - lastTimestamp) }
        lastTimestamp = link.timestamp
    }

    func report() -> String {
        var lines = [String(format: "frames: display period %.2f ms (%.0f Hz)", period * 1000, 1 / period)]
        for label in order {
            let values = (samples[label] ?? []).sorted()
            guard !values.isEmpty else { continue }
            let mean = values.reduce(0, +) / Double(values.count)
            let p99 = values[min(values.count - 1, Int(Double(values.count) * 0.99))]
            let slow = values.filter { $0 > period * 1.5 }.count
            lines.append(String(
                format: "frames %@: n=%d mean=%.2f ms p99=%.2f ms slow(>1.5x)=%d (%.1f%%)",
                label, values.count, mean * 1000, p99 * 1000, slow, Double(slow) / Double(values.count) * 100
            ))
        }
        return lines.joined(separator: "\n")
    }
}
#endif
