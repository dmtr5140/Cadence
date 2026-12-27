//
//  ClassicLyricsAndCanvas.swift
//  CadenceClassic
//

import AVFoundation
import Foundation
import SwiftUI
import WebKit

struct ClassicLocalPlaylist: Identifiable, Codable, Hashable {
    let id: UUID
    var name: String
    var songs: [ClassicSong]

    init(id: UUID = UUID(), name: String, songs: [ClassicSong] = []) {
        self.id = id
        self.name = name
        self.songs = songs
    }
}

@MainActor
final class ClassicLibraryStore: ObservableObject {
    static let shared = ClassicLibraryStore()

    @Published private(set) var likedSongs: [ClassicSong] = []
    @Published private(set) var playlists: [ClassicLocalPlaylist] = []
    @Published private(set) var history: [ClassicSong] = []
    @Published private(set) var downloadedSongs: [ClassicSong] = []
    @Published private(set) var activeDownloads: Set<String> = []

    private let baseDir: URL
    private let downloadsDir: URL
    private let stateURL: URL

    private struct PersistedState: Codable {
        var likedSongs: [ClassicSong]
        var playlists: [ClassicLocalPlaylist]
        var history: [ClassicSong]
        var downloadedSongs: [ClassicSong]
    }

    private init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        baseDir = support.appendingPathComponent("ClassicLibrary", isDirectory: true)
        downloadsDir = baseDir.appendingPathComponent("Downloads", isDirectory: true)
        stateURL = baseDir.appendingPathComponent("library.json")
        try? FileManager.default.createDirectory(at: downloadsDir, withIntermediateDirectories: true)
        load()
    }

    func localURL(for videoId: String) -> URL? {
        for ext in ["m4a", "webm", "mp4", "mp3", "aac"] {
            let url = downloadsDir.appendingPathComponent("\(videoId).\(ext)")
            if FileManager.default.fileExists(atPath: url.path) {
                return url
            }
        }
        return nil
    }

    func isDownloaded(_ videoId: String) -> Bool {
        localURL(for: videoId) != nil
    }

    func isLiked(_ song: ClassicSong) -> Bool {
        likedSongs.contains(where: { $0.videoId == song.videoId })
    }

    func toggleLike(_ song: ClassicSong) {
        if let idx = likedSongs.firstIndex(where: { $0.videoId == song.videoId }) {
            likedSongs.remove(at: idx)
        } else {
            likedSongs.insert(song, at: 0)
        }
        save()
    }

    func recordPlay(_ song: ClassicSong) {
        history.removeAll(where: { $0.videoId == song.videoId })
        history.insert(song, at: 0)
        if history.count > 80 {
            history = Array(history.prefix(80))
        }
        save()
    }

    func createPlaylist(name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        playlists.insert(ClassicLocalPlaylist(name: trimmed), at: 0)
        save()
    }

    func add(_ song: ClassicSong, to playlistId: UUID) {
        guard let idx = playlists.firstIndex(where: { $0.id == playlistId }) else { return }
        if !playlists[idx].songs.contains(where: { $0.videoId == song.videoId }) {
            playlists[idx].songs.append(song)
            save()
        }
    }

    func removeSong(videoId: String, from playlistId: UUID) {
        guard let idx = playlists.firstIndex(where: { $0.id == playlistId }) else { return }
        playlists[idx].songs.removeAll(where: { $0.videoId == videoId })
        save()
    }

    func deletePlaylist(_ id: UUID) {
        playlists.removeAll(where: { $0.id == id })
        save()
    }

    func download(_ song: ClassicSong) {
        guard !isDownloaded(song.videoId), !activeDownloads.contains(song.videoId) else { return }
        activeDownloads.insert(song.videoId)
        let quality = ClassicSettings.shared.audioQuality
        Task {
            defer {
                Task { @MainActor in
                    self.activeDownloads.remove(song.videoId)
                }
            }
            guard let resolved = try? await ClassicYouTubeService.shared.resolveStream(
                videoId: song.videoId,
                quality: quality,
                forDownload: true
            ),
            let streamURL = URL(string: resolved.streamUrl) else { return }
            let ext = fileExtension(for: resolved.mimeType)
            let dest = downloadsDir.appendingPathComponent("\(song.videoId).\(ext)")
            var req = URLRequest(url: streamURL)
            req.timeoutInterval = 45
            if let (tempURL, response) = try? await URLSession.shared.download(for: req),
               (response as? HTTPURLResponse)?.statusCode ?? 500 < 400 {
                try? FileManager.default.removeItem(at: dest)
                try? FileManager.default.moveItem(at: tempURL, to: dest)
                await MainActor.run {
                    self.downloadedSongs.removeAll(where: { $0.videoId == song.videoId })
                    self.downloadedSongs.insert(song, at: 0)
                    self.save()
                }
            }
        }
    }

    func deleteDownload(_ videoId: String) {
        for ext in ["m4a", "webm", "mp4", "mp3", "aac"] {
            let url = downloadsDir.appendingPathComponent("\(videoId).\(ext)")
            try? FileManager.default.removeItem(at: url)
        }
        downloadedSongs.removeAll(where: { $0.videoId == videoId })
        save()
    }

    func clearAllDownloads() {
        let files = (try? FileManager.default.contentsOfDirectory(at: downloadsDir, includingPropertiesForKeys: nil)) ?? []
        for file in files {
            try? FileManager.default.removeItem(at: file)
        }
        downloadedSongs.removeAll()
        save()
    }

    func downloadedSizeText() -> String {
        let files = (try? FileManager.default.contentsOfDirectory(at: downloadsDir, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        let total = files.reduce(Int64(0)) { acc, url in
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return acc + Int64(size)
        }
        return ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
    }

    private func fileExtension(for mimeType: String) -> String {
        if mimeType.contains("webm") { return "webm" }
        if mimeType.contains("mp4") || mimeType.contains("aac") { return "m4a" }
        if mimeType.contains("mpeg") { return "mp3" }
        return "m4a"
    }

    private func load() {
        guard let data = try? Data(contentsOf: stateURL),
              let state = try? JSONDecoder().decode(PersistedState.self, from: data) else { return }
        likedSongs = state.likedSongs
        playlists = state.playlists
        history = state.history
        downloadedSongs = state.downloadedSongs.filter { isDownloaded($0.videoId) }
    }

    private func save() {
        let state = PersistedState(
            likedSongs: likedSongs,
            playlists: playlists,
            history: history,
            downloadedSongs: downloadedSongs
        )
        if let data = try? JSONEncoder().encode(state) {
            try? data.write(to: stateURL, options: .atomic)
        }
    }
}

struct ClassicLyricsResult {
    let lines: [ClassicLyricLine]
    let isSynced: Bool
    let isWordSynced: Bool
    let source: String
}

actor ClassicLyricsService {
    static let shared = ClassicLyricsService()

    private var cache: [String: ClassicLyricsResult] = [:]

    func fetchLyrics(for song: ClassicSong) async -> ClassicLyricsResult? {
        if let cached = cache[song.videoId] { return cached }

        if let better = await fetchBetterLyrics(song: song) {
            cache[song.videoId] = better
            return better
        }
        if let lrc = await fetchLRCLIB(song: song) {
            cache[song.videoId] = lrc
            return lrc
        }
        return nil
    }

    func translate(
        lines: [ClassicLyricLine],
        targetLanguage: String,
        engine: ClassicTranslationEngine,
        apiKey: String,
        model: String,
        baseURL: String
    ) async throws -> [String] {
        let nonEmpty = lines.map(\.text)
        guard !nonEmpty.isEmpty else { return [] }
        let numbered = nonEmpty.enumerated().map { "[\($0.offset)] \($0.element)" }.joined(separator: "\n")
        let prompt = """
        Translate every lyric line into \(targetLanguage).
        Keep exact line count (\(nonEmpty.count)). Output JSON array of strings only, one per input line, in order.
        \(numbered)
        """

        let rawText: String
        switch engine {
        case .google:
            rawText = try await callGemini(prompt: prompt, apiKey: apiKey, model: model)
        case .anthropic:
            rawText = try await callAnthropic(prompt: prompt, apiKey: apiKey, model: model)
        case .openAI, .openRouter, .custom:
            let root = baseURL.isEmpty ? engine.defaultBaseURL : baseURL
            rawText = try await callOpenAICompatible(prompt: prompt, apiKey: apiKey, model: model, baseURL: root)
        }
        return parseTranslatedArray(rawText, expectedCount: nonEmpty.count)
    }

    private func fetchBetterLyrics(song: ClassicSong) async -> ClassicLyricsResult? {
        var components = URLComponents(string: "https://api.betterlyrics.org/getLyrics")!
        var items = [
            URLQueryItem(name: "s", value: song.title),
            URLQueryItem(name: "a", value: song.artist)
        ]
        if let album = song.album, !album.isEmpty {
            items.append(URLQueryItem(name: "al", value: album))
        }
        if song.duration > 0 {
            items.append(URLQueryItem(name: "d", value: String(song.duration)))
        }
        items.append(URLQueryItem(name: "v", value: song.videoId))
        components.queryItems = items
        guard let url = components.url else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 10
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let ttml = json["ttml"] as? String, !ttml.isEmpty else {
            return nil
        }
        let lines = ClassicTTMLParser.parse(ttml)
        guard !lines.isEmpty else { return nil }
        let hasWords = lines.contains { ($0.words?.isEmpty == false) }
        return ClassicLyricsResult(lines: lines, isSynced: true, isWordSynced: hasWords, source: "Better Lyrics")
    }

    private func fetchLRCLIB(song: ClassicSong) async -> ClassicLyricsResult? {
        var components = URLComponents(string: "https://lrclib.net/api/get")!
        var items = [
            URLQueryItem(name: "track_name", value: song.title),
            URLQueryItem(name: "artist_name", value: song.artist),
            URLQueryItem(name: "album_name", value: song.album ?? "")
        ]
        if song.duration > 0 {
            items.append(URLQueryItem(name: "duration", value: String(song.duration)))
        }
        components.queryItems = items
        guard let url = components.url else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 10
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        if let instrumental = json["instrumental"] as? Bool, instrumental {
            return ClassicLyricsResult(
                lines: [ClassicLyricLine(text: "Instrumental", startTime: nil)],
                isSynced: false,
                isWordSynced: false,
                source: "LRCLIB"
            )
        }
        if let synced = json["syncedLyrics"] as? String, !synced.isEmpty {
            let lines = parseLRC(synced)
            if !lines.isEmpty {
                return ClassicLyricsResult(lines: lines, isSynced: true, isWordSynced: false, source: "LRCLIB")
            }
        }
        if let plain = json["plainLyrics"] as? String, !plain.isEmpty {
            let lines = plain
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
                .map { ClassicLyricLine(text: $0, startTime: nil) }
            if !lines.isEmpty {
                return ClassicLyricsResult(lines: lines, isSynced: false, isWordSynced: false, source: "LRCLIB")
            }
        }
        return nil
    }

    private func parseLRC(_ text: String) -> [ClassicLyricLine] {
        var result: [ClassicLyricLine] = []
        for rawLine in text.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("["), let close = trimmed.firstIndex(of: "]") else { continue }
            let stamp = String(trimmed[trimmed.index(after: trimmed.startIndex)..<close])
            guard let seconds = ClassicTTMLParser.seconds(stamp) else { continue }
            let lyric = String(trimmed[trimmed.index(after: close)...]).trimmingCharacters(in: .whitespaces)
            result.append(ClassicLyricLine(text: lyric.isEmpty ? "..." : lyric, startTime: seconds))
        }
        return result.sorted { ($0.startTime ?? 0) < ($1.startTime ?? 0) }
    }

    private func callOpenAICompatible(prompt: String, apiKey: String, model: String, baseURL: String) async throws -> String {
        let cleanBase = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(cleanBase)/chat/completions") else { throw URLError(.badURL) }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 30
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !apiKey.isEmpty {
            req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        let body: [String: Any] = [
            "model": model,
            "messages": [["role": "user", "content": prompt]]
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, _) = try await URLSession.shared.data(for: req)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw URLError(.cannotParseResponse)
        }
        return content
    }

    private func callGemini(prompt: String, apiKey: String, model: String) async throws -> String {
        let cleanModel = model.isEmpty ? "gemini-2.5-flash" : model
        let encodedKey = apiKey.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? apiKey
        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(cleanModel):generateContent?key=\(encodedKey)") else {
            throw URLError(.badURL)
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 30
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "contents": [["parts": [["text": prompt]]]]
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, _) = try await URLSession.shared.data(for: req)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let candidates = json["candidates"] as? [[String: Any]],
              let content = candidates.first?["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]],
              let text = parts.first?["text"] as? String else {
            throw URLError(.cannotParseResponse)
        }
        return text
    }

    private func callAnthropic(prompt: String, apiKey: String, model: String) async throws -> String {
        guard let url = URL(string: "https://api.anthropic.com/v1/messages") else { throw URLError(.badURL) }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 30
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        let body: [String: Any] = [
            "model": model.isEmpty ? "claude-sonnet-4-20250514" : model,
            "max_tokens": 2048,
            "messages": [["role": "user", "content": prompt]]
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, _) = try await URLSession.shared.data(for: req)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let content = json["content"] as? [[String: Any]],
              let text = content.first?["text"] as? String else {
            throw URLError(.cannotParseResponse)
        }
        return text
    }

    private func parseTranslatedArray(_ raw: String, expectedCount: Int) -> [String] {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let start = cleaned.firstIndex(of: "["), let end = cleaned.lastIndex(of: "]") {
            cleaned = String(cleaned[start...end])
        }
        if let data = cleaned.data(using: .utf8),
           let decoded = try? JSONDecoder().decode([String].self, from: data),
           !decoded.isEmpty {
            return decoded
        }
        let fallback = raw.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return Array(fallback.prefix(expectedCount))
    }
}

