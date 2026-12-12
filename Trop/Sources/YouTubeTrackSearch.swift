import Foundation

enum YouTubeTrackSearch {
    static func search(_ query: String, limit: Int) async throws -> [SourceTrack] {
        let json = try await SearchService.shared.search(query: query)
        let items = SearchParser.parseSearchResults(from: json).flatMap(\.items)
        let tracks = items.compactMap { item -> SourceTrack? in
            guard case .song(let song) = item, song.isAvailable else { return nil }
            return SourceTrack(source: .youtube, id: song.videoId, title: song.title,
                               artist: song.artists.map(\.name).joined(separator: ", "), album: song.album,
                               duration: song.duration, artwork: song.thumbnailUrl, isExplicit: song.isExplicit)
        }
        var seen = Set<String>()
        return Array(tracks.filter { seen.insert($0.id).inserted }.prefix(limit))
    }
}
