//
// YandexAccountStatus.swift
//  Cadence
//
// Reading `GET /account/status`. It is kept apart from the network call so the
// shape can be exercised without a token.
//

import Foundation

enum YandexAccountStatus {
    /// The subscription lives at `result.plus.hasPlus`: `plus` is a sibling of
    /// `account`, not a field inside it. Reading it from the account, as this
    /// app did, answered `nil` for everybody and the settings screen then said
    /// "no Plus" even to subscribers.
    static func hasPlus(in result: [String: Any]) -> Bool {
        if let plus = result["plus"] as? [String: Any], (plus["hasPlus"] as? Bool) == true {
            return true
        }
        // Older and partner responses carried a plain flag in a couple of
        // places instead; any of them counts.
        if (result["plus"] as? Bool) == true { return true }
        if (result["hasPlus"] as? Bool) == true { return true }
        if let account = result["account"] as? [String: Any], (account["plus"] as? Bool) == true {
            return true
        }
        return false
    }

    /// The name to show next to the result: the display name when there is one,
    /// the login otherwise, nothing at all when the response carries neither.
    static func displayName(in result: [String: Any]) -> String? {
        let account = result["account"] as? [String: Any]
        if let name = (account?["displayName"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            return name
        }
        if let login = (account?["login"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines), !login.isEmpty {
            return login
        }
        return nil
    }
}
