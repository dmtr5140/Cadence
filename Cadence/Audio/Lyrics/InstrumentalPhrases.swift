//
// InstrumentalPhrases.swift
//  Cadence
//
// What the player says instead of a lyric line while the track has no words.
//
// The strings are catalogue keys: the English text is the key, the translations
// live in Localizable.xcstrings. The phrase is picked from a stable hash of the
// track and the index of the break, so it stays put for the whole interlude and
// differs from track to track rather than flickering every second.
//

import Foundation

enum InstrumentalPhrases {

    /// Ordered so that neighbouring entries feel different: a question, then a
    /// statement, then a nudge.
    static let keys: [String] = [
        "♫ Feel that?",
        "♫ Let the track breathe",
        "♫ Instrumental",
        "♫ Building up…",
        "♫ It's about to get loud",
        "♫ Ready?",
        "♫ Louder — words are coming",
        "♫ Just the beat for now",
        "♫ No words needed",
        "♫ Close your eyes",
        "♫ Let it ride",
        "♫ Breathe in",
        "♫ Feel the bass",
        "♫ Instruments only",
        "♫ Hold on…",
        "♫ The best part",
        "♫ Take it in",
        "♫ Wait for it",
        "♫ Almost there",
        "♫ Let the music speak",
    ]

    /// A phrase for this break. Deterministic for a given track and break, so a
    /// redraw or a pause/resume never swaps the words mid-interlude.
    static func phrase(trackId: String, breakIndex: Int) -> String {
        guard !keys.isEmpty else { return "" }
        let seed = stableHash(trackId) &+ breakIndex &* 7
        return keys[abs(seed) % keys.count]
    }

    /// `hashValue` is seeded per launch, so the phrase would change after a
    /// restart. This one does not.
    private static func stableHash(_ text: String) -> Int {
        var hash = 5381
        for scalar in text.unicodeScalars {
            hash = (hash &* 33) &+ Int(scalar.value)
        }
        return hash
    }
}
