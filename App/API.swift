import DashKit
import Foundation

enum APIError: LocalizedError {
    case badAddress, wrongPassword, tooManyAttempts, unauthorized, offline, badAnswer
    case server(Int, String?)
    /// The tasks said no and why.
    case refused(Refusal)

    var errorDescription: String? {
        switch self {
        case .badAddress: return "Neteisingas serverio adresas. Reikia https adreso, pvz. dash.example.org"
        case .wrongPassword: return "Neteisingas slaptažodis"
        case .tooManyAttempts: return "Per daug bandymų. Pabandykite po 15 minučių"
        case .unauthorized: return "Prisijungimas nebegalioja"
        case .offline: return "Nėra ryšio su serveriu"
        case .badAnswer: return "Serveris atsakė nesuprantamai"
        case .server(let code, let message): return message ?? "Serverio klaida \(code)"
        case .refused(let refusal): return refusal.text
        }
    }
}

/// The server: every request carries the sign-in cookie, nothing else is kept between requests.
final class API: Sendable {
    let base: URL
    private let token: String
    private let session: URLSession

    init(base: URL, token: String) {
        self.base = base
        self.token = token
        session = URLSession(configuration: Self.configuration())
    }

    private static func configuration() -> URLSessionConfiguration {
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.urlCache = nil
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.timeoutIntervalForRequest = 30
        #if DEBUG
        if Demo.isOn { c.protocolClasses = [DemoServer.self] }
        #endif
        return c
    }

    /// Exchanges the password for the cookie value. The server answers a form with a redirect; the cookie is on that answer.
    static func signIn(base: URL, password: String) async throws -> String {
        let session = URLSession(configuration: configuration())
        defer { session.finishTasksAndInvalidate() }
        guard let url = URL(string: base.absoluteString + "/api/auth/login") else { throw APIError.badAddress }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpShouldHandleCookies = false
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = FormBody.encode([("password", password), ("next", "/")])
        let response: URLResponse
        do {
            (_, response) = try await session.data(for: request, delegate: StayHere())
        } catch {
            throw APIError.offline
        }
        guard let http = response as? HTTPURLResponse else { throw APIError.badAnswer }
        if http.statusCode == 429 { throw APIError.tooManyAttempts }
        guard (300..<400).contains(http.statusCode) else { throw APIError.server(http.statusCode, nil) }
        guard let header = http.value(forHTTPHeaderField: "Set-Cookie"), let token = AuthCookie.token(fromSetCookie: header) else {
            throw APIError.wrongPassword
        }
        return token
    }

    func get(_ path: String, _ query: [String: String] = [:]) async throws -> Data {
        try await send(request(path, query))
    }

    @discardableResult
    func send(_ method: String, _ path: String, body: [String: Any]) async throws -> JSON {
        var r = request(path, [:])
        r.httpMethod = method
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        return try JSON(data: try await send(r))
    }

    func run(_ call: ServerCall) async throws -> JSON {
        var r = request(call.path, call.query)
        r.httpMethod = call.method
        if let body = call.body {
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try JSONEncoder().encode(body)
        }
        return try JSON(data: try await send(r))
    }

    /// A list with all its pages in one answer; ten of them are more than a person has.
    func pages(_ call: ServerCall) async throws -> Data {
        var pages = Pages()
        var query = call.query
        for _ in 0..<10 {
            guard let next = pages.add(try JSON(data: try await get(call.path, query))) else { break }
            query["offset"] = "\(next)"
        }
        return try JSONEncoder().encode(pages.joined)
    }

    /// A request without a body: DELETE, or POST of an action.
    @discardableResult
    func call(_ method: String, _ path: String, _ query: [String: String] = [:]) async throws -> JSON {
        var r = request(path, query)
        r.httpMethod = method
        return try JSON(data: try await send(r))
    }

    /// Sends a file as the body itself; the server reads its name from a header.
    func upload(_ path: String, data: Data, filename: String) async throws -> JSON {
        var r = request(path, [:])
        r.httpMethod = "POST"
        r.timeoutInterval = 300
        r.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        r.setValue(filename.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "file", forHTTPHeaderField: "x-filename")
        let (answer, response): (Data, URLResponse)
        do {
            (answer, response) = try await session.upload(for: r, from: data)
        } catch {
            throw APIError.offline
        }
        guard let http = response as? HTTPURLResponse else { throw APIError.badAnswer }
        if http.statusCode == 401 { throw APIError.unauthorized }
        let json = try? JSON(data: answer)
        guard (200..<300).contains(http.statusCode), let json else {
            throw APIError.server(http.statusCode, json?["error"]["message"].string ?? json?["error"].string)
        }
        return json
    }

    /// The address and the header of a file behind the sign-in, for a video player.
    func signed(_ path: String) -> (url: URL, headers: [String: String])? {
        guard let url = request(path, [:]).url else { return nil }
        return (url, ["Cookie": "\(AuthCookie.name)=\(token)"])
    }

    /// Exchanges the code of the sign-in page for the cookie value.
    static func exchange(base: URL, code: String, verifier: String) async throws -> String {
        let session = URLSession(configuration: configuration())
        defer { session.finishTasksAndInvalidate() }
        guard let url = URL(string: base.absoluteString + "/api/auth/google/exchange") else { throw APIError.badAddress }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["code": code, "verifier": verifier])
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw APIError.offline
        }
        guard let http = response as? HTTPURLResponse else { throw APIError.badAnswer }
        let json = try? JSON(data: data)
        guard http.statusCode == 200, let token = json?["token"].string else {
            throw APIError.server(http.statusCode, json?["error"]["message"].string ?? json?["error"].string)
        }
        return token
    }

    private func request(_ path: String, _ query: [String: String]) -> URLRequest {
        var parts = URLComponents(string: base.absoluteString) ?? URLComponents()
        parts.path = path
        if !query.isEmpty {
            parts.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        var r = URLRequest(url: parts.url ?? base)
        r.httpShouldHandleCookies = false
        r.setValue("\(AuthCookie.name)=\(token)", forHTTPHeaderField: "Cookie")
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        return r
    }

    private func send(_ request: URLRequest) async throws -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw APIError.offline
        }
        guard let http = response as? HTTPURLResponse else { throw APIError.badAnswer }
        if http.statusCode == 401 { throw APIError.unauthorized }
        guard (200..<300).contains(http.statusCode) else {
            let answer = try? JSON(data: data)
            if request.url?.path().hasPrefix("/api/tasks") == true, let answer, let refusal = Refusal(status: http.statusCode, answer: answer) {
                throw APIError.refused(refusal)
            }
            throw APIError.server(http.statusCode, answer?["error"]["message"].string ?? answer?["error"].string)
        }
        return data
    }
}

/// Keeps the answer with the redirect instead of following it.
private final class StayHere: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        nil
    }
}
