import Foundation
import Observation

enum RecordingMatch {
    static func key(title: String, artist: String) -> String? {
        let title = normalized(title), artist = normalized(artist)
        guard !title.isEmpty, !artist.isEmpty else { return nil }
        return title + "\u{1F}" + artist
    }

    static func agrees(_ first: Int, _ second: Int) -> Bool {
        first > 0 && second > 0 && abs(first - second) <= 3
    }

    private static func normalized(_ raw: String) -> String {
        let folded = raw.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        return folded.components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }.joined(separator: " ")
    }
}

@Observable @MainActor
final class SourceAvailability {
    static let shared = SourceAvailability()
    private var tracksByRecording: [String: [SourceTrack]] = [:]

    private var checked: Set<String> = []

    /// Small, bounded lookups for the leading cards in a shelf. No request is
    /// made by an individual cell, and rapid scrolling does not restart them.
    func checkAlternates(for songs: [SongItem]) async {
        let providers = SourceRegistry.shared.activeSources.filter { $0.isConfigured }
        guard !providers.isEmpty else { return }
        if checked.count > 500 { checked.removeAll(keepingCapacity: true) }
        for song in songs.prefix(4) where song.duration > 0 && song.isAvailable {
            if Task.isCancelled { return }
            let artist = song.artists.map(\.name).joined(separator: ", ")
            guard let key = RecordingMatch.key(title: song.title, artist: artist) else { continue }
            for provider in providers {
                if Task.isCancelled { return }
                let requestID = provider.id.rawValue + ":" + key
                guard checked.insert(requestID).inserted else { continue }
                do {
                    let result = try await provider.search("\(artist) \(song.title)", limit: 6)
                    guard !Task.isCancelled else { checked.remove(requestID); return }
                    record(result)
                } catch {
                    // Retry canceled work on re-entry; leave outages alone for this session.
                    if Task.isCancelled { checked.remove(requestID); return }
                }
            }
        }
    }

    func record(_ tracks: [SourceTrack]) {
        if tracksByRecording.count > 500 { tracksByRecording.removeAll(keepingCapacity: true) }
        for track in tracks where track.duration > 0 {
            guard let key = RecordingMatch.key(title: track.title, artist: track.artist) else { continue }
            var known = tracksByRecording[key, default: []]
            guard !known.contains(where: { $0.playbackKey == track.playbackKey }) else { continue }
            known.append(track)
            tracksByRecording[key] = Array(known.suffix(16))
        }
    }

    func sources(title: String, artist: String, duration: Int, primary: SourceID) -> [SourceID] {
        guard let key = RecordingMatch.key(title: title, artist: artist) else { return [primary] }
        let matches = tracksByRecording[key, default: []].filter { RecordingMatch.agrees(duration, $0.duration) }
        return [primary] + SourceRegistry.shared.searchSourceIDs.filter { id in
            id != primary && matches.contains { $0.source == id }
        }
    }
}
