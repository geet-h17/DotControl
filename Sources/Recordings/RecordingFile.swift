import Foundation

enum RecordingFile {
    static func name(for date: Date, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return formatter.string(from: date)
    }

    /// Only names this app creates, so a message from the window can't reach other files.
    static func isValid(_ name: String) -> Bool {
        return name.range(of: "^\\d{4}-\\d{2}-\\d{2} \\d{2}\\.\\d{2}\\.\\d{2}$", options: .regularExpression) != nil
    }
}
