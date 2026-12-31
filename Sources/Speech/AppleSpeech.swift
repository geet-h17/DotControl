import AVFoundation
import Foundation
import Speech

/// Apple's built-in recogniser, restricted to on-device use.
final class AppleSpeechJob: SpeechJob {
    var onPartial: ((String) -> Void)?
    private let recognizer: SFSpeechRecognizer
    private let words: [String]
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var builder = TranscriptBuilder()
    private var completion: ((Result<String, SpeechProblem>) -> Void)?
    private var finishing = false
    private var over = false
    private var generation = 0
    private var restarts = 0
    private var samplesSinceStart = 0
    private let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true)!

    static func problem(language: String) -> SpeechProblem? {
        if SFSpeechRecognizer.authorizationStatus() != .authorized { return .notAllowed }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: language)) else { return .languageMissing }
        if !recognizer.supportsOnDeviceRecognition { return .languageMissing }
        return nil
    }

    init(language: String, words: [String]) throws {
        if let problem = AppleSpeechJob.problem(language: language) { throw problem }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: language)) else { throw SpeechProblem.languageMissing }
        guard recognizer.isAvailable else { throw SpeechProblem.unavailable }
        self.recognizer = recognizer
        self.words = words
        recognizer.queue = OperationQueue.main
        startRequest()
    }

    private func startRequest() {
        generation += 1
        let mine = generation
        samplesSinceStart = 0
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = true
        request.addsPunctuation = true
        request.contextualStrings = Array(words.prefix(100))
        self.request = request
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            self?.handle(result, error, from: mine)
        }
    }

    private func handle(_ result: SFSpeechRecognitionResult?, _ error: Error?, from source: Int) {
        guard !over, source == generation else { return }
        if let result = result {
            builder.update(result.bestTranscription.formattedString)
            onPartial?(builder.text)
        }
        let ended = error != nil || (result?.isFinal ?? false)
        guard ended else { return }
        if finishing {
            complete()
            return
        }
        if let error = error { Log.write("speech restarted: \((error as NSError).domain) \((error as NSError).code)") }
        // Long pauses can end a request early. Carry on with a new one while talking continues.
        builder.commit()
        restarts += 1
        request = nil
        task = nil
        if restarts < 200 {
            let delay = error == nil ? 0.0 : 0.3
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self = self, !self.over, !self.finishing, self.request == nil else { return }
                self.startRequest()
            }
        }
    }

    func add(_ samples: [Int16]) {
        guard !over, !samples.isEmpty, let request = request,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.int16ChannelData else { return }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        for index in 0..<samples.count { channel[0][index] = samples[index] }
        samplesSinceStart += samples.count
        request.append(buffer)
    }

    func finish(_ done: @escaping (Result<String, SpeechProblem>) -> Void) {
        completion = done
        finishing = true
        guard let request = request else {
            complete()
            return
        }
        request.endAudio()
        // The final result sometimes never comes. Use what we have rather than losing it.
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in self?.complete() }
    }

    private func complete() {
        guard !over else { return }
        over = true
        task?.cancel()
        task = nil
        request = nil
        completion?(.success(builder.text))
        completion = nil
    }

    func cancel() {
        over = true
        task?.cancel()
        task = nil
        request = nil
        completion = nil
    }
}
