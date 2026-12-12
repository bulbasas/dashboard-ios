import Foundation

/// Calendar days as the server names them: "2026-03-09".
public enum Day {
    private static func calendar(_ zone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }

    /// Noon of that day, so a change of the clock never moves it to a neighbour.
    public static func date(_ day: String, in zone: TimeZone = .current) -> Date? {
        let parts = day.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, (1...12).contains(parts[1]), (1...31).contains(parts[2]) else { return nil }
        let wanted = DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12)
        guard let date = calendar(zone).date(from: wanted) else { return nil }
        // 31 February becomes 3 March: not a day.
        return string(date, in: zone) == String(day.prefix(10)) ? date : nil
    }

    public static func string(_ date: Date, in zone: TimeZone = .current) -> String {
        let c = calendar(zone).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    public static func today(in zone: TimeZone = .current, now: Date = Date()) -> String {
        string(now, in: zone)
    }

    public static func shifted(_ day: String, by days: Int, in zone: TimeZone = .current) -> String? {
        guard let from = date(day, in: zone), let to = calendar(zone).date(byAdding: .day, value: days, to: from) else { return nil }
        return string(to, in: zone)
    }
}
