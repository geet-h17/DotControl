import Foundation

enum ButtonAction: String, Codable, CaseIterable {
    case none, type, record, returnKey, escape, undo, playPause, spotlight, openWebsite

    /// Where the words go, for the actions that use the microphone.
    var talk: TalkDestination? {
        switch self {
        case .type: return .type
        case .record: return .record
        default: return nil
        }
    }
}

enum TalkDestination: String { case type, record }

/// What the buttons do in one mode: on the desk, or in the air.
struct ModeSettings: Codable, Equatable {
    var hold = ButtonAction.type
    var double = ButtonAction.type
    var single = ButtonAction.none
    var laserDouble = ButtonAction.spotlight
    /// Only sent once you've chosen it here.
    var dpi: Int?
    /// Opened by a button set to "Open a website".
    var website: String?

    static let defaultWebsite = "https://chatgpt.com"

    /// A web address as typed, made complete. Anything that isn't a website is refused.
    static func websiteAddress(_ text: String) -> String? {
        var address = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !address.contains("://") { address = "https://" + address }
        guard let parts = URLComponents(string: address), ["https", "http"].contains(parts.scheme?.lowercased() ?? ""),
              let host = parts.host, host.contains("."), !host.contains(" ") else { return nil }
        return address
    }
}

enum DotColor: String, Codable, CaseIterable { case red, green, blue, orange, white }

/// How the on-screen pointer effects look.
struct PointerLook: Codable, Equatable {
    var spotlight = true
    var ring = false
    var dot = true
    var spotlightSize = 140.0
    var dim = 0.62
    var ringSize = 40.0
    var dotSize = 14.0
    var color = DotColor.red
}

enum SpeechEngineKind: String, Codable, CaseIterable { case apple, whisper, openai, groq, elevenlabs, custom }

/// A phrase you say, and the text typed in its place.
struct Snippet: Codable, Equatable {
    var say: String
    var text: String
}

struct AppSettings: Codable, Equatable {
    var engine = SpeechEngineKind.apple
    var language = "en-IN"
    var words = ""
    var addSpace = true
    var autoNotes = false
    /// Optional, so older saved settings still load. Recordings wait for you unless this is on.
    private var autoText: Bool?
    var autoTranscribe: Bool { return autoText ?? false }

    // Optional, so settings saved by an older version still load.
    private var deskMode: ModeSettings?
    private var airMode: ModeSettings?
    private var pointerLook: PointerLook?
    private var savedSnippets: [Snippet]?
    private var aiChoice: AIChoice?
    private var speechServices: SpeechServices?
    private var floatingBar: Bool?
    private var dictationLock: Bool?

    /// While you dictate, ignore other buttons, clicks and scrolling.
    var lockWhileDictating: Bool {
        get { return dictationLock ?? true }
        set { dictationLock = newValue }
    }

    /// The bar at the bottom of the screen while you talk. Warnings appear even when it's off.
    var showBar: Bool {
        get { return floatingBar ?? true }
        set { floatingBar = newValue }
    }

    var services: SpeechServices {
        get { return speechServices ?? SpeechServices() }
        set { speechServices = newValue }
    }

    var ai: AIChoice { return aiChoice ?? AIChoice() }

    var snippets: [Snippet] { return savedSnippets ?? [] }

    var look: PointerLook {
        get { return pointerLook ?? PointerLook() }
        set { pointerLook = newValue }
    }

    func mode(air: Bool) -> ModeSettings { return (air ? airMode : deskMode) ?? ModeSettings() }

    mutating func setMode(air: Bool, _ value: ModeSettings) {
        if air { airMode = value } else { deskMode = value }
    }

    // Mouse settings are only sent once you've changed them here.
    var swipeLeft: SwipeAction?
    var swipeRight: SwipeAction?
    var zoom: Bool?
    var inertia: Bool?
    var edgeScroll: Bool?

    /// "auto", or a code such as "fr-FR".
    static func isLanguage(_ text: String) -> Bool {
        return text == "auto" || text.range(of: "^[a-z]{2,3}(-[A-Za-z0-9]{2,4}){0,2}$", options: .regularExpression) != nil
    }
    private static let key = "settings"