private enum ClassicTTMLParser {
    static func parse(_ xml: String) -> [ClassicLyricLine] {
        guard let data = xml.data(using: .utf8), !data.isEmpty else { return [] }
        let reader = Reader()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        parser.shouldProcessNamespaces = true
        _ = parser.parse()
        return reader.result()
    }

    static func seconds(_ raw: String?) -> TimeInterval? {
        guard var text = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        if text.hasSuffix("s") { text.removeLast() }
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        guard !parts.isEmpty, parts.count <= 3 else { return nil }
        var total: TimeInterval = 0
        for part in parts {
            guard let num = Double(part.replacingOccurrences(of: ",", with: ".")), num.isFinite else { return nil }
            total = total * 60 + num
        }
        return total >= 0 ? total : nil
    }

    private final class Reader: NSObject, XMLParserDelegate {
        private struct Entry {
            var begin: TimeInterval?
            var agent: String?
            var isBackground = false
            var isTranslation = false
            var words: [ClassicLyricWord] = []
            var loose = ""
        }

        private var finished: [Entry] = []
        private var current: Entry?
        private var wordIndices: [Int?] = []
        private var translationDepth = 0
        private var backgroundDepth = 0

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
            switch elementName {
            case "p":
                flush()
                var entry = Entry()
                entry.begin = ClassicTTMLParser.seconds(attributeDict["begin"])
                entry.agent = attributeDict["agent"] ?? attributeDict["ttm:agent"]
                let role = attributeDict["role"] ?? attributeDict["ttm:role"] ?? ""
                entry.isTranslation = translationDepth > 0 || role.contains("translation")
                current = entry
            case "span":
                let role = attributeDict["role"] ?? attributeDict["ttm:role"] ?? ""
                if role == "x-bg" {
                    backgroundDepth += 1
                    wordIndices.append(nil)
                } else if role.contains("x-translation") {
                    translationDepth += 1
                    wordIndices.append(nil)
                } else if var entry = current,
                          let begin = ClassicTTMLParser.seconds(attributeDict["begin"]),
                          let end = ClassicTTMLParser.seconds(attributeDict["end"]) {
                    entry.words.append(ClassicLyricWord(text: "", startTime: begin, endTime: max(begin, end)))
                    let idx = entry.words.count - 1
                    current = entry
                    wordIndices.append(idx)
                } else {
                    wordIndices.append(nil)
                }
            default:
                break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            guard var entry = current, translationDepth == 0 else { return }
            if let last = wordIndices.last, let idx = last, idx < entry.words.count {
                let w = entry.words[idx]
                entry.words[idx] = ClassicLyricWord(text: w.text + string, startTime: w.startTime, endTime: w.endTime)
            } else {
                entry.loose += string
            }
            if backgroundDepth > 0 { entry.isBackground = true }
            current = entry
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            switch elementName {
            case "p":
                flush()
            case "span":
                _ = wordIndices.popLast()
                if backgroundDepth > 0 { backgroundDepth -= 1 }
                if translationDepth > 0 { translationDepth -= 1 }
            default:
                break
            }
        }

