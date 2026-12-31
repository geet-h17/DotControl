import AppKit
import CoreBluetooth
import Foundation
import ServiceManagement
import Speech
import UniformTypeIdentifiers
import WebKit

/// One stretch of talking, from button press to finished text.
final class Talk {
    let source: TalkSource
    let destination: TalkDestination
    var job: SpeechJob?
    var problem: SpeechProblem?
    var writer: WavWriter?
    var name = ""
    var samples = 0

    init(source: TalkSource, destination: TalkDestination) {
        self.source = source
        self.destination = destination
    }
}

/// The system may answer on any thread, so this stays outside the main-thread classes.
func requestSpeechPermission(_ done: @escaping () -> Void) {
    SFSpeechRecognizer.requestAuthorization { _ in
        DispatchQueue.main.async { done() }
    }
}

func now() -> Double { return ProcessInfo.processInfo.systemUptime }

/// The app's logic. State lives here; each Controller+… file handles one area.
@MainActor
final class Controller: NSObject, NSApplicationDelegate, NSWindowDelegate, WKScriptMessageHandler, NSMenuDelegate {
    var settings = AppSettings.load()
    let link = MouseLink()
    let session = TalkSession()
    let bar = TalkBar()
    let effect = PointerEffect()
    var statusItem: NSStatusItem?
    var icon: MenuBarIcon?
    var panel: MenuPanel?
    var liveText = ""
    /// Kept in memory only, for the Copy button in the menu bar panel.
    var lastText = ""
    var doneWords: Int?
    var levelSent = 0.0
    var talkStarted = 0.0
    var window: NSWindow?
    var web: WKWebView?
    var pageReady = false
    var ticker: Timer?
    var refresher: Timer?
    var mouse: MouseStatus?
    var battery: Int?
    var standardBattery: Int?
    var talk: Talk?
    var inAir: Bool { return mouse?.airMode ?? false }
    var buttons: ModeSettings { return settings.mode(air: inAir) }
    var unfinished: [Talk] = []
    var notesInProgress: Set<String> = []
    var lastPress = ""
    var pressCount = 0
    var heardAudio = false
    var recordings: [Recording] = []
    var localModels: [String] = []
    var titling = false
    var titleTried: Set<String> = []
    var transcribing: Set<String> = []
    let player = Player()
    let download = ModelDownload()
    let inputLock = InputLock()
    static let keyNames = ["anthropic", "openai", "groq", "elevenlabs", "custom"]
    static let officialApps = ["cc.sonicrhino.cheerdots", "mac85E330A6-6A37-4944-A15D-9CB23838F692"]
    func applicationDidFinishLaunching(_ notification: Notification) {
        Log.start(in: AppFolders.recordings)
        let version = ProcessInfo.processInfo.operatingSystemVersionString
        Log.write("DotControl \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?") on macOS \(version)")

        download.onChange = { [weak self] in
            MainActor.assumeIsolated { self?.pushState() }
        }
        effect.look = settings.look
        WhisperJob.customModel = settings.services.whisperModel
        buildMenus()

        link.onState = { [weak self] state in
            MainActor.assumeIsolated { self?.linkChanged(state) }
        }
        link.onPacket = { [weak self] packet in
            MainActor.assumeIsolated { self?.received(packet) }
        }
        link.start()

        let ticker = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(ticker, forMode: .common)
        self.ticker = ticker

        let refresher = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshIfVisible() }
        }
        RunLoop.main.add(refresher, forMode: .common)
        self.refresher = refresher

        let launchedBefore = UserDefaults.standard.bool(forKey: "launchedBefore")
        UserDefaults.standard.set(true, forKey: "launchedBefore")
        if !launchedBefore || SFSpeechRecognizer.authorizationStatus() == .notDetermined || !Typer.isAllowed { showWindow() }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow()
        return true
    }
    func applicationWillTerminate(_ notification: Notification) {
        handle(session.disconnected(at: now()))
        for item in unfinished { try? item.writer?.close() }
    }
}
