import AppKit

@MainActor
enum Launch {
    // NSApplication doesn't keep its delegate alive, so this does.
    static let controller = Controller()

    static func run() {
        let application = NSApplication.shared
        application.delegate = controller
        application.setActivationPolicy(.accessory)
        application.run()
    }
}

MainActor.assumeIsolated { Launch.run() }
