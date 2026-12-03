//
// HomeGreeting.swift
// Cadence
//
// The line above the feed, where other apps put a plain "Home". Apple Music
// greets you by name; the phrasing here rotates once a day so it does not read
// like a label, and every phrase is a catalogue key with a translation.
//
// A guest has no name, so the phrase falls back to "dear listener" — still a
// greeting, never a bare "Home".
//

import Foundation

enum HomeGreeting {
    /// Twenty phrasings, `%@` standing for the name.
    static let templates: [String] = [
        "How are you, %@?",
        "Good to see you, %@",
        "What are we playing, %@?",
        "Ready when you are, %@",
        "Welcome back, %@",
        "Let's find something good, %@",
        "Still listening, %@?",
        "Hello again, %@",
        "Music time, %@?",
        "How's the day going, %@?",
        "What's the mood, %@?",
        "Pick a song, %@",
        "Your ears are waiting, %@",
        "Fresh finds, %@?",
        "Let's make some noise, %@",
        "Quiet or loud, %@?",
        "One more track, %@?",
        "Back for more, %@?",
        "Well hello, %@",
        "What are we feeling, %@?"
    ]

    /// The greeting for today. Stable within a day, so the header does not
    /// change under the reader every time the tab is opened.
    static func text(name: String?) -> String {
        let who = (name?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            ?? String(localized: "dear listener")

        let day = Calendar.current.ordinality(of: .day, in: .year, for: Date()) ?? 1
        let seed = (day * 7 + who.count * 3) % templates.count
        let template = templates[seed]
        // Looked up by key rather than through a string literal: the phrase is
        // chosen at runtime, so the catalogue is asked directly.
        let translated = Bundle.main.localizedString(forKey: template, value: template, table: nil)
        return String(format: translated, who)
    }
}
