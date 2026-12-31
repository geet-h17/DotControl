import AppKit
import CoreBluetooth
import Foundation
import ServiceManagement
import Speech
import UniformTypeIdentifiers
import WebKit

/// Transcripts, notes and headlines for saved recordings.
extension Controller {
    func makeNotes(_ name: String, _ transcript: String, _ template: NoteTemplate) {
        guard !notesInProgress.contains(name) else { return }
        notesInProgress.insert(name)
        pushState()
        NoteWriter.write(for: name, transcript: transcript, template: template, choice: settings.ai, localModels: localModels) { [weak self] problem in
            MainActor.assumeIsolated {
                guard let self = self else { return }
                self.notesInProgress.remove(name)
                if let problem = problem { self.call("toast", ["text": "Couldn't write the notes. " + problem]) }
                self.loadRecordings()
                self.pushState()
            }
        }
    }

    func transcribe(_ name: String, with choice: Transcriber, then: ((String) -> Void)? = nil) {
        guard !transcribing.contains(name) else { return }
        transcribing.insert(name)
        pushState()
        Retranscriber.run(name, with: choice, language: settings.language, words: settings.vocabulary, services: settings.services) { [weak self] result in
            MainActor.assumeIsolated {
                guard let self = self else { return }
                self.transcribing.remove(name)
                switch result {
                case .success(let text):
                    // Don't bring back a recording that was deleted meanwhile, or replace words with nothing.
                    if text.isEmpty {
                        self.call("toast", ["text": "No words were recognised."])
                    } else if FileManager.default.fileExists(atPath: RecordingStore.file(name, "wav").path) {
                        RecordingStore.save(transcript: text, for: name)
                        then?(text)
                    }
                case .failure(let error):
                    self.call("toast", ["text": "Couldn't transcribe. " + error.message])
                }
                self.loadRecordings()
                self.pushState()
            }
        }
    }

    /// Transcribes first if that hasn't been done.
    func createNote(_ name: String, _ template: NoteTemplate, with choice: Transcriber) {
        let transcript = (try? String(contentsOf: RecordingStore.file(name, "txt"), encoding: .utf8)) ?? ""
        if transcript.isEmpty {
            transcribe(name, with: choice) { [weak self] text in self?.makeNotes(name, text, template) }
        } else {
            makeNotes(name, transcript, template)
        }
    }

    func findLocalModels() {
        NoteWriter.ollamaModels { [weak self] models in
            MainActor.assumeIsolated {
                self?.localModels = models
                self?.titleNext()
                self?.pushState()
            }
        }
    }

    func loadRecordings() {
        recordings = RecordingStore.list()
        titleNext()
    }

    /// Names one untitled recording at a time, from its note or transcript.
    func titleNext() {
        guard !titling, !localModels.isEmpty,
              let next = recordings.first(where: { $0.title.isEmpty && !($0.notes + $0.transcript).isEmpty && !titleTried.contains($0.name) })
        else { return }
        titling = true
        titleTried.insert(next.name)
        let model = localModels.contains(settings.ai.ollamaModel) ? settings.ai.ollamaModel : localModels[0]
        Titles.write(from: next.notes.isEmpty ? next.transcript : next.notes, model: model) { [weak self] title in
            MainActor.assumeIsolated {
                guard let self = self else { return }
                self.titling = false
                if let title = title, FileManager.default.fileExists(atPath: RecordingStore.file(next.name, "wav").path) {
                    try? title.write(to: RecordingStore.file(next.name, "title"), atomically: true, encoding: .utf8)
                    self.loadRecordings()
                    self.pushState()
                } else {
                    self.titleNext()
                }
            }
        }
    }

    func recordingAction(_ action: String, _ name: String, template: NoteTemplate?) {
        guard RecordingFile.isValid(name), let item = recordings.first(where: { $0.name == name }) else { return }
        switch action {
        case "play":
            player.onChange = { [weak self] in MainActor.assumeIsolated { self?.pushState() } }
            player.toggle(name)
        case "show": NSWorkspace.shared.activateFileViewerSelecting([RecordingStore.file(name, "wav")])
        case "copy", "copyNotes":
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(action == "copy" ? item.transcript : item.notes, forType: .string)
            call("toast", ["text": "Copied"])
        case "notes": createNote(name, template ?? settings.ai.template, with: settings.ai.transcriber)
        case "transcribe": transcribe(name, with: settings.ai.transcriber)
        case "delete":
            if player.playing == name { player.stop() }
            RecordingStore.trash(name)
            loadRecordings()
            pushState()
        default: break
        }
    }
}
