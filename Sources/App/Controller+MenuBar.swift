import AppKit
import CoreBluetooth
import Foundation
import ServiceManagement
import Speech
import UniformTypeIdentifiers
import WebKit

/// The menu bar icon, its panel and menus.
extension Controller {
    func buildMenus() {
        // Needed so copy and paste work inside the window.
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(NSMenuItem(title: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        appMenu.addItem(NSMenuItem(title: "Quit DotControl", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        appItem.submenu = appMenu
        main.addItem(appItem)
        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(NSMenuItem(title: "Undo", action: Selector(("undo:")), keyEquivalent: "z"))
        edit.addItem(NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        edit.addItem(NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        edit.addItem(NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        edit.addItem(NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editItem.submenu = edit
        main.addItem(editItem)
        NSApp.mainMenu = main

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem = item
        // Click for the panel; right-click for a plain menu.
        item.button?.target = self
        item.button?.action = #selector(statusClicked)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        icon = MenuBarIcon(button: item.button)
        let panel = MenuPanel()
        panel.onMessage = { [weak self] body in
            MainActor.assumeIsolated { self?.panelMessage(body) }
        }
        self.panel = panel
        updateIcon()
    }

    var phase: String {
        if let talk = talk { return talk.destination == .record ? "recording" : "listening" }
        return unfinished.isEmpty ? "idle" : "writing"
    }

    func updateIcon() {
        let state: MenuBarIcon.State
        if link.state != .ready { state = .off }
        else if let talk = talk { state = talk.destination == .record ? .recording : .listening }
        else if !unfinished.isEmpty { state = .writing }
        else if let words = doneWords { state = .done(words) }
        else { state = .idle }
        doneWords = nil
        icon?.show(state, battery: battery)
    }

    @objc func statusClicked() {
        guard let item = statusItem, let button = item.button else { return }
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            panel?.close()
            let menu = NSMenu()
            menu.delegate = self
            item.menu = menu
            button.performClick(nil)
            item.menu = nil
            return
        }
        loadRecordings()
        findLocalModels()
        panel?.toggle(from: button)
        pushPanel()
    }

    func pushPanel() {
        guard let panel = panel, panel.isShown else { return }
        var state: [String: Any] = [
            "link": "\(link.state)",
            "phase": phase,
            "live": liveText,
            "last": lastText,
            "problem": languageProblem() ?? (Typer.isAllowed ? "" : "Allow Accessibility so DotControl can type."),
            "hint": buttons.hold == .type ? "Hold the voice button and talk." : buttons.double.talk == nil ? "" : "Press the voice button twice to start.",
            "usage": Usage.week(),
            "double": buttons.double == .type ? "type" : buttons.double == .record ? "record" : "",
            "effect": effect.kind != .off,
            "playing": player.playing,
            "recent": recordings.prefix(3).map { item -> [String: Any] in
                let words = item.transcript.split(whereSeparator: { $0.isWhitespace }).prefix(5).joined(separator: " ")
                return ["name": item.name, "seconds": item.seconds, "title": item.title.isEmpty ? (words.isEmpty ? "Voice recording" : words) : item.title]
            },
        ]
        if let battery = battery { state["battery"] = battery }
        if let mouse = mouse { state["air"] = mouse.airMode; state["dpi"] = mouse.dpi }
        panel.call("state", state)
    }

    func panelMessage(_ body: [String: Any]) {
        switch body["do"] as? String {
        case "ready": pushPanel()
        case "open": panel?.close(); showWindow()
        case "quit": NSApp.terminate(nil)
        case "double": if let value = body["value"] as? String { change(inAir ? "air.double" : "desk.double", value) }
        case "speed": if let value = body["value"] as? Int { change(inAir ? "air.dpi" : "desk.dpi", value) }
        case "nextEffect": effect.next(); pushPanel()
        case "effectOff": effect.show(.off); pushPanel()
        case "copyLast":
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(lastText, forType: .string)
        case "play": recordingAction("play", body["name"] as? String ?? "", template: nil)
        default: break
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let title: String
        switch link.state {
        case .ready: title = battery.map { "Mouse connected, \($0)% battery" } ?? "Mouse connected"
        case .bluetoothOff: title = "Bluetooth is off"
        case .notAllowed: title = "Bluetooth isn't allowed"
        case .searching, .connecting: title = "Looking for the mouse…"
        }
        let status = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)
        menu.addItem(.separator())

        let type = NSMenuItem(title: "Press Twice to Type", action: #selector(chooseTyping), keyEquivalent: "")
        type.target = self
        type.state = buttons.double == .type ? .on : .off
        menu.addItem(type)
        let record = NSMenuItem(title: "Press Twice to Record", action: #selector(chooseRecording), keyEquivalent: "")
        record.target = self
        record.state = buttons.double == .record ? .on : .off
        menu.addItem(record)
        menu.addItem(.separator())

        if effect.kind != .off {
            let off = NSMenuItem(title: "Turn Off Spotlight", action: #selector(effectOff), keyEquivalent: "")
            off.target = self
            menu.addItem(off)
        }
        let open = NSMenuItem(title: "Open DotControl", action: #selector(openFromMenu), keyEquivalent: "")
        open.target = self
        menu.addItem(open)
        menu.addItem(NSMenuItem(title: "Quit DotControl", action: #selector(NSApplication.terminate(_:)), keyEquivalent: ""))
    }

    @objc func chooseTyping() { change(inAir ? "air.double" : "desk.double", "type") }

    @objc func chooseRecording() { change(inAir ? "air.double" : "desk.double", "record") }

    @objc func effectOff() { effect.show(.off) }

    @objc func openFromMenu() { showWindow() }
}