        func result() -> [ClassicLyricLine] {
            flush()
            return finished.compactMap { entry in
                guard !entry.isTranslation else { return nil }
                let text = entry.words.isEmpty
                    ? entry.loose.trimmingCharacters(in: .whitespacesAndNewlines)
                    : entry.words.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { return nil }
                return ClassicLyricLine(
                    text: text,
                    startTime: entry.begin,
                    words: entry.words.isEmpty ? nil : entry.words,
                    isBackground: entry.isBackground,
                    agent: entry.agent
                )
            }
        }

        private func flush() {
            if let entry = current {
                finished.append(entry)
                current = nil
                wordIndices.removeAll()
                backgroundDepth = 0
            }
        }
    }
}

struct ClassicCanvasState {
    let url: URL
    let startSeconds: Double
    let durationSeconds: Double
}

@MainActor
final class ClassicCanvasStore: ObservableObject {
    static let shared = ClassicCanvasStore()

    @Published private(set) var picks: [String: ClassicYouTubePick] = [:]
    @Published private(set) var disabledSongs: Set<String> = []

    private let baseDir: URL
    private let cacheDir: URL
    private let picksURL: URL
    private let disabledURL: URL

    private init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        baseDir = support.appendingPathComponent("ClassicCanvas", isDirectory: true)
        cacheDir = caches.appendingPathComponent("ClassicCanvasCache", isDirectory: true)
        picksURL = baseDir.appendingPathComponent("picks.json")
        disabledURL = baseDir.appendingPathComponent("disabled.json")
        try? FileManager.default.createDirectory(at: baseDir, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        load()
    }

