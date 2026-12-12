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

    func load(_ path: String, _ query: [String: String] = [:], model: AppModel) async {
        guard let api = model.api else { return }
        let wanted = path + "?" + query.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "&")
        if wanted != key {
            key = wanted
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
            guard key == wanted else { return }
            json = fresh
            updated = Date()
            problem = nil
            DiskCache.answers.save(data, for: wanted)
        } catch is CancellationError {
        } catch APIError.unauthorized {
            model.signOut()
        } catch {
            guard key == wanted else { return }
            problem = (error as? LocalizedError)?.errorDescription ?? "Serveris atsakė nesuprantamai"
        }
    }
}
