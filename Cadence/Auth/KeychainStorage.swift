//
// KeychainStorage.swift
//  Cadence
//
// Created by 686udjie on 29/06/2026.
//

import Foundation

// Wraps iOS Security framework for encrypted Codable persistence
actor KeychainStorage {
  static let sessionKey = "sessionState"
  static let profilesKey = "profiles"

  private let store = SecureStore(service: "com.trop.app")

  nonisolated func loadSessionState() async throws -> SessionState {
    try loadDataDecoded(for: KeychainStorage.sessionKey)
  }

  nonisolated func loadProfiles() -> [SavedProfile] {
    (try? loadDataDecoded(for: KeychainStorage.profilesKey)) ?? []
  }

  // Saves a Codable value to Keychain, replacing any existing entry for the key.
  // Falls back to protected sandbox storage if Keychain entitlements are absent.
  nonisolated func save<T: Codable>(_ value: T, for key: String) throws {
    let encoded = try JSONEncoder().encode(value)
    do {
      try store.save(encoded, for: key)
      try? FileManager.default.removeItem(at: fallbackURL(for: key))
    } catch {
      try saveFallback(encoded, for: key)
    }
  }

  private nonisolated func loadDataDecoded<T: Codable>(for key: String) throws -> T {
    if let data = try? store.load(for: key) {
      return try JSONDecoder().decode(T.self, from: data)
    }
    let data = try Data(contentsOf: fallbackURL(for: key))
    return try JSONDecoder().decode(T.self, from: data)
  }

  // Removes all stored session data from Keychain
  nonisolated func clear() throws {
    try? store.delete(for: KeychainStorage.sessionKey)
    try? FileManager.default.removeItem(at: fallbackURL(for: KeychainStorage.sessionKey))
  }

  private nonisolated func fallbackURL(for key: String) -> URL {
    let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
      ?? FileManager.default.temporaryDirectory
    let dir = base.appendingPathComponent("TropAuth", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir.appendingPathComponent("\(key).dat")
  }

  private nonisolated func saveFallback(_ data: Data, for key: String) throws {
    try data.write(to: fallbackURL(for: key), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
  }
}
