import AuthenticationServices
import CryptoKit
import Foundation
import UIKit

/// Sign-in with a Google account. The server does the talking to Google; the app only opens its page in the system
/// browser sheet and gets a one-time code back on its own address, which it then exchanges for the sign-in cookie.
enum GoogleSignIn {
    static let scheme = "manodiena"

    enum Failure: LocalizedError {
        case refused(String)
        case notStarted

        var errorDescription: String? {
            switch self {
            case .refused("forbidden"): return "Ši Google paskyra čia neįleidžiama"
            case .refused("off"): return "Serveryje prisijungimas per Google neįjungtas"
            case .refused: return "Google prisijungimas nepavyko"
            case .notStarted: return "Nepavyko atidaryti prisijungimo lango"
            }
        }
    }

    /// The cookie value, or nil when the person closed the sheet.
    @MainActor
    static func signIn(base: URL) async throws -> String? {
        let verifier = random()
        let challenge = base64url(Data(SHA256.hash(data: Data(verifier.utf8))))
        guard var page = URLComponents(string: base.absoluteString + "/api/auth/google/start") else { throw APIError.badAddress }
        page.queryItems = [URLQueryItem(name: "app", value: "1"), URLQueryItem(name: "challenge", value: challenge)]
        guard let url = page.url else { throw APIError.badAddress }
        let back: URL
        do {
            back = try await Sheet().open(url)
        } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
            return nil
        }
        let items = URLComponents(url: back, resolvingAgainstBaseURL: false)?.queryItems ?? []
        if let problem = items.first(where: { $0.name == "error" })?.value { throw Failure.refused(problem) }
        guard let code = items.first(where: { $0.name == "code" })?.value else { throw Failure.refused("") }
        return try await API.exchange(base: base, code: code, verifier: verifier)
    }

    /// The system generator of Swift: unlike SecRandomCopyBytes it cannot fail and leave zeros behind.
    private static func random() -> String {
        base64url(Data((0..<32).map { _ in UInt8.random(in: .min ... .max) }))
    }

    private static func base64url(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}

/// One showing of the sheet. It shares cookies with Safari, so a person signed in to Google there only picks the account.
@MainActor
private final class Sheet: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?

    func open(_ page: URL) async throws -> URL {
        defer { session = nil }
        return try await withCheckedThrowingContinuation { continuation in
            let once = Once(continuation)
            let s = ASWebAuthenticationSession(url: page, callback: .customScheme(GoogleSignIn.scheme)) { url, error in
                once.resume(with: url.map { .success($0) } ?? .failure(error ?? GoogleSignIn.Failure.notStarted))
            }
            s.presentationContextProvider = self
            session = s
            if !s.start() { once.resume(with: .failure(GoogleSignIn.Failure.notStarted)) }
        }
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.flatMap(\.windows).first { $0.isKeyWindow } ?? ASPresentationAnchor()
    }
}

/// The session may both refuse to start and call its completion, on any thread: only the first answer counts.
private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<URL, any Error>?

    init(_ continuation: CheckedContinuation<URL, any Error>) { self.continuation = continuation }

    func resume(with result: Result<URL, any Error>) {
        lock.lock()
        let first = continuation
        continuation = nil
        lock.unlock()
        first?.resume(with: result)
    }
}
