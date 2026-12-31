import AVFoundation
import Foundation
import Speech

/// Turns one talking session into text. Audio stays on this Mac.
protocol SpeechJob: AnyObject {
    var onPartial: ((String) -> Void)? { get set }
    func add(_ samples: [Int16])
    func finish(_ done: @escaping (Result<String, SpeechProblem>) -> Void)
    func cancel()
}

enum SpeechProblem: Error {
    case notAllowed, languageMissing, unavailable, whisperMissing, failed
    case service(String)

    var message: String {
        switch self {
        case .notAllowed: return "Allow Speech Recognition for DotControl in System Settings."
        case .languageMissing: return "This language isn't on your Mac yet. Add it in System Settings > Keyboard > Dictation."
        case .unavailable: return "Speech recognition isn't available right now."
        case .whisperMissing: return "Whisper isn't set up yet. Open Voice > Dictation, or switch back to Apple speech."
        case .failed: return "Transcription didn't finish. Please try again."
        case .service(let message): return message
        }
    }
}

/// The languages offered in the window.
enum Languages {
    /// Languages Apple's recogniser doesn't list here, which Whisper understands.
    private static let extra = ["bn-IN", "gu-IN", "kn-IN", "ml-IN", "mr-IN", "pa-IN", "ta-IN", "te-IN", "ur-IN"]

    static let all: [[String: Any]] = {
        let apple = Set(SFSpeechRecognizer.supportedLocales().map { $0.identifier.replacingOccurrences(of: "_", with: "-") })
        let prefixes = Set(apple.map { String($0.prefix { $0 != "-" }) })
        let added = extra.filter { !prefixes.contains(String($0.prefix { $0 != "-" })) }
        let names = Locale(identifier: "en_US")
        return (apple.map { ($0, true) } + added.map { ($0, false) })
            .map { (code: $0.0, apple: $0.1, name: names.localizedString(forIdentifier: $0.0) ?? $0.0) }
            .sorted { $0.name < $1.name }
            .map { ["code": $0.code, "name": $0.name, "apple": $0.apple] }
    }()
}
