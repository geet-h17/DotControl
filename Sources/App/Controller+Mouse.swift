import AppKit
import CoreBluetooth
import Foundation
import ServiceManagement
import Speech
import UniformTypeIdentifiers
import WebKit

/// What the mouse sends, and what each button does.
extension Controller {
    func linkChanged(_ state: MouseLink.State) {
        if state == .ready {
            for command in settings.mouseCommands { link.send(command) }
            // The status reply shows the values that are now in effect.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                MainActor.assumeIsolated { self?.link.send(.askStatus) }
            }
        } else {
            handle(session.disconnected(at: now()))
            mouse = nil
            battery = nil
            standardBattery = nil
            effect.show(.off)
        }
        pushState()
    }

    func received(_ packet: MousePacket) {
        switch packet {
        case .battery(let level):
            // The mouse reports its battery two ways. The standard Bluetooth channel moves in 1% steps,
            // while the mouse's own status message is much coarser, so this one wins.
            if level != standardBattery { Log.write("standard Bluetooth battery: \(level)") }
            if standardBattery == nil { battery = nil }
            standardBattery = level
            // It wavers by 1% between readings. Only go up for a real rise, such as charging.
            if let shown = battery, level > shown, level - shown < 2, level < 100 { return }
            battery = level
            pushState()
        case .status(let status):
            if status != mouse { Log.write("status: \(status)") }
            let old = mouse
            if old?.airMode == true && !status.airMode { effect.show(.off) }
            mouse = status
            // Each mode can have its own pointer speed.
            if old?.airMode != status.airMode, let speed = buttons.dpi, speed != status.dpi { send(.dpi(speed)) }
            if standardBattery == nil && status.battery > 0 { battery = status.battery }
            pushState()
        case .key(let key):
            Log.write("button: \(key)")
            pressed(String(describing: key))
            session.doublePressTalks = buttons.double.talk != nil
            handle(session.key(key, at: now()))
        case .unknownKey(let code):
            Log.write(String(format: "button with unknown code 0x%02x", code))
            pressed(String(format: "code %02x", code))
        case .audio(let frames):
            if !heardAudio {
                heardAudio = true
                Log.write("first audio received")
            }
            handle(session.audio(frames, at: now()))
        case .other(let count):
            Log.write("unrecognised message, \(count) bytes")
        }
    }

    func pressed(_ name: String) {
        lastPress = name
        pressCount += 1
        call("pressed", ["key": name, "count": pressCount])
    }

    func tick() {
        handle(session.tick(at: now()))
    }

    func handle(_ outputs: [TalkOutput]) {
        for output in outputs {
            switch output {
            case .started(let source): startTalk(source)
            case .samples(let samples): hear(samples)
            case .noAudio(let source): noAudio(source)
            case .stopped: stopTalk()
            case .singlePress: perform(buttons.single)
            case .laserDoublePress: if !session.locked { perform(buttons.laserDouble) }
            case .doublePressAction: perform(buttons.double)
            }
        }
    }

    func perform(_ action: ButtonAction) {
        switch action {
        case .none, .type, .record: break
        case .returnKey: pressKey(36)
        case .escape: pressKey(53)
        case .undo: pressKey(6, command: true)
        case .playPause: if canPress() { Typer.playPause() }
        case .spotlight:
            effect.next()
        case .openWebsite:
            open(buttons.website ?? ModeSettings.defaultWebsite)
        }
    }

    func canPress() -> Bool {
        if Typer.isAllowed { return true }
        bar.show("Allow Accessibility so DotControl can press keys", color: .systemOrange, for: 4)
        return false
    }

    func pressKey(_ code: CGKeyCode, command: Bool = false) {
        if canPress() { Typer.press(code, flags: command ? .maskCommand : []) }
    }

    func send(_ command: MouseCommand) {
        link.send(command)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            MainActor.assumeIsolated { self?.link.send(.askStatus) }
        }
    }

    func officialRunning() -> [NSRunningApplication] {
        return NSWorkspace.shared.runningApplications.filter { Controller.officialApps.contains($0.bundleIdentifier ?? "") }
    }
}
