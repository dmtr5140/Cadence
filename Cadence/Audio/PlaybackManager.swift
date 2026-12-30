//
//  PlaybackManager.swift
//  Cadence
//
//  Created by 686udjie on 29/06/2026.
//

import Foundation

/// Resolves streams and hands off to PlayerController, trying the client fallback chain.
actor PlaybackManager {
    static let shared = PlaybackManager()

    private var inflightResolutions: [String: Task<PlaybackResult, Error>] = [:]

    private func resolutionKey(videoId: String, forDownload: Bool) -> String {
        forDownload ? "\(videoId):download" : videoId
    }

    private init() {}

    /// Resolve a video and start playback. Returns the result used, or throws.
    /// `NowPlaying.isLoadingTrack` stays on until mpv reports the file loaded.
    @discardableResult
    func resolveAndPlay(videoId: String) async throws -> PlaybackResult {
        await MainActor.run {
            NowPlaying.shared.isLoadingTrack = true
            PlayerController.shared.pausedWhileLoading = false
        }
        do {
            return try await resolveAndPlayUnflagged(videoId: videoId)
        } catch {
            await MainActor.run { NowPlaying.shared.isLoadingTrack = false }
            throw error
        }
    }

    private func resolveAndPlayUnflagged(videoId: String) async throws -> PlaybackResult {
        // A file the listener imported is played straight from disk: no
        // resolver, no network, no cache entry to expire.
        if let fileURL = await LocalMusicStore.shared.url(for: videoId) {
            let song = await MainActor.run { NowPlaying.shared.queueSongs.first { $0.videoId == videoId } }
            if await isStillCurrent(videoId) {
                await PlayerController.shared.play(
                    url: fileURL.absoluteString,
                    title: song?.title,
                    artist: song?.artists.map(\.name).joined(separator: ", "),
                    videoId: videoId,
                    duration: song.map { TimeInterval($0.duration) },
                    artists: song?.artists ?? [],
                    thumbnailUrl: song?.thumbnailUrl
                )
            }
            return PlaybackResult(
                streamUrl: fileURL.absoluteString,
                itag: 0,
                mimeType: "audio/mpeg",
                bitrate: 0,
                audioQuality: "local",
                videoId: videoId,
                title: song?.title,
                author: song?.artists.map(\.name).joined(separator: ", "),
                duration: song?.duration,
                expiresInSeconds: Int.max,
                clientName: "local",
                musicVideoType: nil,
                hasVideoContent: false,
                muxedStreamUrl: nil,
                loudnessDb: nil
            )
        }

        if let localPath = await DownloadManager.shared.localURL(for: videoId) {
            let song = await MainActor.run { NowPlaying.shared.queueSongs.first { $0.videoId == videoId } }
            let artists = song?.artists ?? []
            if await isStillCurrent(videoId) {
                await PlayerController.shared.play(
                    url: localPath.absoluteString,
                    title: song?.title,
                    artist: song?.artists.map(\.name).joined(separator: ", "),
                    videoId: videoId,
                    duration: song.map { TimeInterval($0.duration) },
                    artists: artists,
                    thumbnailUrl: song?.thumbnailUrl
                )
                await publishMusicVideoType(song?.musicVideoType)
            }
            return PlaybackResult(
                streamUrl: localPath.absoluteString,
                itag: 0,
                mimeType: "audio/mp4",
                bitrate: 0,
                audioQuality: "local",
                videoId: videoId,
                title: song?.title,
                author: song?.artists.map(\.name).joined(separator: ", "),
                duration: song?.duration,
                expiresInSeconds: Int.max,
                clientName: "local",
                musicVideoType: nil,
                hasVideoContent: false,
                muxedStreamUrl: nil,
                loudnessDb: nil
            )
        }

        try await requireNetworkSource(videoId)

        if let cached = await StreamCache.shared.get(videoId: videoId) {
            let queueSong = await queueSong(for: videoId)
            if await isStillCurrent(videoId) {
                await PlayerController.shared.play(
                    url: cached.streamUrl,
                    title: cached.title,
                    artist: cached.author,
                    videoId: videoId,
                    duration: cached.duration.flatMap { $0 > 0 ? TimeInterval($0) : nil },
                    artists: queueSong?.artists ?? [],
                    loudnessDb: cached.loudnessDb,
                    thumbnailUrl: queueSong?.thumbnailUrl
                )
            }
            await publishMusicVideoType(cached.musicVideoType ?? queueSong?.musicVideoType)
            return cached
        }

        // A preload of this song is already resolving: play its result instead
        // of resolving twice. If it fails, the play resolves on its own below.
        if let preload = inflightResolutions[videoId], let result = try? await preload.value {
            await playNetworkResult(result, videoId: videoId)
            return result
        }

        // Own key: a resolve-only preload of the same id must not swallow the play.
        let key = "\(videoId):play"
        if let existing = inflightResolutions[key] {
            return try await existing.value
        }

        let task = Task { [self] in
            try await resolveAndPlayFromNetwork(videoId: videoId)
        }
        inflightResolutions[key] = task
        defer { clearInflight(key: key) }
        return try await task.value
    }

    /// Runs the client fallback chain for playback. Only called once per
    /// videoId by `resolveAndPlay`, which owns the in-flight dedup entry.
    private func resolveAndPlayFromNetwork(videoId: String) async throws -> PlaybackResult {
        let result = try await resolveFromNetwork(videoId: videoId, preferredFormat: nil, forDownload: false)
        try await requireNetworkSource(videoId)
        await playNetworkResult(result, videoId: videoId)
        return result
    }

    /// A slow resolve must not replace a song the user picked after it.
    private func isStillCurrent(_ videoId: String) async -> Bool {
        let current = await MainActor.run { () -> String? in
            let np = NowPlaying.shared
            return np.queueSongs.indices.contains(np.queueIndex) ? np.queueSongs[np.queueIndex].videoId : nil
        }
        // Every play sets the queue first, so an empty one means playback was stopped.
        return current == videoId
    }

    private func playNetworkResult(_ result: PlaybackResult, videoId: String) async {
        guard await isStillCurrent(videoId) else { return }
        let queueSong = await queueSong(for: videoId)
        await PlayerController.shared.play(
            url: result.streamUrl,
            title: result.title,
            artist: result.author,
            videoId: videoId,
            duration: result.duration.flatMap { $0 > 0 ? TimeInterval($0) : nil },
            artists: queueSong?.artists ?? [],
            loudnessDb: result.loudnessDb,
            thumbnailUrl: queueSong?.thumbnailUrl
        )
        await publishMusicVideoType(result.musicVideoType ?? queueSong?.musicVideoType)
    }

    private func clearInflight(key: String) {
        inflightResolutions.removeValue(forKey: key)
    }

    /// Queue song for resolve-time metadata (artists, artwork, video type).
    /// One MainActor hop instead of one per field, so the snapshot is
    /// consistent even if the queue changes mid-resolve.
    private func queueSong(for videoId: String) async -> SongItem? {
        await MainActor.run {
            NowPlaying.shared.queueSongs.first { $0.videoId == videoId }
        }
    }

    private func publishMusicVideoType(_ type: String?) async {
        await MainActor.run { NowPlaying.shared.musicVideoType = type }
    }

    /// Stable per-launch session id for PoToken minting.
    static let sessionId: String = UUID().uuidString
    /// Resolve a video without playing. Useful for previews / testing.
    func resolve(videoId: String, preferredFormat: Format? = nil, forDownload: Bool = false) async throws -> PlaybackResult {
        try await requireNetworkSource(videoId)
        if !forDownload, let cached = await StreamCache.shared.get(videoId: videoId) {
            return cached
        }

        let key = resolutionKey(videoId: videoId, forDownload: forDownload)
        if let existing = inflightResolutions[key] {
            return try await existing.value
        }

        let task = Task { [self] in
            try await resolveFromNetwork(videoId: videoId, preferredFormat: preferredFormat, forDownload: forDownload)
        }
        inflightResolutions[key] = task
        defer { clearInflight(key: key) }
        return try await task.value
    }

    private func requireNetworkSource(_ key: String) async throws {
        guard await SourceRegistry.shared.permitsNetworkPlayback(key) else {
            if let native = SourceTrack.nativeID(for: key) { throw SourceError.disabled(native.source) }
            if !key.contains(":") { throw SourceError.disabled(.youtube) }
            throw SourceError.unknownTrack(key)
        }
    }

    private func resolveFromNetwork(videoId: String, preferredFormat: Format?, forDownload: Bool) async throws -> PlaybackResult {
        try await requireNetworkSource(videoId)
        if let native = SourceTrack.nativeID(for: videoId) {
            guard !forDownload else { throw SourceError.unknownTrack(videoId) }
            if await NativeStreamTable.shared.canHandle(videoId) {
                return try await NativeStreamTable.shared.stream(for: videoId).playbackResult(key: videoId)
            }
            guard let service = await SourceRegistry.shared.provider(native.source) else { throw SourceError.unknownTrack(videoId) }
            let song = await queueSong(for: videoId)
            let track = SourceTrack(source: native.source, id: native.id, title: song?.title ?? "",
                                    artist: song?.artists.map(\.name).joined(separator: ", ") ?? "",
                                    album: song?.album, duration: song?.duration ?? 0,
                                    artwork: song?.thumbnailUrl, isExplicit: song?.isExplicit ?? false)
            return try await service.stream(for: track).playbackResult(key: videoId)
        }

        var request = forDownload ? StreamResolveRequest.download(videoId: videoId) : .playback(videoId: videoId)
        request.options.preferredFormat = preferredFormat
        request.options.audioQuality = SettingsStore.shared.audioQuality
        request.options.downloadQuality = SettingsStore.shared.downloadQuality
        do {
            let result = try await StreamFallback.resolveFirstValid(
                request,
                using: InnerTubeClient.cadenceShared,
                providers: .cadenceLive
            )
            if !forDownload {
                await MainActor.run { Substitutions.shared.clear(videoId) }
            }
            return result
        } catch {
            // YouTube refused this track: region, age gate, deleted video. Before
            // giving up, look for the same song on a service that streams on its
            // own. The badge in the UI says when that happened.
            guard !forDownload, !Task.isCancelled,
                  let song = await queueSong(for: videoId), song.isAvailable,
                  let match = await SourceFallback.find(
                      title: song.title,
                      artist: song.artists.map(\.name).joined(separator: ", "),
                      duration: TimeInterval(song.duration)
                  ), await SourceRegistry.shared.searchSourceIDs.contains(match.source)
            else { throw error }
            await MainActor.run { Substitutions.shared.note(match.source, for: videoId) }
            return match.stream.playbackResult(key: match.key)
        }
    }
}
