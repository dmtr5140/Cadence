//
// LocalMusicStore.swift
// Cadence
//
// Audio files the listener brought along: MP3, M4A, FLAC, WAV, OGG and the
// rest of what AVFoundation opens. They live next to the app's documents, the
// same way downloaded tracks do, so playback does not need the network.
//
// A local track is an ordinary song row whose id is `local:<uuid>`. Everything
// that lists songs, playlists included, already works with a row, so a file
// only has to become one: an id, a title, a duration.
//

import AVFoundation
import Foundation

@MainActor
final class LocalMusicStore {
    static let shared = LocalMusicStore()

    /// Prefix that marks a song row as a file on this device.
    nonisolated static let idPrefix = "local:"

    private enum ImportError: LocalizedError {
        case noAudio

        var errorDescription: String? {
            String(localized: "This file does not contain a readable audio track.")
        }
    }

    private let fileManager = FileManager.default

    private init() {}

    nonisolated static func isLocal(_ videoId: String) -> Bool {
        videoId.hasPrefix(idPrefix)
    }

    private var directory: URL {
        let url = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LocalMusic", isDirectory: true)
        if !fileManager.fileExists(atPath: url.path) {
            try? fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        }
        return url
    }

    /// The file behind a `local:` id, or nil when it was removed.
    func url(for videoId: String) -> URL? {
        guard Self.isLocal(videoId) else { return nil }
        let name = String(videoId.dropFirst(Self.idPrefix.count))
        let url = directory.appendingPathComponent(name)
        return fileManager.fileExists(atPath: url.path) ? url : nil
    }

    /// Copies a picked file in and returns the song row that points at it.
    /// Throws so the caller can show the reason instead of a silent no-op.
    func importFile(at source: URL) async throws -> SongEntity {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }

        let ext = source.pathExtension.isEmpty ? "mp3" : source.pathExtension.lowercased()
        let uuid = UUID().uuidString
        let fileName = "\(uuid).\(ext)"
        let destination = directory.appendingPathComponent(fileName)

        var keepCopy = false
        defer { if !keepCopy { try? fileManager.removeItem(at: destination) } }
        try fileManager.copyItem(at: source, to: destination)

        let asset = AVURLAsset(url: destination)
        guard let tracks = try? await asset.loadTracks(withMediaType: .audio), !tracks.isEmpty else {
            try Task.checkCancellation()
            throw ImportError.noAudio
        }
        var seconds = 0
        var title = source.deletingPathExtension().lastPathComponent
        var artist: String?

        if let duration = try? await asset.load(.duration) {
            seconds = LocalAudioDuration.seconds(CMTimeGetSeconds(duration))
        }

        // Tags first: a file named "01 - track.mp3" is rarely the real title.
        if let metadata = try? await asset.load(.commonMetadata) {
            for item in metadata {
                guard let key = item.commonKey else { continue }
                let value = try? await item.load(.stringValue)
                switch key {
                case .commonKeyTitle:
                    if let value, !value.isEmpty { title = value }
                case .commonKeyArtist:
                    if let value, !value.isEmpty { artist = value }
                default:
                    break
                }
            }
        }

        try Task.checkCancellation()
        keepCopy = true
        let now = Date()
        return SongEntity(
            id: Self.idPrefix + fileName,
            title: title,
            artistName: artist,
            albumName: nil,
            duration: max(seconds, 0),
            thumbnailUrl: nil,
            liked: false,
            totalPlayTime: 0,
            inLibrary: now,
            libraryAddToken: "",
            libraryRemoveToken: "",
            isEpisode: false,
            isUploaded: true,
            isVideo: false,
            createDate: now,
            modifyDate: now
        )
    }

    /// Rolls back a new copy if no database row could be written for it.
    func discardImport(_ song: SongEntity) {
        guard let file = url(for: song.id) else { return }
        try? fileManager.removeItem(at: file)
    }

    /// Files kept on disk. Used to clean up rows whose file is gone.
    func storedIds() -> Set<String> {
        let names = (try? fileManager.contentsOfDirectory(atPath: directory.path)) ?? []
        return Set(names.map { Self.idPrefix + $0 })
    }
}
