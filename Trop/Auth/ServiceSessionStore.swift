//
//  ServiceSessionStore.swift
//  Trop
//
//  One session per service: the token, the cookies that came with it, and the
//  account name once it is known. Kept apart from the YouTube session, which
//  has its own Keychain-backed store because InnerTube rotates it.
//

import Foundation

enum ServiceAccount: String, CaseIterable, Identifiable {
    case youtube
    case soundcloud
    case yandex
    case spotify
    case vk
    case appleMusic

    var id: String { rawValue }

    var title: String {
        switch self {
        case .youtube: return String(localized: "YouTube Music")
        case .soundcloud: return String(localized: "SoundCloud")
        case .yandex: return String(localized: "Yandex Music")
        case .spotify: return String(localized: "Spotify")
        case .vk: return String(localized: "VK Music")
        case .appleMusic: return String(localized: "Apple Music · experimental")
        }
    }

    /// The honest line under the title: what a login actually buys here.
    var detail: String {
        switch self {
        case .youtube: return String(localized: "Plays on its own. Google blocks sign-in inside an embedded browser — import cookies.txt from a regular one.")
        case .soundcloud: return String(localized: "Plays public tracks on its own. Sign-in is needed for likes and your own playlists.")
        case .yandex: return String(localized: "The catalogue always works; the sound needs Yandex Plus.")
        case .spotify: return String(localized: "Catalogue and import. No sound: Spotify streams only to its own players.")
        case .vk: return String(localized: "Catalogue and your playlists. VK closed the audio API to third-party apps.")
        case .appleMusic: return String(localized: "EXPERIMENTAL. Full playback through MusicKit, but the system player does the playing, not ours.")
        }
    }
}

struct ServiceSession: Codable, Equatable {
    var token: String?
    var cookies: [String: String] = [:]
    var accountName: String?
    var savedAt: Date = Date()

    var isConnected: Bool {
        if let token, !token.isEmpty { return true }
        return !cookies.isEmpty
    }
}

enum ServiceSessionStore {
    private static func key(_ account: ServiceAccount) -> String {
        "service.session.v1.\(account.rawValue)"
    }

    static func session(_ account: ServiceAccount) -> ServiceSession? {
        guard let data = UserDefaults.standard.data(forKey: key(account)) else { return nil }
        return try? JSONDecoder().decode(ServiceSession.self, from: data)
    }

    static func save(_ session: ServiceSession, for account: ServiceAccount) {
        guard let data = try? JSONEncoder().encode(session) else { return }
        UserDefaults.standard.set(data, forKey: key(account))
    }

    static func clear(_ account: ServiceAccount) {
        UserDefaults.standard.removeObject(forKey: key(account))
    }

    /// Pushes a fresh session into the source that actually uses it, so the
    /// next search does not need the user to retype anything.
    static func apply(_ session: ServiceSession, to account: ServiceAccount) {
        switch account {
        case .yandex:
            if let token = session.token { YandexSource.setToken(token) }
        case .soundcloud:
            if let id = session.token { SoundCloudSource.setClientID(id) }
        default:
            break
        }
    }

    static func adopt(_ outcome: ServiceLoginOutcome, for account: ServiceAccount, accountName: String? = nil) {
        var session = ServiceSession()
        session.token = outcome.token
        session.cookies = outcome.cookies
        session.accountName = accountName
        save(session, for: account)
        apply(session, to: account)
    }
}
