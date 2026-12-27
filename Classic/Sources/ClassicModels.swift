//
//  ClassicModels.swift
//  CadenceClassic
//

import Foundation
import SwiftUI
import SwiftyTube

struct ClassicSong: Identifiable, Codable, Hashable {
    var id: String { videoId }
    let videoId: String
    let title: String
    let artist: String
    let album: String?
    let albumId: String?
    let duration: Int
    let thumbnailURL: String?

    var effectiveThumbnailURL: URL? {
        if let thumbnailURL, let url = URL(string: thumbnailURL) { return url }
        return URL(string: ArtworkURLs.fallback(for: videoId))
    }

    var formattedDuration: String {
        guard duration > 0 else { return "" }
        let mins = duration / 60
        let secs = duration % 60
        return String(format: "%d:%02d", mins, secs)
    }
}

enum ClassicItemKind: String, Codable, Hashable {
    case song
    case album
    case playlist
    case artist
}

struct ClassicFeedItem: Identifiable, Hashable {
    let id: String
    let kind: ClassicItemKind
    let title: String
    let subtitle: String
    let thumbnailURL: String?
    let song: ClassicSong?
    let browseId: String?
}

struct ClassicFeedSection: Identifiable {
    let id = UUID()
    let title: String
    let items: [ClassicFeedItem]
}

struct ClassicCollectionDetail {
    let browseId: String
    let title: String
    let subtitle: String
    let thumbnailURL: String?
    let songs: [ClassicSong]
}

struct ClassicYouTubePick: Codable, Equatable {
    let clipId: String
    let start: Double
    let length: Double
}

struct ClassicCanvasClip: Identifiable, Hashable {
    let id: String
    let title: String
    let channel: String
    let duration: String
    let seconds: Double?
    let thumbnail: URL?
}

struct ClassicLyricWord: Codable, Hashable {
    let text: String
    let startTime: Double
    let endTime: Double
}

struct ClassicLyricLine: Identifiable, Codable, Hashable {
    let id: UUID
    let text: String
    let startTime: Double?
    let words: [ClassicLyricWord]?
    let isBackground: Bool
    let agent: String?

    init(
        id: UUID = UUID(),
        text: String,
        startTime: Double?,
        words: [ClassicLyricWord]? = nil,
        isBackground: Bool = false,
        agent: String? = nil
    ) {
        self.id = id
        self.text = text
        self.startTime = startTime
        self.words = words
        self.isBackground = isBackground
        self.agent = agent
    }
}

enum ClassicRepeatMode: String, CaseIterable, Identifiable {
    case off
    case all
    case one

    var id: String { rawValue }
    var iconName: String {
        switch self {
        case .off, .all: return "repeat"
        case .one: return "repeat.1"
        }
    }
}

enum ClassicTranslationEngine: String, CaseIterable, Identifiable {
    case openRouter
    case openAI
    case google
    case anthropic
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .openRouter: return "OpenRouter"
        case .openAI: return "OpenAI"
        case .google: return "Google Gemini"
        case .anthropic: return "Anthropic Claude"
        case .custom: return "Custom (OpenAI-compatible)"
        }
    }

    var defaultBaseURL: String {
        switch self {
        case .openAI: return "https://api.openai.com/v1"
        case .openRouter: return "https://openrouter.ai/api/v1"
        default: return ""
        }
    }

    var defaultModel: String {
        switch self {
        case .openAI: return "gpt-4.1-mini"
        case .openRouter: return "openai/gpt-4.1-mini"
        case .google: return "gemini-2.5-flash"
        case .anthropic: return "claude-sonnet-4-20250514"
        case .custom: return ""
        }
    }
}

struct ClassicEqualizerPreset: Identifiable, Hashable {
    let id: String
    let name: String
    let gains: [Double]

    static let frequencies: [Double] = [60, 120, 250, 500, 1000, 2000, 4000, 8000, 12000, 16000]
    static let all: [ClassicEqualizerPreset] = [
        ClassicEqualizerPreset(id: "flat", name: "Flat", gains: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
        ClassicEqualizerPreset(id: "bassBoost", name: "Bass Boost", gains: [7, 6, 4, 2, 1, 0, 0, 0, 0, 0]),
        ClassicEqualizerPreset(id: "vocal", name: "Vocal", gains: [-2, -1, 0, 1, 3, 4, 3, 1, 0, -2]),
        ClassicEqualizerPreset(id: "rock", name: "Rock", gains: [5, 4, 2, 0, -1, -1, 0, 2, 4, 5]),
        ClassicEqualizerPreset(id: "pop", name: "Pop", gains: [-1, 0, 1, 3, 3, 2, 1, 0, -1, -1]),
        ClassicEqualizerPreset(id: "electronic", name: "Electronic", gains: [5, 4, 3, 1, 0, 1, 2, 3, 4, 5])
    ]
}

@MainActor
final class ClassicSettings: ObservableObject {
    static let shared = ClassicSettings()

    private let defaults = UserDefaults.standard
    private let spotifyStore = SecureStore(service: "com.cadence.classic.spotify")
    private let translationKeyStore = SecureStore(service: "com.cadence.classic.translation")

