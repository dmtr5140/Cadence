//
//  LyricsTranslation.swift
//  Cadence
//
//  On-device translation for lyrics, through Apple's Translation framework:
//  no key, no network cost after the language model downloads once. The
//  result is cached per track and per target language, so reopening a song
//  shows the translation without translating it again.
//

import Foundation

enum LyricsTranslation {
    /// Translates into the phone's own language, which is what a listener
    /// wants for a foreign song.
    static var targetIdentifier: String {
        TranslationSettings.targetIdentifier
    }

    static var targetLanguage: Locale.Language {
        Locale.Language(identifier: targetIdentifier)
    }

    // MARK: - Cache

    private static var cacheDirectory: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let url = base.appendingPathComponent("LyricsTranslations", isDirectory: true)
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        return url
    }

    private static func fileURL(for videoId: String) -> URL {
        let raw = key(videoId)
        let safe = raw.replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
        return cacheDirectory.appendingPathComponent(safe).appendingPathExtension("json")
    }

    static func cached(videoId: String, lines: [LyricLine]) -> [UUID: String]? {
        guard !videoId.isEmpty else { return nil }
        let stored: [String: String]
        let url = fileURL(for: videoId)
        if let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode([String: String].self, from: data),
           !decoded.isEmpty {
            stored = decoded
        } else if let legacy = UserDefaults.standard.dictionary(forKey: key(videoId)) as? [String: String],
                  !legacy.isEmpty {
            stored = legacy
            if let data = try? JSONEncoder().encode(legacy) {
                try? data.write(to: url, options: .atomic)
                UserDefaults.standard.removeObject(forKey: key(videoId))
            }
        } else {
            return nil
        }

        var map: [UUID: String] = [:]
        for line in lines {
            if let text = stored[normalize(line.text)] { map[line.id] = text }
        }
        return map.isEmpty ? nil : map
    }

    static func save(_ map: [UUID: String], videoId: String, lines: [LyricLine]) {
        guard !videoId.isEmpty else { return }
        var stored: [String: String] = [:]
        for line in lines {
            guard let text = map[line.id] else { continue }
            stored[normalize(line.text)] = text
        }
        guard !stored.isEmpty, let data = try? JSONEncoder().encode(stored) else { return }
        try? data.write(to: fileURL(for: videoId), options: .atomic)
        UserDefaults.standard.removeObject(forKey: key(videoId))
    }

    static func clear(videoId: String) {
        try? FileManager.default.removeItem(at: fileURL(for: videoId))
        UserDefaults.standard.removeObject(forKey: key(videoId))
    }

    static func clearAll() {
        let dir = cacheDirectory
        if let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
            for file in files { try? FileManager.default.removeItem(at: file) }
        }
    }

    private static func key(_ videoId: String) -> String {
        "LyricsAI.\(TranslationSettings.engine.rawValue).\(targetIdentifier).\(videoId)"
    }

    private static func normalize(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
