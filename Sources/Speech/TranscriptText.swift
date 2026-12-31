import Foundation

/// Joins live speech results. Apple's on-device recogniser starts its text over
/// after a pause, which would otherwise lose everything said before it.
struct TranscriptBuilder {
    private(set) var committed = ""
    private(set) var current = ""

    var text: String { TranscriptBuilder.join(committed, current) }

    mutating func update(_ new: String) {
        let next = new.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !next.isEmpty else { return }
        if TranscriptBuilder.startsOver(from: current, to: next) {
            committed = TranscriptBuilder.join(committed, current)
        } else if !committed.isEmpty && TranscriptBuilder.words(next).starts(with: TranscriptBuilder.words(committed)) {
            // The final result sometimes contains everything again.
            committed = ""
        }
        current = next
    }

    /// Call when one recognition request has ended and another will follow.
    mutating func commit() {
        committed = text
        current = ""
    }

    static func words(_ text: String) -> [String] {
        return text.lowercased().split { !$0.isLetter && !$0.isNumber && !$0.unicodeScalars.contains { CharacterSet.nonBaseCharacters.contains($0) } }.map(String.init)
    }

    static func startsOver(from old: String, to new: String) -> Bool {
        let before = words(old)
        let after = words(new)
        guard before.count >= 3 else { return false }
        guard after.count * 2 <= before.count else { return false }
        return before.prefix(1) != after.prefix(1)
    }

    static func join(_ left: String, _ right: String) -> String {
        if left.isEmpty { return right }
        if right.isEmpty { return left }
        return left + " " + right
    }
}

enum WhisperText {
    /// Whisper describes silence and noise in brackets. Those aren't words the person said.
    static func clean(_ raw: String) -> String {
        var text = raw.replacingOccurrences(of: "\n", with: " ")
        for pattern in ["\\[[A-Z_ ]+\\]", "\\((?:silence|music|noise|inaudible|blank_audio)\\)"] {
            text = text.replacingOccurrences(of: pattern, with: " ", options: [.regularExpression, .caseInsensitive])
        }
        text = text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

enum Snippets {
    private static let letter = "[\\p{L}\\p{M}\\p{N}]"

    /// Puts your saved text wherever you said its phrase. Capitals and punctuation don't matter.
    static func expand(_ transcript: String, _ snippets: [Snippet]) -> String {
        // Longer phrases first, so "my email address" wins over "my email".
        let usable = snippets.map { (words: TranscriptBuilder.words($0.say), text: $0.text) }
            .filter { !$0.words.isEmpty && !$0.text.isEmpty }
            .sorted { $0.words.joined().count > $1.words.joined().count }
        guard !usable.isEmpty else { return transcript }

        // Saying only the phrase types only the text, without the full stop the recogniser adds.
        let said = TranscriptBuilder.words(transcript)
        if let match = usable.first(where: { $0.words == said }) { return match.text }

        let patterns = usable.map { item in
            "(" + item.words.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "[^\\p{L}\\p{M}\\p{N}]+") + ")"
        }
        let pattern = "(?<!\(letter))(?:" + patterns.joined(separator: "|") + ")(?!\(letter))"
        guard let search = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return transcript }

        // One pass, so text that was just inserted is never expanded again.
        var result = transcript as NSString
        let matches = search.matches(in: transcript, range: NSRange(location: 0, length: result.length))
        for match in matches.reversed() {
            guard let index = usable.indices.first(where: { match.range(at: $0 + 1).location != NSNotFound }) else { continue }
            result = result.replacingCharacters(in: match.range, with: usable[index].text) as NSString
        }
        return result as String
    }
}
