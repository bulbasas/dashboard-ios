import DashKit
import Foundation
import Observation

/// One answer of the server on a screen. The saved copy shows at once; the fresh one replaces it when it comes.
/// Without a connection the copy stays, marked as old.
@MainActor
@Observable
final class Resource {
    private(set) var json: JSON = .null
    /// When the shown data left the server.
    private(set) var updated: Date?
    /// The last request failed: what is shown is the saved copy.
    private(set) var problem: String?
    private(set) var loading = false
    /// The server does not know the question: it is older than the app.
    private(set) var unsupported = false
    private var key = ""
    /// The number of the last request: only its end is the end of the loading.
    private var round = 0

    /// When the shown answer was asked for; a saved copy has no such moment.
    private var asked = Date.distantPast

    /// What is shown was asked for at that moment or later.
    func isFresh(since moment: Date) -> Bool {
        asked >= moment
    }

    /// What is shown, or on its way, is the answer to this question.
    func asks(_ call: ServerCall) -> Bool {
        key == Self.key(call.path, call.query)
    }

    private static func key(_ path: String, _ query: [String: String]) -> String {
        path + "?" + query.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "&")
    }

    func load(_ call: ServerCall, pages: Bool = false, model: AppModel) async {
        await load(call.path, call.query, model: model) { api in
            pages ? try await api.pages(call) : try await api.get(call.path, call.query)
        }
    }

    func load(_ path: String, _ query: [String: String] = [:], model: AppModel) async {
        await load(path, query, model: model) { try await $0.get(path, query) }
    }

    private func load(_ path: String, _ query: [String: String], model: AppModel, _ ask: (API) async throws -> Data) async {
        guard let api = model.api else { return }
        let wanted = Self.key(path, query)
        let began = Date()
        if wanted != key {
            key = wanted
            asked = .distantPast
            problem = nil
            unsupported = false
            if let saved = DiskCache.answers.load(wanted), let copy = try? JSON(data: saved.data) {
                json = copy
                updated = saved.saved
            } else {
                json = .null
                updated = nil
            }
        }
        loading = true
        round += 1
        let mine = round
        defer { if round == mine { loading = false } }
        do {
            let data = try await ask(api)
            let fresh = try JSON(data: data)
            // An answer that was asked for earlier than the one shown comes too late.
            guard key == wanted, began >= asked else { return }
            asked = began
            json = fresh
            updated = Date()
            problem = nil
            unsupported = false
            DiskCache.answers.save(data, for: wanted)
        } catch is CancellationError {
        } catch APIError.unauthorized {
            model.expire()
        } catch {
            // Nor does an old failure say anything about a newer answer, or a request that was given up.
            guard key == wanted, began >= asked, !Task.isCancelled else { return }
            unsupported = Self.isUnknown(error)
            problem = (error as? LocalizedError)?.errorDescription ?? "Serveris atsakė nesuprantamai"
        }
    }

    /// No such address, or a word in the question the server does not take.
    private static func isUnknown(_ error: any Error) -> Bool {
        switch error {
        case APIError.server(404, _), APIError.server(405, _): return true
        case APIError.refused(let refusal): return refusal.code == "validation"
        default: return false
        }
    }
}
