import Foundation

/// The address the owner types in: "dash.example.org" or a whole URL. Only https, only the host and the port are kept.
public enum ServerAddress {
    public static func url(from text: String) -> URL? {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return nil }
        if !text.contains("://") { text = "https://" + text }
        guard let parts = URLComponents(string: text), parts.scheme?.lowercased() == "https",
              let host = parts.host, !host.isEmpty, host.contains(".") || host == "localhost" else { return nil }
        var clean = URLComponents()
        clean.scheme = "https"
        clean.host = host.lowercased()
        clean.port = parts.port
        return clean.url
    }
}

/// The sign-in cookie of the server.
public enum AuthCookie {
    public static let name = "dash_auth"

    /// The value out of a Set-Cookie header, which may hold several cookies.
    public static func token(fromSetCookie header: String) -> String? {
        guard let start = header.range(of: name + "=") else { return nil }
        let value = header[start.upperBound...].prefix { $0 != ";" && $0 != "," && $0 != " " }
        guard value.count >= 16, value.allSatisfy({ $0.isHexDigit }) else { return nil }
        return String(value)
    }
}

/// The body of an HTML form.
public enum FormBody {
    public static func encode(_ fields: [(String, String)]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let escape = { (s: String) in s.addingPercentEncoding(withAllowedCharacters: allowed) ?? "" }
        return Data(fields.map { escape($0.0) + "=" + escape($0.1) }.joined(separator: "&").utf8)
    }
}