    static func load() -> AppSettings {
        guard let data = UserDefaults.standard.data(forKey: key),
              let saved = try? JSONDecoder().decode(AppSettings.self, from: data) else { return AppSettings() }
        return saved
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: AppSettings.key) }
    }

    var mouseCommands: [MouseCommand] {
        var list: [MouseCommand] = []
        if let value = swipeLeft { list.append(.swipeLeft(value)) }
        if let value = swipeRight { list.append(.swipeRight(value)) }
        if let value = zoom { list.append(.zoom(value)) }
        if let value = inertia { list.append(.inertia(value)) }
        if let value = edgeScroll { list.append(.edgeScroll(value)) }
        return list
    }

    /// Applies one change from the settings window. Returns the command to send to the mouse, if any.
    mutating func apply(_ name: String, _ value: Any) -> MouseCommand? {
        let text = value as? String ?? ""
        let flag = value as? Bool ?? false
        let number = (value as? NSNumber)?.doubleValue ?? Double(text) ?? 0
        let parts = name.split(separator: ".").map(String.init)
        if parts.count == 2 {
            if parts[0] == "look" {
                applyLook(parts[1], text: text, flag: flag, number: number)
                return nil
            }
            if parts[0] == "stt" {
                let clean = String(text.trimmingCharacters(in: .whitespaces).prefix(300))
                if parts[1] == "url" { services.url = clean }
                else if CloudSpeech(rawValue: parts[1]) != nil { services.models[parts[1]] = clean }
                return nil
            }
            guard parts[0] == "desk" || parts[0] == "air" else { return nil }
            let air = parts[0] == "air"
            var changed = mode(air: air)
            var command: MouseCommand?
            switch parts[1] {
            case "hold": if let action = ButtonAction(rawValue: text), action == .none || action.talk != nil { changed.hold = action }
            case "double": changed.double = ButtonAction(rawValue: text) ?? changed.double
            // The mouse only turns its microphone on for a hold or a double press.
            case "single": if let action = ButtonAction(rawValue: text), action.talk == nil { changed.single = action }
            case "laserDouble": if let action = ButtonAction(rawValue: text), action.talk == nil { changed.laserDouble = action }
            case "website": if let address = ModeSettings.websiteAddress(text) { changed.website = address }
            case "dpi":
                guard MouseCommand.dpiSteps.contains(where: { $0.dpi == Int(number) }) else { return nil }
                changed.dpi = Int(number)
                command = .dpi(Int(number))
            default: return nil
            }
            setMode(air: air, changed)
            return command
        }
        switch name {
        case "engine": engine = SpeechEngineKind(rawValue: text) ?? engine
        case "language": if AppSettings.isLanguage(text) { language = text }
        case "words": words = String(text.prefix(2000))
        case "addSpace": addSpace = flag
        case "showBar": showBar = flag
        case "lockWhileDictating": lockWhileDictating = flag
        case "autoNotes": autoNotes = flag
        case "autoTranscribe": autoText = flag
        case "provider", "transcriber", "template", "custom", "anthropicModel", "openaiModel", "ollamaModel":
            var changed = ai
            let model = String(text.trimmingCharacters(in: .whitespaces).prefix(100))
            switch name {
            case "provider":
                changed.provider = NoteProvider(rawValue: text) ?? changed.provider
                // A newly chosen provider gets nothing until you ask.
                if changed.provider != ai.provider { autoNotes = false }
            case "transcriber": changed.transcriber = Transcriber(rawValue: text) ?? changed.transcriber
            case "template": changed.template = NoteTemplate(rawValue: text) ?? changed.template
            case "custom": changed.custom = String(text.prefix(4000))
            case "anthropicModel": if !model.isEmpty { changed.anthropicModel = model }
            case "openaiModel": if !model.isEmpty { changed.openaiModel = model }
            default: changed.ollamaModel = model
            }
            aiChoice = changed
        case "snippets":
            guard let list = value as? [[String: Any]] else { return nil }
            savedSnippets = list.prefix(100).map {
                Snippet(say: String(($0["say"] as? String ?? "").prefix(80)), text: String(($0["text"] as? String ?? "").prefix(4000)))
            }
        case "swipeLeft":
            guard let action = SwipeAction(rawValue: Int(number)) else { return nil }
            swipeLeft = action
            return .swipeLeft(action)
        case "swipeRight":
            guard let action = SwipeAction(rawValue: Int(number)) else { return nil }
            swipeRight = action
            return .swipeRight(action)
        case "zoom": zoom = flag; return .zoom(flag)
        case "inertia": inertia = flag; return .inertia(flag)
        case "edgeScroll": edgeScroll = flag; return .edgeScroll(flag)
        default: break
        }
        return nil
    }

    private mutating func applyLook(_ name: String, text: String, flag: Bool, number: Double) {
        var changed = look
        switch name {
        case "spotlight": changed.spotlight = flag
        case "ring": changed.ring = flag
        case "dot": changed.dot = flag
        case "spotlightSize": changed.spotlightSize = min(400, max(60, number))
        case "dim": changed.dim = min(0.9, max(0.3, number))
        case "ringSize": changed.ringSize = min(120, max(20, number))
        case "dotSize": changed.dotSize = min(40, max(6, number))
        case "color": changed.color = DotColor(rawValue: text) ?? changed.color
        default: return
        }
        look = changed
    }

    var vocabulary: [String] {
        // Snippet phrases too, so they're recognised as you wrote them.
        return (snippets.map { $0.say } + words.split { $0 == "," || $0 == "\n" }.map(String.init))
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
}
