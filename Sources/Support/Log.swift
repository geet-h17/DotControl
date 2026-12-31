import Foundation

/// A small technical log for fixing problems. It never contains what you say.
enum Log {
    static var url: URL?
    private static let queue = DispatchQueue(label: "log")
    private(set) static var recent: [String] = []

    /// Call from the main thread.
    static func write(_ message: String) {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm:ss.SSS"
        let line = formatter.string(from: Date()) + "  " + message
        recent.append(line)
        if recent.count > 200 { recent.removeFirst(recent.count - 200) }
        guard let url = url else { return }
        queue.async {
            let data = Data((line + "\n").utf8)
            if let handle = try? FileHandle(forWritingTo: url) {
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
                try? handle.close()
            } else {
                try? data.write(to: url)
            }
        }
    }

    static func start(in folder: URL) {
        let file = folder.appendingPathComponent("DotControl log.txt")
        if let size = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? NSNumber, size.intValue > 500_000 {
            try? FileManager.default.removeItem(at: file)
        }
        url = file
    }
}
