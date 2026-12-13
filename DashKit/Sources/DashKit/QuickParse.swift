import Foundation

/// A task typed in one line: "Call the bank tomorrow 10:00 #finance !1 15min".
public struct QuickTask: Equatable, Sendable {
    public var title = ""
    public var when: String?
    public var time: String?
    public var due: String?
    public var area: String?
    public var priority: Int?
    public var estimate: Int?

    public init() {}
}

/// Reads the marks of a quick line in Lithuanian, Russian and English. What it does not know stays in the title.
public enum QuickParse {
    private static let todayWords: Set<String> = ["šiandien", "siandien", "today", "сегодня"]
    private static let tomorrowWords: Set<String> = ["rytoj", "tomorrow", "завтра"]
    private static let afterWords: Set<String> = ["poryt", "послезавтра"]
    private static let dueWords: Set<String> = ["iki", "до", "by"]
    /// Monday first; a word counts when it starts with one of the stems.
    private static let weekdays: [[String]] = [
        ["pirmad", "понедельн", "monday"], ["antrad", "вторник", "tuesday"], ["trečiad", "treciad", "сред", "wednesday"],
        ["ketvirtad", "четверг", "thursday"], ["penktad", "пятниц", "friday"], ["šeštad", "sestad", "суббот", "saturday"],
        ["sekmad", "воскресень", "sunday"],
    ]

    public static func parse(_ text: String, areas: [String], today: String, in zone: TimeZone = .current) -> QuickTask {
        var task = QuickTask()
        var words: [String] = []
        var dueNext = false
        for raw in text.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" }).map(String.init) {
            let word = raw.lowercased()
            if dueWords.contains(word) && !dueNext {
                dueNext = true
                continue
            }
            if let day = day(word, today: today, zone: zone) {
                if dueNext { task.due = day } else { task.when = day }
                dueNext = false
                continue
            }
            if dueNext {
                // "iki" was an ordinary word.
                words.append(words.isEmpty ? "Iki" : "iki")
                dueNext = false
            }
            if word.hasPrefix("#"), word.count > 1 {
                let code = String(word.dropFirst())
                let hits = areas.filter { $0.hasPrefix(code) }
                if let exact = areas.first(where: { $0 == code }) ?? (hits.count == 1 ? hits[0] : nil) {
                    task.area = exact
                    continue
                }
            }
            if word.count == 2, let mark = word.first, mark == "!" || mark == "p", let n = Int(word.dropFirst()), (1...3).contains(n) {
                task.priority = n
                continue
            }
            if let time = time(word) {
                task.time = time
                continue
            }
            if let minutes = minutes(word) {
                // The server takes any whole number of minutes from 1 to a day.
                task.estimate = min(max(minutes, 1), 1440)
                continue
            }
            words.append(raw)
        }
        task.title = words.joined(separator: " ")
        if task.time != nil && task.when == nil { task.when = today }
        return task
    }

    private static func day(_ word: String, today: String, zone: TimeZone) -> String? {
        if todayWords.contains(word) { return today }
        if tomorrowWords.contains(word) { return Day.shifted(today, by: 1, in: zone) }
        if afterWords.contains(word) { return Day.shifted(today, by: 2, in: zone) }
        if word.hasPrefix("+"), let n = Int(word.dropFirst()), (1...365).contains(n) { return Day.shifted(today, by: n, in: zone) }
        guard let index = weekdays.firstIndex(where: { $0.contains { word.hasPrefix($0) } }), let now = Day.date(today, in: zone) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        // Calendar counts from Sunday = 1.
        let current = (calendar.component(.weekday, from: now) + 5) % 7
        let ahead = (index - current + 7) % 7
        return Day.shifted(today, by: ahead == 0 ? 7 : ahead, in: zone)
    }

    private static func time(_ word: String) -> String? {
        let parts = word.split(separator: ":")
        guard parts.count == 2, parts[1].count == 2, let h = Int(parts[0]), let m = Int(parts[1]), (0...23).contains(h), (0...59).contains(m) else { return nil }
        return String(format: "%02d:%02d", h, m)
    }

    private static func minutes(_ word: String) -> Int? {
        let number = word.prefix { $0.isNumber || $0 == "." || $0 == "," }
        guard let n = Double(number.replacingOccurrences(of: ",", with: ".")), n > 0 else { return nil }
        switch String(word.dropFirst(number.count)) {
        case "m", "min", "мин", "м": return n == n.rounded() ? Int(n) : nil
        case "h", "val", "ч", "час": return Int((n * 60).rounded())
        default: return nil
        }
    }
}
