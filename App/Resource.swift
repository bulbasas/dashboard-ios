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
    private var key = ""

    /// When the shown answer was asked for; a saved copy has no such moment.
    private var asked = Date.distantPast

    /// What is shown was asked for at that moment or later.
    func isFresh(since moment: Date) -> Bool {
        asked >= moment
    }

    func load(_ path: String, _ query: [String: String] = [:], model: AppModel) async {
        guard let api = model.api else { return }
        let wanted = path + "?" + query.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "&")
        let began = Date()
        if wanted != key {
            key = wanted
            asked = .distantPast
            problem = nil
            if let saved = DiskCache.answers.load(wanted), let copy = try? JSON(data: saved.data) {
                json = copy
                updated = saved.saved
            } else {
                json = .null
                updated = nil
            }
        }
        loading = true
        defer { if key == wanted { loading = false } }
        do {
            let data = try await api.get(path, query)
            let fresh = try JSON(data: data)
            // An answer that was asked for earlier than the one shown comes too late.
            guard key == wanted, began >= asked else { return }
            asked = began
            json = fresh
            updated = Date()
            problem = nil
            DiskCache.answers.save(data, for: wanted)
        } catch is CancellationError {
        } catch APIError.unauthorized {
            model.expire()
        } catch {
            guard key == wanted else { return }
            problem = (error as? LocalizedError)?.errorDescription ?? "Serveris atsakė nesuprantamai"
        }
    }
}
