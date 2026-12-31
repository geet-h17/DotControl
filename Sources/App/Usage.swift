import Foundation

/// How much you've dictated, day by day, for the Home page. Only numbers are kept, never words.
enum Usage {
    private static let key = "usage"
    private static func day(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    static func add(words: Int, seconds: Double) {
        var all = UserDefaults.standard.dictionary(forKey: key) as? [String: [Double]] ?? [:]
        let today = day(Date())
        let old = all[today].flatMap { $0.count == 3 ? $0 : nil } ?? [0, 0, 0]
        all[today] = [old[0] + Double(words), old[1] + 1, old[2] + seconds]
        // Two months is plenty.
        for name in all.keys.sorted().dropLast(60) { all[name] = nil }
        UserDefaults.standard.set(all, forKey: key)
    }

    /// The last seven days, oldest first.
    static func week() -> [[String: Any]] {
        let all = UserDefaults.standard.dictionary(forKey: key) as? [String: [Double]] ?? [:]
        return (0..<7).reversed().map { ago in
            let name = day(Calendar.current.date(byAdding: .day, value: -ago, to: Date()) ?? Date())
            let values = all[name].flatMap { $0.count == 3 ? $0 : nil } ?? [0, 0, 0]
            return ["day": name, "words": Int(values[0]), "count": Int(values[1]), "seconds": values[2]]
        }
    }
}
