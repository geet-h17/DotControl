import AVFoundation
import Foundation
import Speech

/// whisper.cpp, for mixed Hindi and English. Transcribes after you finish talking.
final class WhisperJob: SpeechJob {
    var onPartial: ((String) -> Void)?
    private var samples: [Int16] = []
    private let language: String
    private let words: [String]
    private var cancelled = false
    private var finishing = false
    private var previewing = false
    private var previewed = 0

    static let modelName = "ggml-large-v3-turbo-q5_0.bin"

    static var tool: String? {
        return ["/opt/homebrew/bin/whisper-cli", "/usr/local/bin/whisper-cli"].first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Your own model file, if you chose one.
    static var customModel = ""

    static var model: String? {
        if !customModel.isEmpty && FileManager.default.fileExists(atPath: customModel) { return customModel }
        let path = AppFolders.support.appendingPathComponent(modelName).path
        return FileManager.default.fileExists(atPath: path) ? path : nil
    }

    static var isInstalled: Bool { return tool != nil && model != nil }

    init(language: String, words: [String]) throws {
        guard WhisperJob.isInstalled else { throw SpeechProblem.whisperMissing }
        self.language = language == "auto" ? "auto" : String(language.prefix { $0 != "-" })
        self.words = words
    }

    func add(_ new: [Int16]) {
        samples += new
        preview()
    }

    /// Whisper only reads finished clips. So while you talk, it re-reads what you've said so far,
    /// one run at a time. The full clip is still transcribed at the end.
    private func preview() {
        // At least a second of speech, and half a second more than last time.
        guard onPartial != nil, !previewing, !finishing, !cancelled, samples.count >= 16_000, samples.count - previewed >= 8_000 else { return }
        previewed = samples.count
        // Only the last 25 seconds, so long dictation doesn't get slower and slower.
        let recent = Array(samples.suffix(400_000))
        let shortened = recent.count < samples.count
        previewing = true
        let started = run(recent) { [weak self] text in
            guard let self = self else { return }
            self.previewing = false
            guard !self.finishing, !self.cancelled, let text = text, !text.isEmpty else { return }
            self.onPartial?((shortened ? "… " : "") + text)
        }
        if !started { previewing = false }
    }

    /// Returns false if there was nothing to run. The answer is nil when Whisper failed.
    private func run(_ clip: [Int16], done: @escaping (String?) -> Void) -> Bool {
        // Whisper makes up words when it's given silence.
        guard let tool = WhisperJob.tool, let model = WhisperJob.model, loudness(clip) > 0.0015 else { return false }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("dotcontrol-\(UUID().uuidString).wav")
        do {
            let writer = try WavWriter(url: file)
            try writer.append(clip)
            // It also needs at least a second of audio.
            if clip.count < 20_000 { try writer.append([Int16](repeating: 0, count: 20_000 - clip.count)) }
            try writer.close()
        } catch {
            try? FileManager.default.removeItem(at: file)
            return false
        }
        var arguments = ["-m", model, "-f", file.path, "-l", language, "-nt", "-np", "-sns"]
        if !words.isEmpty { arguments += ["--prompt", words.prefix(60).joined(separator: ", ")] }
        runTool(tool, arguments, timeout: 60 + Double(clip.count) / 8_000) { output, status in
            try? FileManager.default.removeItem(at: file)
            if status != 0 { Log.write("whisper ended with status \(status)") }
            done(status == 0 ? WhisperText.clean(output) : nil)
        }
        return true
    }

    func finish(_ done: @escaping (Result<String, SpeechProblem>) -> Void) {
        finishing = true
        guard WhisperJob.isInstalled else { return done(.failure(.whisperMissing)) }
        guard loudness(samples) > 0.0015 else { return done(.success("")) }
        let clip = samples
        samples = []
        let started = run(clip) { text in
            if self.cancelled { return }
            done(text.map { .success($0) } ?? .failure(.failed))
        }
        if !started { done(.failure(.failed)) }
    }

    func cancel() {
        cancelled = true
        samples = []
    }
}
