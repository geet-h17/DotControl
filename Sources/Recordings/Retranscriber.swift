import AVFoundation
import Foundation
import Security
import Speech

/// Makes a fresh transcript of a saved recording.
enum Retranscriber {
    /// Kept while Whisper works.
    private static var running: [String: WhisperJob] = [:]

    static func run(_ name: String, with choice: Transcriber, language: String, words: [String], services: SpeechServices,
                    done: @escaping (Result<String, AIError>) -> Void) {
        guard let data = try? Data(contentsOf: RecordingStore.file(name, "wav")), data.count > 44 else {
            return done(.failure(AIError(message: "The recording couldn't be read.")))
        }
        let bytes = [UInt8](data.dropFirst(44))
        let samples = stride(from: 0, to: bytes.count - 1, by: 2).map { Int16(bitPattern: UInt16(bytes[$0]) | UInt16(bytes[$0 + 1]) << 8) }
        if let service = CloudSpeech(rawValue: choice.rawValue) {
            return service.transcribe(samples, language: language, words: words, settings: services, done: done)
        }
        guard WhisperJob.isInstalled, let job = try? WhisperJob(language: "auto", words: words) else {
            return apple(name, language: language == "auto" ? "en-IN" : language, words: words, done: done)
        }
        job.add(samples)
        running[name] = job
        job.finish { result in
            running[name] = nil
            done(result.mapError { AIError(message: $0.message) })
        }
    }

    /// Without Whisper, Apple's on-device recogniser reads the file.
    private static func apple(_ name: String, language: String, words: [String], done: @escaping (Result<String, AIError>) -> Void) {
        if let problem = AppleSpeechJob.problem(language: language) { return done(.failure(AIError(message: problem.message))) }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: language)) else {
            return done(.failure(AIError(message: SpeechProblem.languageMissing.message)))
        }
        recognizer.queue = OperationQueue.main
        let request = SFSpeechURLRecognitionRequest(url: RecordingStore.file(name, "wav"))
        request.requiresOnDeviceRecognition = true
        request.addsPunctuation = true
        request.contextualStrings = Array(words.prefix(100))
        var builder = TranscriptBuilder()
        var over = false
        tasks[name] = recognizer.recognitionTask(with: request) { result, error in
            guard !over else { return }
            if let result = result { builder.update(result.bestTranscription.formattedString) }
            guard error != nil || result?.isFinal == true else { return }
            over = true
            tasks[name] = nil
            if builder.text.isEmpty && error != nil { return done(.failure(AIError(message: SpeechProblem.failed.message))) }
            done(.success(builder.text))
        }
    }

    private static var tasks: [String: SFSpeechRecognitionTask] = [:]
}
