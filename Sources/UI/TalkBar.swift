import AppKit
import ApplicationServices

/// The small bar at the bottom of the screen while you talk.
@MainActor
final class TalkBar {
    private let panel: NSPanel
    private let label = NSTextField(labelWithString: "")
    private let dot = NSView()
    private var hideLater: DispatchWorkItem?
    private let back = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: 460, height: 46))
    /// The "Copied, now press ⌘V" picture.
    private let paste = NSView(frame: NSRect(x: 0, y: 0, width: 340, height: 46))
    private let tick = CAShapeLayer()
    private var keys: [NSView] = []
    private var closing = 0

    private static var still: Bool { return NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    init() {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 460, height: 46), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        back.material = .hudWindow
        back.blendingMode = .behindWindow
        back.state = .active
        back.wantsLayer = true
        back.layer?.cornerRadius = 23
        back.layer?.masksToBounds = true

        dot.frame = NSRect(x: 18, y: 18, width: 10, height: 10)
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 5
        label.frame = NSRect(x: 40, y: 13, width: 402, height: 20)
        label.font = NSFont.systemFont(ofSize: 14, weight: .medium)
        label.textColor = .labelColor
        // Show the newest words when the line is too long.
        label.lineBreakMode = .byTruncatingHead
        back.addSubview(dot)
        back.addSubview(label)
        panel.contentView = back

        paste.wantsLayer = true
        paste.isHidden = true
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 21, y: 23)); path.addLine(to: CGPoint(x: 26, y: 18)); path.addLine(to: CGPoint(x: 35, y: 29))
        tick.path = path
        tick.fillColor = nil
        tick.strokeColor = NSColor.systemGreen.cgColor
        tick.lineWidth = 2.5
        tick.lineCap = .round
        tick.lineJoin = .round
        paste.layer?.addSublayer(tick)
        func words(_ text: String, x: CGFloat, width: CGFloat, color: NSColor) {
            let field = NSTextField(labelWithString: text)
            field.frame = NSRect(x: x, y: 13, width: width, height: 20)
            field.font = NSFont.systemFont(ofSize: 14, weight: .medium)
            field.textColor = color
            paste.addSubview(field)
        }
        words("Copied. Press", x: 46, width: 104, color: .labelColor)
        for (i, name) in ["⌘", "V"].enumerated() {
            let key = NSView(frame: NSRect(x: 154 + CGFloat(i) * 34, y: 9, width: 28, height: 28))
            key.wantsLayer = true
            key.layer?.cornerRadius = 7
            key.layer?.borderWidth = 1
            let letter = NSTextField(labelWithString: name)
            letter.frame = NSRect(x: 0, y: 5, width: 28, height: 18)
            letter.alignment = .center
            letter.font = NSFont.systemFont(ofSize: 14, weight: .semibold)
            key.addSubview(letter)
            paste.addSubview(key)
            keys.append(key)
        }
        words("to paste", x: 226, width: 90, color: .secondaryLabelColor)
        back.addSubview(paste)
    }

    /// Text was copied instead of typed: show which keys to press.
    func copied() {
        present(width: 340, seconds: 6)
        dot.isHidden = true
        label.isHidden = true
        paste.isHidden = false
        back.effectiveAppearance.performAsCurrentDrawingAppearance {
            for key in keys {
                key.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.1).cgColor
                key.layer?.borderColor = NSColor.labelColor.withAlphaComponent(0.25).cgColor
                key.layer?.removeAllAnimations()
            }
        }
        NSAccessibility.post(element: panel, notification: .announcementRequested,
                             userInfo: [.announcement: "Copied. Press Command V to paste.", .priority: NSAccessibilityPriorityLevel.high.rawValue])
        guard !TalkBar.still else { return }
        let draw = CABasicAnimation(keyPath: "strokeEnd")
        draw.fromValue = 0
        draw.toValue = 1
        draw.duration = 0.35
        tick.add(draw, forKey: "draw")
        // Command goes down, then V joins it, both come up. Three times.
        let presses: [(CFTimeInterval, [NSNumber])] = [(0, [0, 0.15, 0.25, 0.65, 0.75, 1]), (0, [0, 0.35, 0.45, 0.65, 0.75, 1])]
        for (key, press) in zip(keys, presses) {
            let move = CAKeyframeAnimation(keyPath: "transform.translation.y")
            move.values = [0, 0, -3, -3, 0, 0]
            move.keyTimes = press.1
            move.duration = 1.4
            move.beginTime = CACurrentMediaTime() + 0.4 + press.0
            move.repeatCount = 3
            key.layer?.add(move, forKey: "press")
        }
    }

    /// Puts the bar on screen at the given width, sliding up if it wasn't there.
    private func present(width: CGFloat, seconds: Double?) {
        hideLater?.cancel()
        hideLater = nil
        closing += 1
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        let entering = !panel.isVisible
        let area = (entering ? screen : panel.screen ?? screen)?.visibleFrame ?? .zero
        let frame = NSRect(x: area.midX - width / 2, y: area.minY + 40, width: width, height: 46)
        back.frame = NSRect(x: 0, y: 0, width: width, height: 46)
        if entering && !TalkBar.still {
            panel.setFrame(frame.offsetBy(dx: 0, dy: -14), display: false)
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.22
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().setFrame(frame, display: true)
                panel.animator().alphaValue = 1
            }
        } else {
            panel.setFrame(frame, display: true)
            panel.alphaValue = 1
            panel.orderFrontRegardless()
        }
        if let seconds = seconds {
            let item = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated { self?.hide() }
            }
            hideLater = item
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
        }
    }

    func show(_ text: String, color: NSColor, for seconds: Double? = nil) {
        paste.isHidden = true
        dot.isHidden = false
        label.isHidden = false
        label.stringValue = text
        dot.layer?.backgroundColor = color.cgColor
        dot.alphaValue = 1
        // As wide as the words need. Past the limit, the oldest words are cut off.
        let words = ceil((text as NSString).size(withAttributes: [.font: label.font as Any]).width) + 8
        let screen = NSScreen.main?.visibleFrame.width ?? 800
        let width = min(max(words + 58, 130), 560, screen - 40)
        label.frame.size.width = width - 58
        present(width: width, seconds: seconds)
    }

    func level(_ value: Double) {
        dot.alphaValue = CGFloat(min(1, 0.35 + value * 8))
    }

    func hide() {
        hideLater?.cancel()
        hideLater = nil
        guard panel.isVisible, !TalkBar.still else { return panel.orderOut(nil) }
        closing += 1
        let mine = closing
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.18
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                // Something new may have been shown while this faded.
                if let self = self, self.closing == mine { self.panel.orderOut(nil) }
            }
        })
    }
}
