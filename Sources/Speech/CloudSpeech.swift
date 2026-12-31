import Foundation

/// Speech-to-text services you bring your own key for. Choosing one sends your audio to it.
enum CloudSpeech: String, CaseIterable {
    case openai, groq, elevenlabs, custom

    var name: String {
        switch self {
        case .openai: return "OpenAI"
        case .groq: return "Groq"
        case .elevenlabs: return "ElevenLabs"
        case .custom: return "your server"
        }
    }

    var defaultModel: String {
        switch self {
        case .openai: return "gpt-transcribe"
        case .groq: return "whisper-large-v3-turbo"
        case .elevenlabs: return "scribe_v2"
        case .custom: return "whisper-1"
        }
    }

    /// An https address, or plain http only when the server is on this Mac.
    static func serverAddress(_ text: String) -> String? {
        var address = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while address.hasSuffix("/") { address.removeLast() }
        guard let parts = URLComponents(string: address), let host = parts.host, !host.isEmpty else { return nil }
        if parts.scheme == "https" { return address }
        guard parts.scheme == "http", host == "localhost" || host == "127.0.0.1" else { return nil }
        return address.replacingOccurrences(of: "//localhost", with: "//127.0.0.1")
    }

    func problem(_ settings: SpeechServices) -> String? {
        if self == .custom { return CloudSpeech.serverAddress(settings.url) == nil ? "Enter your server's address under Voice > Dictation." : nil }
        return Keys.has(rawValue) ? nil : "Add your \(name) API key under Voice > Dictation."
    }

    func transcribe(_ samples: [Int16], language: String, words: [String], settings: SpeechServices,
                    done: @escaping (Result<String, AIError>) -> Void) {
        if let problem = problem(settings) { return done(.failure(AIError(message: problem))) }
        // Ten minutes at a time, which is under every service's upload limit.
        let size = 16_000 * 600
        let parts = stride(from: 0, to: samples.count, by: size).map { Array(samples[$0..<min($0 + size, samples.count)]) }
        send(parts, language: language, words: words, settings: settings, sofar: [], done: done)
    }

    private func send(_ parts: [[Int16]], language: String, words: [String], settings: SpeechServices, sofar: [String],
                      done: @escaping (Result<String, AIError>) -> Void) {
        guard let part = parts.first else { return done(.success(sofar.joined(separator: " "))) }
        let model = settings.model(self)
        var fields = [(self == .elevenlabs ? "model_id" : "model", model)]
        let code = String(language.prefix { $0 != "-" })
        // OpenAI's current model takes lists of languages and keywords; older ones take single fields.
        if self == .openai && model.hasPrefix("gpt-transcribe") {
            if language != "auto" { fields.append(("languages[]", code)) }
            for word in words.prefix(60) {
                let safe = word.filter { !"<>\r\n".contains($0) }
                if !safe.isEmpty { fields.append(("keywords[]", safe)) }
            }
        } else {
            if language != "auto" { fields.append((self == .elevenlabs ? "language_code" : "language", code)) }
            if !words.isEmpty && self != .elevenlabs { fields.append(("prompt", words.prefix(60).joined(separator: ", "))) }
        }

        let boundary = "dotcontrol-" + UUID().uuidString
        var body = Data()
        for (key, value) in fields {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(key)\"\r\n\r\n\(value)\r\n".utf8))
        }
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"speech.wav\"\r\nContent-Type: audio/wav\r\n\r\n".utf8))
        body.append(CloudSpeech.wav(part))
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))

        var headers = ["content-type": "multipart/form-data; boundary=" + boundary]
        let key = Keys.read(rawValue) ?? ""
        let address: String
        switch self {
        case .openai: address = "https://api.openai.com/v1/audio/transcriptions"
        case .groq: address = "https://api.groq.com/openai/v1/audio/transcriptions"
        case .elevenlabs: address = "https://api.elevenlabs.io/v1/speech-to-text"
        case .custom: address = (CloudSpeech.serverAddress(settings.url) ?? "") + "/audio/transcriptions"
        }
        if self == .elevenlabs { headers["xi-api-key"] = key } else if !key.isEmpty { headers["authorization"] = "Bearer " + key }

        Web.send(address, headers: headers, body: body, timeout: 120) { result in
            switch result {
            case .failure(let error): done(.failure(error))
            case .success(let reply):
                let text = (reply["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                self.send(Array(parts.dropFirst()), language: language, words: words, settings: settings, sofar: sofar + [text], done: done)
            }
        }
    }

    /// 16 kHz, mono, 16-bit.
    private static func wav(_ samples: [Int16]) -> Data {
        var data = Data()
        func number(_ value: Int, _ length: Int) { for i in 0..<length { data.append(UInt8((value >> (8 * i)) & 0xff)) } }
        data.append(Data("RIFF".utf8)); number(36 + samples.count * 2, 4); data.append(Data("WAVEfmt ".utf8))
        number(16, 4); number(1, 2); number(1, 2); number(16_000, 4); number(32_000, 4); number(2, 2); number(16, 2)
        data.append(Data("data".utf8)); number(samples.count * 2, 4)
        for sample in samples { number(Int(UInt16(bitPattern: sample)), 2) }
        return data
    }
}

/// Your choices for those services, and your own Whisper model.
struct SpeechServices: Codable, Equatable {
    var models: [String: String] = [:]
    var url = ""
    var whisperModel = ""

    func model(_ service: CloudSpeech) -> String {
        let chosen = models[service.rawValue] ?? ""
        return chosen.isEmpty ? service.defaultModel : chosen
    }
}

/// Live words come from a recogniser on this Mac; the final text comes from the service you chose.
final class CloudJob: SpeechJob {
    var onPartial: ((String) -> Void)? {
        didSet { preview?.onPartial = onPartial }
    }
    /// Set when the service failed and this Mac's own text was used.
    private(set) var note: String?
    private let service: CloudSpeech
    private let settings: SpeechServices
    private let language: String
    private let words: [String]
    private let preview: SpeechJob?
    private var samples: [Int16] = []
    private var cancelled = false

    init(service: CloudSpeech, settings: SpeechServices, language: String, words: [String]) throws {
        if let problem = service.problem(settings) { throw SpeechProblem.service(problem) }
        self.service = service
        self.settings = settings
        self.language = language
        self.words = words
        let apple = try? AppleSpeechJob(language: language == "auto" ? "en-IN" : language, words: words)
        preview = apple ?? (try? WhisperJob(language: language, words: words))
    }

    func add(_ new: [Int16]) {
        samples += new
        preview?.add(new)
    }

    func finish(_ done: @escaping (Result<String, SpeechProblem>) -> Void) {
        guard loudness(samples) > 0.0015 else {
            preview?.cancel()
            return done(.success(""))
        }
        service.transcribe(samples, language: language, words: words, settings: settings) { result in
            if self.cancelled { return }
            switch result {
            case .success(let text):
                self.preview?.cancel()
                done(.success(text))
            case .failure(let error):
                // Don't lose what you said: fall back to this Mac.
                guard let preview = self.preview else { return done(.failure(.service("\(self.service.name): \(error.message)"))) }
                self.note = "\(self.service.name) failed, so this Mac's text was used."
                preview.finish(done)
            }
        }
    }

    func cancel() {
        cancelled = true
        preview?.cancel()
        samples = []
    }
}
