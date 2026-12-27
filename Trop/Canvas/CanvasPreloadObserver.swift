//
//  CanvasPreloadObserver.swift
//  Cadence
//
//  Fetches the clip of the track that will play next, so the stage opens on
//  its first frame instead of a spinner. It is a view only because a view is
//  the cheapest place to watch the queue: the task is keyed by the next
//  track's id, so a skip cancels the download of the track it skipped.
//
//  Wi-Fi only, and only when the listener left the cache on. The toggle in
//  Appearance → Player turns it off without touching the cache itself.
//

import SwiftUI

@MainActor
struct CanvasPreloadObserver: View {
    @AppStorage("canvas.prefetch.wifi") private var enabled = true
    @Environment(SettingsStore.self) private var settings
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var network = DownloadManager.shared
    private let np = NowPlaying.shared

    /// The track after this one, when preloading it makes sense at all.
    private var candidate: SongItem? {
        guard enabled, settings.showCanvas, settings.cacheLimitMB > 0,
              scenePhase == .active, network.allowsCanvasPreload,
              np.isPlaying, !np.isRepeatOn,
              let song = np.nextSong, song.isAvailable,
              !song.videoId.isEmpty, song.videoId != np.videoId,
              !song.videoId.hasPrefix("local:") else { return nil }
        return song
    }

    var body: some View {
        let next = candidate
        // A second of grace: skipping through a list must not start a download
        // for every track the finger passes.
        Color.clear.task(id: next?.videoId, priority: .utility) {
            guard let next else { return }
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            await preload(next)
        }
    }

    @MainActor
    private func preload(_ song: SongItem) async {
        let id = song.videoId
        // A clip the listener picked by hand is already on disk.
        guard CanvasStore.url(for: id) == nil else { return }

        let key: String
        let url: URL?
        let autoPick = SettingsStore.shared.autoCanvas ? CanvasStore.autoYouTubePick(for: id) : nil
        if let pick = CanvasStore.youTubePick(for: id) ?? autoPick {
            guard SourceRegistry.shared.usesYouTube else { return }
            key = "yt-" + pick.clipId
            guard CanvasClipCache.existing(for: key) == nil else { return }
            url = await CanvasYouTube.streamURL(for: pick.clipId)
        } else {
            key = id
            guard CanvasClipCache.existing(for: key) == nil else { return }
            url = await CanvasService.shared.canvas(
                videoId: id,
                title: song.title,
                artist: song.artists.map(\.name).joined(separator: ", "),
                album: song.album
            )
        }
        // The queue may have moved on while the lookup was in flight.
        guard !Task.isCancelled, candidate?.videoId == id, let url else { return }
        await CanvasClipCache.prefetch(key: key, url: url)
    }
}
