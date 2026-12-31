import AppKit
import WebKit

/// The menu bar icon: a dot made of five bars. It holds still as a dot and becomes a waveform with your voice.
@MainActor
final class MenuBarIcon {
    enum State: Equatable { case off, idle, listening, recording, writing, done(Int) }

    private weak var button: NSStatusBarButton?
    private var state = State.off
    private var battery: Int?
    private var timer: Timer?
    private var doneLater: DispatchWorkItem?
    private var level = 0.0
    private var levels = [Double](repeating: 0, count: 5)
    private var phase = 0.0
    private var started = Date()

    init(button: NSStatusBarButton?) {
        self.button = button
        button?.imagePosition = .imageLeft
        button?.setAccessibilityLabel("DotControl")
        draw()
    }

    func hear(_ value: Double) { level = max(level, value) }

    func show(_ new: State, battery: Int?) {
        self.battery = battery
        // Let "+12" stay up for a moment.
        if case .done = state, new == .idle { return draw() }
        guard new != state else { return draw() }
        doneLater?.cancel()
        if new == .listening || new == .recording { started = Date() }
        state = new
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let moving = new == .listening || new == .recording || new == .writing
        timer?.invalidate()
        timer = nil
        if moving {
            let timer = Timer(timeInterval: still ? 0.5 : 0.07, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.step() }
            }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
        if case .done = new {
            let later = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    self?.state = .idle
                    self?.draw()
                }
            }
            doneLater = later
            DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: later)
        }
        draw()
    }

    private func step() {
        phase += 0.55
        levels.removeFirst()
        levels.append(level)
        level *= 0.6
        draw()
    }

    private func draw() {
        // Heights that make the bars read as a round dot.
        let dot: [CGFloat] = [7, 12, 14, 12, 7]
        var heights = dot
        var color: NSColor?
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        switch state {
        case .listening, .recording:
            color = state == .recording ? .systemRed : .systemOrange
            if !still { heights = levels.enumerated().map { 3 + CGFloat($0.element) * (dot[$0.offset] + 1) } }
        case .writing:
            if !still { heights = (0..<5).map { 4 + CGFloat(max(0, sin(phase - Double($0) * 0.9))) * 10 } }
        default:
            break
        }
        let alpha: CGFloat = state == .off ? 0.35 : 1
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            (color ?? .black).withAlphaComponent(alpha).setFill()
            for (i, height) in heights.enumerated() {
                let bar = NSRect(x: 1 + CGFloat(i) * 3.4, y: 9 - height / 2, width: 2.4, height: height)
                NSBezierPath(roundedRect: bar, xRadius: 1.2, yRadius: 1.2).fill()
            }
            return true
        }
        image.isTemplate = color == nil
        button?.image = image

        var text = ""
        switch state {
        case .listening, .recording:
            let seconds = Int(Date().timeIntervalSince(started))
            text = String(format: "%d:%02d", seconds / 60, seconds % 60)
        case .done(let words): text = "+\(words)"
        case .idle: if let battery = battery, battery <= 20 { text = "\(battery)%" }
        case .off, .writing: break
        }
        button?.attributedTitle = NSAttributedString(string: text.isEmpty ? "" : " " + text,
            attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)])
    }
}
