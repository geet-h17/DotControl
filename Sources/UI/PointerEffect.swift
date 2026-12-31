import AppKit
import ApplicationServices

/// Presentation effects that follow the pointer: a spotlight or a red dot.
@MainActor
final class PointerEffect {
    enum Kind { case off, spotlight, ring, dot }

    private(set) var kind = Kind.off
    private var windows: [NSWindow] = []
    private var timer: Timer?
    var look = PointerLook() {
        didSet { if look != oldValue && kind != .off { show(kind) } }
    }

    /// Steps through the effects you've switched on, then off.
    func next() {
        var order = [Kind.off]
        if look.spotlight { order.append(.spotlight) }
        if look.ring { order.append(.ring) }
        if look.dot { order.append(.dot) }
        let index = order.firstIndex(of: kind) ?? 0
        show(order[(index + 1) % order.count])
    }

    func show(_ new: Kind) {
        kind = new
        timer?.invalidate()
        timer = nil
        for window in windows { window.orderOut(nil) }
        windows = []
        guard new != .off else { return }

        for screen in NSScreen.screens {
            let window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.level = .screenSaver
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = false
            window.ignoresMouseEvents = true
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            let view = EffectView(frame: NSRect(origin: .zero, size: screen.frame.size))
            view.kind = new
            view.radius = CGFloat(new == .spotlight ? look.spotlightSize : new == .ring ? look.ringSize : look.dotSize)
            view.dim = CGFloat(look.dim)
            view.color = EffectView.color(look.color)
            window.contentView = view
            window.setFrame(screen.frame, display: false)
            window.orderFrontRegardless()
            windows.append(window)
        }
        follow()
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.follow() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func follow() {
        let mouse = NSEvent.mouseLocation
        for window in windows {
            guard let view = window.contentView as? EffectView else { continue }
            let point = NSPoint(x: mouse.x - window.frame.minX, y: mouse.y - window.frame.minY)
            if view.point != point {
                view.point = point
                view.needsDisplay = true
            }
        }
    }
}

@MainActor
final class EffectView: NSView {
    var kind = PointerEffect.Kind.off
    var radius: CGFloat = 140
    var point = NSPoint(x: -1000, y: -1000)
    var dim: CGFloat = 0.62
    var color = NSColor.systemRed

    static func color(_ choice: DotColor) -> NSColor {
        switch choice {
        case .red: return .systemRed
        case .green: return .systemGreen
        case .blue: return .systemBlue
        case .orange: return .systemOrange
        case .white: return .white
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let circle = NSRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)
        switch kind {
        case .spotlight:
            let shade = NSBezierPath(rect: bounds)
            shade.append(NSBezierPath(ovalIn: circle))
            shade.windingRule = .evenOdd
            NSColor.black.withAlphaComponent(dim).setFill()
            shade.fill()
        case .dot:
            color.withAlphaComponent(0.9).setFill()
            NSBezierPath(ovalIn: circle).fill()
        case .ring:
            let path = NSBezierPath(ovalIn: circle)
            path.lineWidth = 5
            color.withAlphaComponent(0.18).setFill()
            path.fill()
            color.withAlphaComponent(0.9).setStroke()
            path.stroke()
        case .off:
            break
        }
    }
}