    func pick(for videoId: String) -> ClassicYouTubePick? {
        picks[videoId]
    }

    func isDisabled(for videoId: String) -> Bool {
        disabledSongs.contains(videoId)
    }

    func setPick(_ pick: ClassicYouTubePick?, for videoId: String) {
        if let pick {
            picks[videoId] = pick
            disabledSongs.remove(videoId)
        } else {
            picks.removeValue(forKey: videoId)
        }
        save()
    }

    func setDisabled(_ disabled: Bool, for videoId: String) {
        if disabled {
            disabledSongs.insert(videoId)
        } else {
            disabledSongs.remove(videoId)
        }
        save()
    }

    func cachedFile(for key: String) -> URL {
        cacheDir.appendingPathComponent("\(key).mp4")
    }

    func hasCachedFile(for key: String) -> Bool {
        let url = cachedFile(for: key)
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return size > 1024
    }

    func clearCache() {
        let files = (try? FileManager.default.contentsOfDirectory(at: cacheDir, includingPropertiesForKeys: nil)) ?? []
        for file in files {
            try? FileManager.default.removeItem(at: file)
        }
    }

    func cacheSizeText() -> String {
        let files = (try? FileManager.default.contentsOfDirectory(at: cacheDir, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        let total = files.reduce(Int64(0)) { acc, url in
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return acc + Int64(size)
        }
        return ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
    }

    private func load() {
        if let data = try? Data(contentsOf: picksURL),
           let decoded = try? JSONDecoder().decode([String: ClassicYouTubePick].self, from: data) {
            picks = decoded
        }
        if let data = try? Data(contentsOf: disabledURL),
           let decoded = try? JSONDecoder().decode(Set<String>.self, from: data) {
            disabledSongs = decoded
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(picks) {
            try? data.write(to: picksURL, options: .atomic)
        }
        if let data = try? JSONEncoder().encode(disabledSongs) {
            try? data.write(to: disabledURL, options: .atomic)
        }
    }
}

actor ClassicCanvasResolver {
    static let shared = ClassicCanvasResolver()

    private let knownHash = "575138ab27cd5c1b3e54da54d0a7cc8d85485402de26340c2145f0f6bb5e7a9f"
    private let browserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) "
        + "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"

    func resolve(for song: ClassicSong) async -> ClassicCanvasState? {
        let settings = await MainActor.run {
            (
                show: ClassicSettings.shared.showCanvas,
                auto: ClassicSettings.shared.autoCanvas,
                cookie: ClassicSettings.shared.spotifyCookie,
                pick: ClassicCanvasStore.shared.pick(for: song.videoId),
                disabled: ClassicCanvasStore.shared.isDisabled(for: song.videoId)
            )
        }
        guard settings.show, !settings.disabled else { return nil }

        if let pick = settings.pick {
            if let url = await ClassicYouTubeService.shared.resolveCanvasURL(for: pick.clipId) {
                return ClassicCanvasState(url: url, startSeconds: pick.start, durationSeconds: pick.length)
            }
        }

        if let cookie = settings.cookie,
           let spotifyURL = await resolveSpotifyCanvas(song: song, cookie: cookie) {
            return ClassicCanvasState(url: spotifyURL, startSeconds: 0, durationSeconds: 8)
        }

        guard settings.auto else { return nil }
        let clips = (try? await ClassicYouTubeService.shared.searchCanvasClips(query: "\(song.artist) \(song.title) visualizer")) ?? []
        if let best = clips.first,
           let url = await ClassicYouTubeService.shared.resolveCanvasURL(for: best.id) {
            return ClassicCanvasState(url: url, startSeconds: 15, durationSeconds: 8)
        }
        return nil
    }

    private func resolveSpotifyCanvas(song: ClassicSong, cookie: String) async -> URL? {
        let key = "sp_\(song.videoId)"
        let cacheURL = await MainActor.run { ClassicCanvasStore.shared.cachedFile(for: key) }
        if await MainActor.run(body: { ClassicCanvasStore.shared.hasCachedFile(for: key) }) {
            return cacheURL
        }

        guard let token = await ClassicSpotifyTokenHarvester().fetchToken(cookie: cookie),
              let trackURI = await searchSpotifyTrack(song: song, token: token),
              let mp4URL = await fetchCanvasMP4(trackURI: trackURI, token: token) else {
            return nil
        }

        var req = URLRequest(url: mp4URL)
        req.timeoutInterval = 15
        if let (data, resp) = try? await URLSession.shared.data(for: req),
           (resp as? HTTPURLResponse)?.statusCode == 200,
           data.count > 1024 {
            try? data.write(to: cacheURL, options: .atomic)
            return cacheURL
        }
        return mp4URL
    }

    private func searchSpotifyTrack(song: ClassicSong, token: String) async -> String? {
        var components = URLComponents(string: "https://api.spotify.com/v1/search")!
        components.queryItems = [
            URLQueryItem(name: "q", value: "\(song.title) \(song.artist)"),
            URLQueryItem(name: "type", value: "track"),
            URLQueryItem(name: "limit", value: "5")
        ]
        guard let url = components.url else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 10
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue(browserAgent, forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tracks = json["tracks"] as? [String: Any],
              let items = tracks["items"] as? [[String: Any]],
              let first = items.first,
              let uri = first["uri"] as? String else {
            return nil
        }
        return uri
    }

    private func fetchCanvasMP4(trackURI: String, token: String) async -> URL? {
        guard let endpoint = URL(string: "https://api-partner.spotify.com/pathfinder/v2/query") else { return nil }
        let body: [String: Any] = [
            "variables": ["trackUri": trackURI],
            "operationName": "canvas",
            "extensions": ["persistedQuery": ["version": 1, "sha256Hash": knownHash]]
        ]
        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"
        req.timeoutInterval = 10
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("WebPlayer", forHTTPHeaderField: "app-platform")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("https://open.spotify.com", forHTTPHeaderField: "Origin")
        req.setValue("https://open.spotify.com/", forHTTPHeaderField: "Referer")
        req.setValue(browserAgent, forHTTPHeaderField: "User-Agent")

        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let payload = json["data"] as? [String: Any],
              let union = payload["trackUnion"] as? [String: Any],
              let canvas = union["canvas"] as? [String: Any],
              let raw = canvas["url"] as? String,
              raw.contains(".mp4") else {
            return nil
        }
        return URL(string: raw)
    }
}

@MainActor
private final class ClassicSpotifyTokenHarvester: NSObject, WKScriptMessageHandler {
    private var continuation: CheckedContinuation<String?, Never>?
    private var webView: WKWebView?
    private var controller: WKUserContentController?

    func fetchToken(cookie: String) async -> String? {
        if let props = HTTPCookie(properties: [
            .name: "sp_dc",
            .value: cookie,
            .domain: ".spotify.com",
            .path: "/",
            .secure: "TRUE",
            .expires: Date().addingTimeInterval(365 * 24 * 60 * 60)
        ]) {
            await WKWebsiteDataStore.default().httpCookieStore.setCookie(props)
        }

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        let ucc = WKUserContentController()
        ucc.add(self, name: "token")
        ucc.addUserScript(WKUserScript(source: Self.hookJS, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        config.userContentController = ucc
        controller = ucc

        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 640), configuration: config)
        webView = view

        let value: String? = await withCheckedContinuation { cont in
            self.continuation = cont
            view.load(URLRequest(url: URL(string: "https://open.spotify.com/")!))
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 12_000_000_000)
                self?.finish(nil)
            }
        }
        finish(nil)
        ucc.removeScriptMessageHandler(forName: "token")
        view.stopLoading()
        webView = nil
        controller = nil
        return value
    }

    nonisolated func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "token", let val = message.body as? String, val.count > 40 else { return }
        Task { @MainActor in
            self.finish(val)
        }
    }

    private func finish(_ token: String?) {
        guard let continuation else { return }
        self.continuation = nil
        continuation.resume(returning: token)
    }

    private static let hookJS = """
    (function(){
      var send = function(v){ try{ window.webkit.messageHandlers.token.postMessage(v); }catch(e){} };
      var f = window.fetch;
      if(f){ window.fetch = function(i,init){
        try{
          var h = (init && init.headers) || (i && i.headers);
          var a = h && typeof h.get === 'function' ? h.get('authorization') : (h && (h.authorization || h.Authorization));
          if(typeof a === 'string' && a.toLowerCase().indexOf('bearer ') === 0){ send(a.slice(7)); }
        }catch(e){}
        return f.apply(this, arguments);
      };}
    })();
    """
}
