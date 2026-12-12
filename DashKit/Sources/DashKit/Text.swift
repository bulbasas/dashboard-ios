import Foundation

/// Numbers as the screens show them. Lithuanian habits: a comma for decimals, a space between thousands.
public enum Fmt {
    /// 7.42 hours -> "7 h 25 min".
    public static func hours(_ hours: Double) -> String {
        minutes(Int((hours * 60).rounded()))
    }

    /// 125 -> "2 h 05 min", 45 -> "45 min".
    public static func minutes(_ total: Int) -> String {
        let total = max(0, total)
        if total < 60 { return "\(total) min" }
        let rest = total % 60
        return rest == 0 ? "\(total / 60) h" : "\(total / 60) h \(String(format: "%02d", rest)) min"
    }

    /// 12345.6 -> "12 346".
    public static func whole(_ value: Double) -> String {
        let digits = String(Int(abs(value).rounded()))
        var out = ""
        for (i, ch) in digits.enumerated() {
            if i > 0 && (digits.count - i) % 3 == 0 { out.append("\u{00A0}") }
            out.append(ch)
        }
        return (value < 0 && out != "0" ? "−" : "") + out
    }

    /// 45.26 with 1 digit -> "45,3".
    public static func number(_ value: Double, digits: Int) -> String {
        if digits <= 0 { return whole(value) }
        return String(format: "%.\(min(digits, 4))f", value).replacingOccurrences(of: ".", with: ",").replacingOccurrences(of: "-", with: "−")
    }

    /// 5230 m -> "5,2 km"; 800 m -> "800 m".
    public static func distance(meters: Double) -> String {
        meters < 1000 ? "\(Int(meters.rounded())) m" : number(meters / 1000, digits: 1) + " km"
    }
}

/// The four bands of the recovery score, as the server names them.
public enum RecoveryBand: Int, Sendable {
    case low, medium, good, great

    public init(score: Int) {
        self = score >= 80 ? .great : score >= 60 ? .good : score >= 40 ? .medium : .low
    }

    public var name: String {
        switch self {
        case .great: return "Puikus"
        case .good: return "Geras"
        case .medium: return "Vidutinis"
        case .low: return "Žemas"
        }
    }
}
