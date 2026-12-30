//
// SourcePlayback.swift
//  Cadence
//
// One way to turn service rows into a queue. Both the service search screen
// and the Search tab's service pane use it, so a change in how streams are
// registered cannot land in one place and miss the other.
//

import Foundation

@MainActor
enum SourcePlayback {
    /// Registers every row's stream first — the queue needs the next track
    /// ready before it is asked for — then hands the whole list to the player.
    static func play(_ tracks: [SourceTrack], at index: Int) async {
        guard tracks.indices.contains(index) else { return }
        let registry = SourceRegistry.shared
        await registry.prepareNativePlayback(for: tracks)
        let songs = tracks.map(SongItem.init(source:))
        PlaybackQueue.play(songs, startIndex: index, log: Log.nowPlaying, context: "Play service track")
    }
}
