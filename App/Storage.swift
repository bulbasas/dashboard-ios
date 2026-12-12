import CryptoKit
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
    static let answers = DiskCache(name: "answers")
    static let images = DiskCache(name: "images")

    private let folder: URL

    private init(name: String) {
        let root = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        folder = root.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func file(_ key: String) -> URL {
        let name = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return folder.appendingPathComponent(name)
    }

    func save(_ data: Data, for key: String) {
        try? data.write(to: file(key), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    func load(_ key: String) -> (data: Data, saved: Date)? {
        let url = file(key)
        guard let data = try? Data(contentsOf: url) else { return nil }
        let saved = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date()
        return (data, saved)
    }

    func clear() {
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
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
