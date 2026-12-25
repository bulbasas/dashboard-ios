import DashKit
import Foundation
import Observation

/// The tabs at the bottom.
enum AppTab: Hashable {
    case today, tasks, diary, health
}

/// Who is signed in and to which server. The address is typed in by the owner; the app knows no server of its own.
@MainActor
@Observable
final class AppModel {
    private(set) var api: API?
    /// The tab on the screen; a tile of the first page may change it.
    var tab = AppTab.today

    private static let serverKey = "server"
    private static let tokenKey = "token"

    init() {
        #if DEBUG
        if Demo.isOn {
            Demo.begin()
            api = API(base: Demo.address, token: "demo")
            tab = .tasks
            return
        }
        #endif
        if let text = UserDefaults.standard.string(forKey: Self.serverKey), let url = URL(string: text),
           let token = Keychain.get(Self.tokenKey) {
            api = API(base: url, token: token)
        }
    }

    /// The address typed in last time, to fill the sign-in form.
    var lastServer: String {
        guard let url = UserDefaults.standard.string(forKey: Self.serverKey).flatMap({ URL(string: $0) }), let host = url.host() else { return "" }
        return url.port.map { "\(host):\($0)" } ?? host
    }

    /// How many drafts a sign-in to this address would take away: they stay with the server they were typed for.
    func draftsLost(at server: String) -> Int {
        guard let url = ServerAddress.url(from: server), UserDefaults.standard.string(forKey: Self.serverKey) != url.absoluteString else { return 0 }
        return Drafts.count
    }

    func signIn(server: String, password: String) async throws {
        guard let url = ServerAddress.url(from: server) else { throw APIError.badAddress }
        let token = try await API.signIn(base: url, password: password)
        enter(url, token: token)
    }

    /// Sign-in with the Google account the server lets in. False: the person closed the sheet.
    func signInWithGoogle(server: String) async throws -> Bool {
        guard let url = ServerAddress.url(from: server) else { throw APIError.badAddress }
        guard let token = try await GoogleSignIn.signIn(base: url) else { return false }
        enter(url, token: token)
        return true
    }

    private func enter(_ url: URL, token: String) {
        // Drafts stay with the server they were typed for; the sign-in form has asked about them.
        if UserDefaults.standard.string(forKey: Self.serverKey) != url.absoluteString { DiskCache.drafts.clear() }
        Keychain.set(token, for: Self.tokenKey)
        UserDefaults.standard.set(url.absoluteString, forKey: Self.serverKey)
        api = API(base: url, token: token)
    }

    /// The server no longer knows the token. What was typed and not sent waits for the next sign-in.
    func expire() {
        leave()
    }

    /// Forgets the token and everything saved from the server. The address stays for the next sign-in.
    func signOut() {
        DiskCache.drafts.clear()
        leave()
    }

    private func leave() {
        Keychain.delete(Self.tokenKey)
        DiskCache.answers.clear()
        DiskCache.images.clear()
        ImageStore.forgetAll()
        BoardChoice.forget()
        tab = .today
        api = nil
    }
}
