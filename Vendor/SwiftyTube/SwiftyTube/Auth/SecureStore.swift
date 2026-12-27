//
//  SecureStore.swift
//  SwiftyTube
//
//  Created by 686udjie on 03/10/2026.
//

import Foundation
import Security

/// Generic-password Keychain wrapper. Throwing; callers map errors.
public struct SecureStore: Sendable {
    public let service: String

    public init(service: String) {
        self.service = service
    }

    public func save(_ data: Data, for key: String) throws {
        var query = baseQuery(for: key)
        SecItemDelete(query as CFDictionary)
        query[kSecValueData as String] = data
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let status = SecItemAdd(query as CFDictionary, nil)
        if status == errSecMissingEntitlement {
            try saveFallback(data, for: key)
            return
        }
        guard status == errSecSuccess else {
            throw SecureStoreError.unhandled(status)
        }
        try? FileManager.default.removeItem(at: fallbackURL(for: key))
    }

    public func load(for key: String) throws -> Data {
        var query = baseQuery(for: key)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecMissingEntitlement {
            return try loadFallback(for: key)
        }
        if status == errSecItemNotFound, let fallback = try? loadFallback(for: key) {
            return fallback
        }
        guard status == errSecSuccess, let data = result as? Data else {
            throw status == errSecItemNotFound ? SecureStoreError.notFound : SecureStoreError.unhandled(status)
        }
        return data
    }

    public func delete(for key: String) throws {
        let status = SecItemDelete(baseQuery(for: key) as CFDictionary)
        try? FileManager.default.removeItem(at: fallbackURL(for: key))
        if status == errSecMissingEntitlement {
            return
        }
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw SecureStoreError.unhandled(status)
        }
    }

    private func fallbackURL(for key: String) -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let safeService = service.replacingOccurrences(of: "/", with: "_")
        let safeKey = key.replacingOccurrences(of: "/", with: "_")
        let dir = base
            .appendingPathComponent(".trop-secure", isDirectory: true)
            .appendingPathComponent(safeService, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("\(safeKey).bin")
    }

    private func saveFallback(_ data: Data, for key: String) throws {
        try data.write(to: fallbackURL(for: key), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    private func loadFallback(for key: String) throws -> Data {
        let url = fallbackURL(for: key)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw SecureStoreError.notFound
        }
        return try Data(contentsOf: url)
    }

    private func baseQuery(for key: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
    }
}

public enum SecureStoreError: Error, Sendable, Equatable {
    case notFound
    case unhandled(OSStatus)
}