    @Published var audioQuality: AudioQuality {
        didSet { defaults.set(audioQuality.rawValue, forKey: "classic.audioQuality") }
    }
    @Published var showCanvas: Bool {
        didSet { defaults.set(showCanvas, forKey: "classic.showCanvas") }
    }
    @Published var autoCanvas: Bool {
        didSet { defaults.set(autoCanvas, forKey: "classic.autoCanvas") }
    }
    @Published var lyricsKaraoke: Bool {
        didSet { defaults.set(lyricsKaraoke, forKey: "classic.lyricsKaraoke") }
    }
    @Published var playbackSpeed: Double {
        didSet { defaults.set(playbackSpeed, forKey: "classic.playbackSpeed") }
    }
    @Published var equalizerEnabled: Bool {
        didSet { defaults.set(equalizerEnabled, forKey: "classic.eqEnabled") }
    }
    @Published var equalizerPresetID: String {
        didSet { defaults.set(equalizerPresetID, forKey: "classic.eqPreset") }
    }
    @Published var equalizerGains: [Double] {
        didSet { defaults.set(equalizerGains, forKey: "classic.eqGains") }
    }
    @Published var translationEngine: ClassicTranslationEngine {
        didSet { defaults.set(translationEngine.rawValue, forKey: "classic.trEngine") }
    }
    @Published var translationTarget: String {
        didSet { defaults.set(translationTarget, forKey: "classic.trTarget") }
    }
    @Published var isSpotifyConnected: Bool = false

    private init() {
        let qRaw = defaults.string(forKey: "classic.audioQuality") ?? ""
        audioQuality = AudioQuality(rawValue: qRaw) ?? .auto
        showCanvas = defaults.object(forKey: "classic.showCanvas") as? Bool ?? true
        autoCanvas = defaults.object(forKey: "classic.autoCanvas") as? Bool ?? true
        lyricsKaraoke = defaults.object(forKey: "classic.lyricsKaraoke") as? Bool ?? true
        let spd = defaults.double(forKey: "classic.playbackSpeed")
        playbackSpeed = spd > 0 ? spd : 1
        equalizerEnabled = defaults.bool(forKey: "classic.eqEnabled")
        equalizerPresetID = defaults.string(forKey: "classic.eqPreset") ?? "flat"
        if let saved = defaults.array(forKey: "classic.eqGains") as? [Double],
           saved.count == ClassicEqualizerPreset.frequencies.count {
            equalizerGains = saved
        } else {
            equalizerGains = ClassicEqualizerPreset.all[0].gains
        }
        let engRaw = defaults.string(forKey: "classic.trEngine") ?? ""
        translationEngine = ClassicTranslationEngine(rawValue: engRaw) ?? .openRouter
        translationTarget = defaults.string(forKey: "classic.trTarget") ?? "Russian"
        isSpotifyConnected = spotifyCookie != nil
    }

    var spotifyCookie: String? {
        guard let data = try? spotifyStore.load(for: "spDc"),
              let raw = String(data: data, encoding: .utf8) else { return nil }
        return Self.cleanCookie(raw)
    }

    @discardableResult
    func setSpotifyCookie(_ raw: String) -> Bool {
        do {
            if raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                try spotifyStore.delete(for: "spDc")
                isSpotifyConnected = false
                return true
            }
            guard let clean = Self.cleanCookie(raw) else { return false }
            try spotifyStore.save(Data(clean.utf8), for: "spDc")
            isSpotifyConnected = true
            return true
        } catch {
            return false
        }
    }

    func translationKey(for engine: ClassicTranslationEngine) -> String {
        guard let data = try? translationKeyStore.load(for: engine.rawValue),
              let str = String(data: data, encoding: .utf8) else { return "" }
        return str
    }

    func setTranslationKey(_ key: String, for engine: ClassicTranslationEngine) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            try? translationKeyStore.delete(for: engine.rawValue)
        } else {
            try? translationKeyStore.save(Data(trimmed.utf8), for: engine.rawValue)
        }
    }

    func translationModel(for engine: ClassicTranslationEngine) -> String {
        let val = defaults.string(forKey: "classic.trModel.\(engine.rawValue)") ?? ""
        return val.isEmpty ? engine.defaultModel : val
    }

    func setTranslationModel(_ model: String, for engine: ClassicTranslationEngine) {
        defaults.set(model.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "classic.trModel.\(engine.rawValue)")
    }

    func translationBaseURL(for engine: ClassicTranslationEngine) -> String {
        let val = defaults.string(forKey: "classic.trBase.\(engine.rawValue)") ?? ""
        return val.isEmpty ? engine.defaultBaseURL : val
    }

    func setTranslationBaseURL(_ url: String, for engine: ClassicTranslationEngine) {
        defaults.set(url.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "classic.trBase.\(engine.rawValue)")
    }

    private static func cleanCookie(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let extracted: String
        if trimmed.contains("=") && (trimmed.contains(";") || trimmed.hasPrefix("sp_dc=")) {
            guard let part = trimmed.split(separator: ";").map({ $0.trimmingCharacters(in: .whitespaces) })
                .first(where: { $0.hasPrefix("sp_dc=") }) else { return nil }
            extracted = String(part.dropFirst("sp_dc=".count)).trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            extracted = trimmed
        }
        guard !extracted.isEmpty, !extracted.contains(";") else { return nil }
        return extracted
    }
}
