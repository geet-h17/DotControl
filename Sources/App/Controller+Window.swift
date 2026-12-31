import AppKit
import CoreBluetooth
import Foundation
import ServiceManagement
import Speech
import UniformTypeIdentifiers
import WebKit

/// The main window: what it shows and what it asks for.
extension Controller {
    func showWindow() {
        if window == nil {
            let configuration = WKWebViewConfiguration()
            configuration.userContentController.add(self, name: "app")
            let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 860, height: 620), configuration: configuration)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 860, height: 620),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            window.title = "DotControl"
            window.isReleasedWhenClosed = false
            window.minSize = NSSize(width: 720, height: 520)
            window.contentView = web
            window.delegate = self
            window.center()
            if let page = Bundle.main.url(forResource: "window", withExtension: "html") {
                web.loadFileURL(page, allowingReadAccessTo: page)
            }
            self.window = window
            self.web = web
        }
        loadRecordings()
        findLocalModels()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        pushState()
    }

    func refreshIfVisible() {
        if window?.isVisible == true { pushState() }
    }

    func call(_ function: String, _ value: [String: Any]) {
        guard pageReady, window?.isVisible == true,
              let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]),
              let json = String(data: data, encoding: .utf8) else { return }
        web?.evaluateJavaScript("app.\(function)(\(json))", completionHandler: nil)
    }

    func pushState() {
        updateIcon()
        pushPanel()
        guard window?.isVisible == true else { return }
        var state: [String: Any] = [
            "link": "\(link.state)",
            "talking": talk != nil,
            "writing": !unfinished.isEmpty,
            "bluetoothAllowed": link.state != .notAllowed,
            "speech": SFSpeechRecognizer.authorizationStatus() == .authorized,
            "accessibility": Typer.isAllowed,
            "official": !officialRunning().isEmpty,
            "whisper": WhisperJob.isInstalled,
            "whisperTool": WhisperJob.tool != nil,
            "download": ["percent": download.percent ?? -1, "problem": download.problem, "size": ModelDownload.megabytes] as [String: Any],
            "canRemoveModel": FileManager.default.fileExists(atPath: ModelDownload.file.path),
            "ai": object(settings.ai) ?? [:],
            "keys": Dictionary(uniqueKeysWithValues: Controller.keyNames.map { ($0, Keys.has($0)) }),
            "services": Dictionary(uniqueKeysWithValues: CloudSpeech.allCases.map { ($0.rawValue, settings.services.model($0)) }),
            "serverURL": settings.services.url,
            "whisperModel": WhisperJob.model.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "",
            "ownWhisperModel": !settings.services.whisperModel.isEmpty,
            "whisperSize": WhisperJob.model.flatMap { (try? FileManager.default.attributesOfItem(atPath: $0))?[.size] as? Int }.map { $0 / 1_000_000 } ?? 0,
            "localModels": localModels,
            "notesProblem": NoteWriter.problem(settings.ai, localModels: localModels) ?? "",
            "transcribing": transcribing.sorted(),
            "playing": player.playing,
            "login": SMAppService.mainApp.status == .enabled,
            "modes": ["desk": modeState(air: false), "air": modeState(air: true)],
            "look": object(settings.look) ?? [:],
            "languages": Languages.all,
            "usage": Usage.week(),
            "snippets": object(settings.snippets) ?? [],
            "log": Array(Log.recent.suffix(120)),
            "notesInProgress": notesInProgress.sorted(),
            "languageProblem": languageProblem() ?? "",
        ]
        if let battery = battery { state["battery"] = battery }
        if let mouse = mouse {
            state["mouse"] = ["air": mouse.airMode, "zoom": mouse.zoom, "edgeScroll": mouse.edgeScroll, "dpi": mouse.dpi,
                              "model": mouse.modelName, "firmware": mouse.firmware] as [String: Any]
        }
        if let value = object(settings) { state["settings"] = value }
        state["showBar"] = settings.showBar
        state["lockWhileDictating"] = settings.lockWhileDictating
        state["recordings"] = recordings.map { ["name": $0.name, "seconds": $0.seconds, "transcript": $0.transcript, "notes": $0.notes, "title": $0.title] as [String: Any] }
        call("state", state)
    }

    func object<T: Encodable>(_ value: T) -> Any? {
        guard let data = try? JSONEncoder().encode(value) else { return nil }
        return try? JSONSerialization.jsonObject(with: data)
    }

    func modeState(air: Bool) -> Any {
        return object(settings.mode(air: air)) ?? [:]
    }

    func languageProblem() -> String? {
        if settings.engine == .whisper { return WhisperJob.isInstalled ? nil : SpeechProblem.whisperMissing.message }
        if let service = CloudSpeech(rawValue: settings.engine.rawValue) { return service.problem(settings.services) }
        // The missing permission has its own row in the window.
        guard SFSpeechRecognizer.authorizationStatus() == .authorized else { return nil }
        return AppleSpeechJob.problem(language: settings.language == "auto" ? "en-IN" : settings.language)?.message
    }

    func change(_ name: String, _ value: Any) {
        // A speed for the other mode is only saved, and sent when you switch to it.
        if let command = settings.apply(name, value), !name.hasPrefix(inAir ? "desk." : "air.") { send(command) }
        effect.look = settings.look
        if name == "showBar" && !settings.showBar { bar.hide() }
        settings.save()
        pushState()
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let action = body["do"] as? String else { return }
        let name = body["name"] as? String ?? ""
        switch action {
        case "ready":
            pageReady = true
            pushState()
        case "set":
            if let value = body["value"] { change(name, value) }
            if name == "provider" { findLocalModels() }
        case "downloadModel":
            download.start()
        case "cancelDownload":
            download.cancel()
        case "removeModel":
            try? FileManager.default.removeItem(at: ModelDownload.file)
            pushState()
        case "copyBrew":
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString("brew install whisper-cpp", forType: .string)
            call("toast", ["text": "Copied. Paste it into Terminal."])
        case "openBrew":
            open("https://brew.sh")
        case "chooseModel":
            chooseWhisperModel()
        case "defaultModel":
            useWhisperModel("")
        case "saveKey":
            if Controller.keyNames.contains(name), let value = body["value"] as? String {
                call("toast", ["text": Keys.save(value, for: name) ? (value.isEmpty ? "Key removed" : "Key saved in your Keychain") : "The Keychain didn't accept the key."])
                pushState()
            }
        case "askSpeech":
            if SFSpeechRecognizer.authorizationStatus() == .notDetermined {
                requestSpeechPermission { [weak self] in
                    MainActor.assumeIsolated { self?.pushState() }
                }
            } else {
                openPrivacy("Privacy_SpeechRecognition")
            }
        case "askAccessibility":
            Typer.askPermission()
        case "openBluetooth":
            openPrivacy("Privacy_Bluetooth")
        case "openDictation":
            open("x-apple.systempreferences:com.apple.Keyboard-Settings.extension")
        case "reconnect":
            link.reconnect()
        case "quitOfficial":
            for app in officialRunning() { app.terminate() }
        case "login":
            do {
                if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() }
            } catch {
                Log.write("login item: \(error.localizedDescription)")
                call("toast", ["text": "macOS didn't allow that. Add DotControl in System Settings > General > Login Items."])
            }
            pushState()
        case "tryPointer":
            effect.next()
        case "copyLog":
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(Log.recent.joined(separator: "\n"), forType: .string)
            call("toast", ["text": "Log copied"])
        case "openFolder":
            NSWorkspace.shared.open(AppFolders.recordings)
        case "play", "show", "copy", "copyNotes", "notes", "delete", "transcribe":
            recordingAction(action, name, template: (body["template"] as? String).flatMap(NoteTemplate.init(rawValue:)))
        default:
            break
        }
    }

    func chooseWhisperModel() {
        let panel = NSOpenPanel()
        panel.message = "Choose a whisper.cpp model file (ggml-….bin)"
        panel.allowedContentTypes = [UTType(filenameExtension: "bin") ?? .data]
        if panel.runModal() == .OK, let url = panel.url { useWhisperModel(url.path) }
    }

    func useWhisperModel(_ path: String) {
        var services = settings.services
        services.whisperModel = path
        settings.services = services
        WhisperJob.customModel = path
        settings.save()
        pushState()
    }

    func openPrivacy(_ pane: String) {
        open("x-apple.systempreferences:com.apple.preference.security?" + pane)
    }

    func open(_ address: String) {
        if let url = URL(string: address) { NSWorkspace.shared.open(url) }
    }
}
