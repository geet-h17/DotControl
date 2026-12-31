import AppKit
import CoreBluetooth
import Foundation
import ServiceManagement
import Speech
import UniformTypeIdentifiers
import WebKit

/// From button down to typed text or a saved recording.
extension Controller {
    func startTalk(_ source: TalkSource) {
        guard let destination = (source == .hold ? buttons.hold : buttons.double).talk else { return }
        let new = Talk(source: source, destination: destination)
        Log.write("talk started: \(source.rawValue), \(destination.rawValue), \(settings.engine.rawValue) \(settings.language)")

        // A recording is only saved. You choose what to do with it afterwards.
        if destination == .type { do {
            let job: SpeechJob
            if let service = CloudSpeech(rawValue: settings.engine.rawValue) {
                job = try CloudJob(service: service, settings: settings.services, language: settings.language, words: settings.vocabulary)
            } else if settings.engine == .whisper {
                job = try WhisperJob(language: settings.language, words: settings.vocabulary)
            } else {
                let language = settings.language == "auto" ? "en-IN" : settings.language
                job = try AppleSpeechJob(language: language, words: settings.vocabulary)
            }
            job.onPartial = { [weak self, weak new] text in
                MainActor.assumeIsolated {
                    guard let self = self, let new = new, self.talk === new else { return }
                    self.progress(text, color: new.destination == .record ? .systemRed : .systemGreen)
                    self.call("live", ["text": text])
                    self.liveText = text
                    self.pushPanel()
                }
            }
            new.job = job
        } catch {
            new.problem = error as? SpeechProblem ?? .failed
            Log.write("speech unavailable: \(new.problem.map { "\($0)" } ?? "")")
        } }

        if destination == .record {
            new.name = RecordingFile.name(for: Date())
            do {
                new.writer = try WavWriter(url: RecordingStore.file(new.name, "wav"))
            } catch {
                Log.write("couldn't create the recording: \(error.localizedDescription)")
                bar.show("Couldn't save to Documents > Cheerdots Recordings", color: .systemOrange, for: 5)
            }
        }
        // If you've been clicking in the panel, hand the keyboard back before anything is typed.
        if destination == .type && panel?.isShown == true && NSApp.isActive && window?.isVisible != true {
            panel?.close()
            NSApp.hide(nil)
        }
        talk = new
        talkStarted = now()
        // Only for typing. A long recording mustn't lock you out of your Mac.
        session.locked = destination == .type && settings.lockWhileDictating
        if session.locked { inputLock.start() }
        liveText = ""

        if settings.engine == .apple && SFSpeechRecognizer.authorizationStatus() == .notDetermined {
            requestSpeechPermission { [weak self] in
                MainActor.assumeIsolated { self?.pushState() }
            }
        }
        if destination == .type, let problem = new.problem {
            bar.show(problem.message, color: .systemOrange, for: 5)
        } else {
            progress(destination == .record ? (source == .hold ? "Recording. Let go to stop." : "Recording. Press once to stop.") : "Listening…", color: destination == .record ? .systemRed : .systemGreen)
        }
        updateIcon()
        pushState()
    }

    func hear(_ samples: [Int16]) {
        guard let talk = talk else { return }
        talk.samples += samples.count
        talk.job?.add(samples)
        do { try talk.writer?.append(samples) } catch {
            Log.write("recording write failed: \(error.localizedDescription)")
            try? talk.writer?.close()
            talk.writer = nil
            bar.show("Recording stopped: the disk may be full", color: .systemOrange, for: 6)
        }
        let volume = loudness(samples)
        bar.level(volume)
        // Speech is quiet as numbers go, so stretch it to fill the bars.
        let level = min(1, (volume * 6).squareRoot())
        icon?.hear(level)
        if panel?.isShown == true, now() - levelSent > 0.07 {
            levelSent = now()
            panel?.call("level", ["value": level, "seconds": now() - talkStarted])
        }
    }

    func noAudio(_ source: TalkSource) {
        Log.write("no audio from the mouse after \(source.rawValue)")
        let other = source == .hold && buttons.double.talk != nil
        bar.show(other ? "No sound from the mouse. Try pressing twice instead." : "No sound from the mouse.", color: .systemOrange, for: 4)
    }

    func stopTalk() {
        guard let ended = talk else { return }
        talk = nil
        session.locked = false
        inputLock.stop()
        updateIcon()
        let seconds = Double(ended.samples) / 16_000
        Log.write(String(format: "talk ended: %.1f s of audio, %d good and %d bad frames", seconds, session.goodFrames, session.badFrames))

        if let writer = ended.writer {
            try? writer.close()
            if ended.samples == 0 {
                RecordingStore.trash(ended.name)
            } else {
                progress("Recording saved", color: .systemGreen, for: 2)
                loadRecordings()
                // Automatic steps never upload audio.
                if settings.autoNotes {
                    createNote(ended.name, settings.ai.template, with: .mac)
                } else if settings.autoTranscribe {
                    transcribe(ended.name, with: .mac)
                }
            }
        }
        guard ended.samples > 0 else {
            ended.job?.cancel()
            pushState()
            return
        }
        guard let job = ended.job else {
            pushState()
            return
        }

        unfinished.append(ended)
        progress("Writing…", color: .systemBlue)
        job.finish { [weak self] result in
            MainActor.assumeIsolated { self?.finished(ended, result) }
        }
        pushState()
    }

    func finished(_ item: Talk, _ result: Result<String, SpeechProblem>) {
        unfinished.removeAll { $0 === item }
        // Don't cover the bar if you've already started talking again.
        let quiet = talk != nil
        switch result {
        case .failure(let problem):
            if !quiet { bar.show(problem.message, color: .systemOrange, for: 5) }
        case .success(let text):
            Log.write("transcribed \(text.count) characters")
            if text.isEmpty {
                if !quiet { bar.show("Didn't catch that", color: .systemOrange, for: 2) }
            } else {
                Usage.add(words: text.split(whereSeparator: { $0.isWhitespace }).count, seconds: Double(item.samples) / 16_000)
                let output = Snippets.expand(text, settings.snippets)
                lastText = output
                doneWords = text.split(whereSeparator: { $0.isWhitespace }).count
                let typed = Typer.type(settings.addSpace ? output + " " : output)
                if !quiet {
                    if let note = (item.job as? CloudJob)?.note { bar.show(note, color: .systemOrange, for: 5) }
                    else if typed { bar.hide() } else { bar.copied() }
                }
                call("live", ["text": text])
            }
        }
        pushState()
    }

    /// The running commentary on the floating bar, which you can switch off. Warnings don't come through here.
    func progress(_ text: String, color: NSColor, for seconds: Double? = nil) {
        // Hiding also clears a warning left over from the last time.
        if settings.showBar { bar.show(text, color: color, for: seconds) } else { bar.hide() }
    }
}
