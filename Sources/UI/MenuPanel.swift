import AppKit
import WebKit

/// Takes a click even though the app isn't in front.
private final class FirstClickWebView: WKWebView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { return true }
}

/// The panel that drops down from the menu bar.
@MainActor
final class MenuPanel: NSObject, WKScriptMessageHandler, NSPopoverDelegate {
    private var outsideClicks: Any?
    private let popover = NSPopover()
    private let web: WKWebView
    private var ready = false
    var onMessage: (([String: Any]) -> Void)?
    var isShown: Bool { return popover.isShown }

    override init() {
        let configuration = WKWebViewConfiguration()
        web = FirstClickWebView(frame: NSRect(x: 0, y: 0, width: 340, height: 520), configuration: configuration)
        super.init()
        configuration.userContentController.add(self, name: "menu")
        web.setValue(false, forKey: "drawsBackground")
        let holder = NSViewController()
        holder.view = web
        popover.contentViewController = holder
        popover.contentSize = NSSize(width: 340, height: 520)
        popover.behavior = .transient
        popover.delegate = self
        if let page = Bundle.main.url(forResource: "menu", withExtension: "html") {
            web.loadFileURL(page, allowingReadAccessTo: page)
        }
    }

    func toggle(from button: NSStatusBarButton) {
        if popover.isShown { return popover.performClose(nil) }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        // Deliberately not made the key window: your keyboard stays in the app you're typing in.
        outsideClicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }
    }

    func popoverDidClose(_ notification: Notification) {
        if let monitor = outsideClicks { NSEvent.removeMonitor(monitor) }
        outsideClicks = nil
    }

    func close() { popover.performClose(nil) }

    func call(_ function: String, _ value: [String: Any]) {
        guard ready, popover.isShown,
              let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]),
              let json = String(data: data, encoding: .utf8) else { return }
        web.evaluateJavaScript("app.\(function)(\(json))", completionHandler: nil)
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any] else { return }
        if body["do"] as? String == "ready" { ready = true }
        if body["do"] as? String == "size", let height = body["value"] as? Double {
            popover.contentSize = NSSize(width: 340, height: min(640, max(200, height)))
        } else {
            onMessage?(body)
        }
    }
}
