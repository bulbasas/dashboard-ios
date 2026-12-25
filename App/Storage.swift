import CryptoKit
import DashKit
import Foundation
import Security
import UIKit

/// The sign-in token: in the Keychain of this iPhone only, not in backups of other devices.
enum Keychain {
    private static func query(_ key: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: Bundle.main.bundleIdentifier ?? "dash", kSecAttrAccount as String: key]
    }

    static func get(_ key: String) -> String? {
        var q = query(key)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func set(_ value: String, for key: String) {
        delete(key)
        var q = query(key)
        q[kSecValueData as String] = Data(value.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(q as CFDictionary, nil)
    }

    static func delete(_ key: String) {
        SecItemDelete(query(key) as CFDictionary)
    }
}

/// The last answers of the server and the pictures, kept on the iPhone so the screens open without a connection.
struct DiskCache: Sendable {
    static let answers = DiskCache(name: mark + "answers")
    static let images = DiskCache(name: mark + "images")
    /// Not a copy of anything: the system must not clear it when the space runs out.
    static let drafts = DiskCache(name: mark + "drafts", lasting: true)

    /// The pictures with made-up data have folders of their own: nothing real is cleared or mixed with them.
    private static var mark: String {
        #if DEBUG
        return Demo.isOn ? "demo-" : ""
        #else
        return ""
        #endif
    }

    private let folder: URL
    private let lasting: Bool

    private init(name: String, lasting: Bool = false) {
        let root = FileManager.default.urls(for: lasting ? .applicationSupportDirectory : .cachesDirectory, in: .userDomainMask)[0]
        folder = root.appendingPathComponent(name, isDirectory: true)
        self.lasting = lasting
        makeFolder()
    }

    private func makeFolder() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard lasting else { return }
        // Caches never go into a backup; what lies here must not either.
        var url = folder
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    private func file(_ key: String) -> URL {
        let name = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return folder.appendingPathComponent(name)
    }

    /// False: it is not on the disk.
    @discardableResult
    func save(_ data: Data, for key: String) -> Bool {
        do {
            try data.write(to: file(key), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            return true
        } catch {
            return false
        }
    }

    func load(_ key: String) -> (data: Data, saved: Date)? {
        let url = file(key)
        guard let data = try? Data(contentsOf: url) else { return nil }
        let saved = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date()
        return (data, saved)
    }

    func remove(_ key: String) {
        try? FileManager.default.removeItem(at: file(key))
    }

    func clear() {
        try? FileManager.default.removeItem(at: folder)
        makeFolder()
    }
}

/// What was typed and not sent yet: it outlives a restart of the app and an expired sign-in, not a sign-out.
enum Drafts {
    static var diary: [DiaryDraft] {
        get { load("diary") ?? [] }
        set { save(newValue.isEmpty ? nil : newValue, "diary") }
    }

    static var task: TaskDraft? {
        get { load("task") }
        set { save(newValue, "task") }
    }

    static var edits: [TaskEdit] {
        get { load("edits") ?? [] }
        set { save(newValue.isEmpty ? nil : newValue, "edits") }
    }

    /// New tasks begun on the page of a project, by its number: each project keeps its own.
    static var projectTasks: [Int: TaskDraft] {
        get { load("projectTasks") ?? [:] }
        set { save(newValue.isEmpty ? nil : newValue, "projectTasks") }
    }

    static var projects: [ProjectDraft] {
        get { load("projects") ?? [] }
        set { keep(newValue) }
    }

    /// False: the disk did not take them, and what lay there before is still there.
    @discardableResult
    static func keep(_ projects: [ProjectDraft]) -> Bool {
        save(projects.isEmpty ? nil : projects, "projects")
    }

    static var count: Int { diary.count + edits.count + projectTasks.count + projects.count + (task == nil ? 0 : 1) }

    private static func load<T: Decodable>(_ key: String) -> T? {
        DiskCache.drafts.load(key).flatMap { try? JSONDecoder().decode(T.self, from: $0.data) }
    }

    @discardableResult
    private static func save<T: Encodable>(_ value: T?, _ key: String) -> Bool {
        guard let value else {
            DiskCache.drafts.remove(key)
            return true
        }
        guard let data = try? JSONEncoder().encode(value) else { return false }
        return DiskCache.drafts.save(data, for: key)
    }
}

/// Pictures behind the sign-in: memory first, then the disk, then the server.
enum ImageStore {
    private static let memory: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 300
        return cache
    }()

    static func forgetAll() {
        memory.removeAllObjects()
    }

    static func image(_ path: String, _ query: [String: String], api: API?) async -> UIImage? {
        let key = path + "?" + query.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "&")
        if let image = memory.object(forKey: key as NSString) { return image }
        if let saved = DiskCache.images.load(key), let image = UIImage(data: saved.data) {
            memory.setObject(image, forKey: key as NSString)
            return image
        }
        guard let api, let data = try? await api.get(path, query), let image = UIImage(data: data) else { return nil }
        DiskCache.images.save(data, for: key)
        memory.setObject(image, forKey: key as NSString)
        return image
    }
}
