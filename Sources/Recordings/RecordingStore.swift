import Foundation

struct Recording {
    let name: String
    var seconds: Double
    var transcript: String
    var notes: String
    var title: String
}

/// Recordings are ordinary files: a .wav, a .txt transcript and an optional .md with notes.
enum RecordingStore {
    static func file(_ name: String, _ type: String) -> URL {
        return AppFolders.recordings.appendingPathComponent(name + "." + type)
    }

    static func list() -> [Recording] {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: AppFolders.recordings.path)) ?? []
        let names = files.filter { $0.hasSuffix(".wav") }.map { String($0.dropLast(4)) }.filter(RecordingFile.isValid)
        return names.sorted(by: >).prefix(200).map { name in
            let size = ((try? FileManager.default.attributesOfItem(atPath: file(name, "wav").path))?[.size] as? NSNumber)?.doubleValue ?? 44
            return Recording(
                name: name,
                seconds: max(0, (size - 44) / 32_000),
                transcript: (try? String(contentsOf: file(name, "txt"), encoding: .utf8)) ?? "",
                notes: (try? String(contentsOf: file(name, "md"), encoding: .utf8)) ?? "",
                title: (try? String(contentsOf: file(name, "title"), encoding: .utf8)) ?? ""
            )
        }
    }

    static func save(transcript: String, for name: String) {
        // Keep the transcript being replaced.
        if let old = try? String(contentsOf: file(name, "txt"), encoding: .utf8), !old.isEmpty, old != transcript {
            try? old.write(to: file(name, "before.txt"), atomically: true, encoding: .utf8)
        }
        // A new transcript gets a new headline.
        try? FileManager.default.removeItem(at: file(name, "title"))
        try? transcript.write(to: file(name, "txt"), atomically: true, encoding: .utf8)
    }

    static func trash(_ name: String) {
        guard RecordingFile.isValid(name) else { return }
        for type in ["wav", "txt", "md", "title", "before.txt"] {
            let url = file(name, type)
            if FileManager.default.fileExists(atPath: url.path) { try? FileManager.default.trashItem(at: url, resultingItemURL: nil) }
        }
    }
}
