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

    var id: String { rawValue }

    var title: String {
        switch self {
        case .youtube: return String(localized: "YouTube Music")
        case .soundcloud: return String(localized: "SoundCloud")
        case .yandex: return String(localized: "Yandex Music")
        }
    }

    /// The honest line under the title: what a login actually buys here.
    var detail: String {
        switch self {
        case .youtube: return String(localized: "Plays on its own. Google blocks sign-in inside an embedded browser — import cookies.txt from a regular one.")
        case .soundcloud: return String(localized: "Plays public tracks on its own. Sign-in is needed for likes and your own playlists.")
        case .yandex: return String(localized: "The catalogue always works; the sound needs Yandex Plus.")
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
    /// Tokens and cookies live in the Keychain: a session is a password, and
    /// UserDefaults is a plain file inside the app container.
    private static let store = SecureStore(service: "com.trop.service.sessions")

    private static func key(_ account: ServiceAccount) -> String {
        "service.session.v1.\(account.rawValue)"
    }

    static func session(_ account: ServiceAccount) -> ServiceSession? {
        if let data = try? store.load(for: key(account)),
           let session = try? JSONDecoder().decode(ServiceSession.self, from: data) {
            return session
        }
        // Sessions used to be written to UserDefaults in the clear; move the
        // old one over and delete it.
        guard let legacy = UserDefaults.standard.data(forKey: key(account)),
              let session = try? JSONDecoder().decode(ServiceSession.self, from: legacy)
        else { return nil }
        save(session, for: account)
        return session
    }

    @discardableResult
    static func save(_ session: ServiceSession, for account: ServiceAccount) -> Bool {
        do {
            let data = try JSONEncoder().encode(session)
            try store.save(data, for: key(account))
            UserDefaults.standard.removeObject(forKey: key(account))
            return true
        } catch {
            // Preserve a legacy session when Keychain is temporarily unavailable.
            return false
        }
    }

    @discardableResult
    static func clear(_ account: ServiceAccount) -> Bool {
        do {
            try store.delete(for: key(account))
            UserDefaults.standard.removeObject(forKey: key(account))
            return true
        } catch {
            return false
        }
    }

    /// Deletes credentials written by older builds without touching active sessions.
    /// The caller retries on the next launch if Keychain is still locked.
    static func removeRetiredCredentials(defaults: UserDefaults = .standard) -> Bool {
        let retiredSessions = ["service.session.v1.spotify", "service.session.v1.vk"]
        for key in retiredSessions + ["settings.spotifySessionCookie", "spotify.userId",
                                      "spotify.displayName", "spotify.avatarURL", "spotify.product"] {
            defaults.removeObject(forKey: key)
        }

        var complete = true
        for key in retiredSessions {
            do { try store.delete(for: key) } catch { complete = false }
        }
        do {
            try SecureStore(service: "com.trop.spotify.canvas").delete(for: "spDc")
        } catch {
            complete = false
        }
        return complete
    }

    /// Pushes a fresh session into the source that actually uses it, so the
    /// next search does not need the user to retype anything.
    private static func apply(_ session: ServiceSession, to account: ServiceAccount) -> Bool {
        switch account {
        case .yandex:
            if let token = session.token { return YandexSource.setToken(token) }
        case .soundcloud:
            if let id = session.token { SoundCloudSource.setClientID(id) }
        default:
            break
        }
        return true
    }

    static func adopt(_ outcome: ServiceLoginOutcome, for account: ServiceAccount, accountName: String? = nil) -> Bool {
        var session = ServiceSession()
        session.token = outcome.token
        session.cookies = outcome.cookies
        session.accountName = accountName
        return save(session, for: account) && apply(session, to: account)
    }
}
