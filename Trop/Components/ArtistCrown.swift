//
// ArtistCrown.swift
// Cadence
//
// The crown that marks a channel as one of ours. It sits next to the artist's
// name in the player and in the header of the artist page.
//
// The list is local: YouTube knows nothing about it, so nothing on the channel
// changes anywhere else. A channel is matched by its browse id; the name is a
// fallback, because a song parsed out of the player may arrive without one.
//

import SwiftUI

/// Who wears the crown. Stored by `browseId`, with a normalised name as a
/// second key, so the same artist is still recognised from a row that lost its
/// id somewhere in the parser.
@MainActor
@Observable
final class CrownStore {
    static let shared = CrownStore()

    private(set) var ids: Set<String> = []
    private(set) var names: Set<String> = []

    private static let idsKey = "crown.artist.ids.v1"
    private static let namesKey = "crown.artist.names.v1"

    /// Channels that wear the crown from the first launch. Ids are the reliable
    /// key; the names cover the rows that arrive without one.
    private static let seededIDs: Set<String> = []
    private static let seededNames: Set<String> = []

    private init() {
        let defaults = UserDefaults.standard
        ids = Set(defaults.stringArray(forKey: Self.idsKey) ?? []).union(Self.seededIDs)
        names = Set(defaults.stringArray(forKey: Self.namesKey) ?? []).union(Self.seededNames)
        save()
    }

    func isCrowned(_ name: String?, id: String? = nil) -> Bool {
        if let id, !id.isEmpty, ids.contains(id) { return true }
        guard let name, !name.isEmpty else { return false }
        return names.contains(Self.normalise(name))
    }

    func toggle(name: String, id: String?) {
        if isCrowned(name, id: id) {
            uncrown(name: name, id: id)
        } else {
            crown(name: name, id: id)
        }
    }

    func crown(name: String, id: String?) {
        if let id, !id.isEmpty { ids.insert(id) }
        names.insert(Self.normalise(name))
        save()
    }

    func uncrown(name: String, id: String?) {
        if let id, !id.isEmpty { ids.remove(id) }
        names.remove(Self.normalise(name))
        save()
    }

    /// "Lil Peep" and "lil peep " are the same artist; "LIL PEEP" too.
    static func normalise(_ raw: String) -> String {
        raw.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                    locale: Locale(identifier: "en_US_POSIX"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func save() {
        let defaults = UserDefaults.standard
        defaults.set(Array(ids), forKey: Self.idsKey)
        defaults.set(Array(names), forKey: Self.namesKey)
    }
}

/// The crown itself: an SF Symbol in the accent colour, sized to sit beside a
/// name without pushing the line around.
struct ArtistCrown: View {
    var size: CGFloat = 11

    var body: some View {
        Image(systemName: "crown.fill")
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(Color.accentColor)
            .accessibilityLabel(Text("Featured artist"))
    }
}
