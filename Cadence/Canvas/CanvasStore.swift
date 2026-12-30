//
//  CanvasStore.swift
//  Cadence
//
//  Clips the listener picked by hand, per track. Two kinds: a URL found in the
//  catalogue (or pasted) and a video imported from Photos and copied into the
//  app's Documents. A manual pick takes priority over automatic artwork.
//

import Foundation

enum CanvasStore {
    /// A moment of a music video: the clip id plus the window to loop.
    struct YouTubePick: Codable, Equatable {
        var clipId: String
        var start: Double
        var length: Double
    }

    /// One track's choice. `localFile` is a file name inside `directory`.
    struct Pick: Codable {
        var remote: URL?
        var localFile: String?
        var youTube: YouTubePick?
        /// The moment chosen for the listener when the catalogue had no clip:
        /// the middle of the track's own music video. A hand pick overrides it,
        /// and the menu still offers another video or another moment.
        var autoYouTube: YouTubePick?
    }

    private static let defaultsKey = "canvas.picks.v2"

    // MARK: - Lookup

    /// The clip to play for a track: the imported file when it still exists,
    /// otherwise the picked URL, otherwise nothing (the automatic sources run).
    static func url(for videoId: String) -> URL? {
        guard !videoId.isEmpty, let pick = picks()[videoId] else { return nil }
        if let file = pick.localFile {
            let url = directory.appendingPathComponent(file)
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        return pick.remote
    }

    static func hasPick(for videoId: String) -> Bool {
        url(for: videoId) != nil || youTubePick(for: videoId) != nil
    }

    /// The YouTube moment picked for a track, if any. The link is not stored:
    /// it expires after a few hours, so `CanvasYouTube` resolves it on playback.
    static func youTubePick(for videoId: String) -> YouTubePick? {
        guard !videoId.isEmpty else { return nil }
        return picks()[videoId]?.youTube
    }

    /// The stand-in moment, when the catalogue had no clip for the track.
    static func autoYouTubePick(for videoId: String) -> YouTubePick? {
        guard !videoId.isEmpty else { return nil }
        return picks()[videoId]?.autoYouTube
    }

    /// Drops the automatic moment: the track turned out to be an
    /// auto-generated art track, so there is no video to play.
    static func clearAutoYouTube(for videoId: String) {
        guard !videoId.isEmpty else { return }
        var map = picks()
        guard var entry = map[videoId], entry.autoYouTube != nil else { return }
        entry.autoYouTube = nil
        if entry.remote == nil, entry.localFile == nil, entry.youTube == nil {
            map.removeValue(forKey: videoId)
        } else {
            map[videoId] = entry
        }
        save(map)
    }

    static func setAutoYouTube(_ pick: YouTubePick, for videoId: String) {
        guard !videoId.isEmpty else { return }
        var map = picks()
        var entry = map[videoId] ?? Pick()
        entry.autoYouTube = pick
        map[videoId] = entry
        save(map)
    }

    static func setYouTube(_ pick: YouTubePick, for videoId: String) {
        guard !videoId.isEmpty else { return }
        var map = picks()
        var entry = map[videoId] ?? Pick()
        if let old = entry.localFile {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(old))
        }
        entry.localFile = nil
        entry.remote = nil
        entry.youTube = pick
        map[videoId] = entry
        save(map)
    }

    // MARK: - Writing

    static func setRemote(_ url: URL, for videoId: String) {
        guard !videoId.isEmpty else { return }
        var map = picks()
        var pick = map[videoId] ?? Pick()
        if let old = pick.localFile { try? FileManager.default.removeItem(at: directory.appendingPathComponent(old)) }
        pick.localFile = nil
        pick.youTube = nil
        pick.remote = url
        map[videoId] = pick
        save(map)
    }

    /// Copies the video into Documents so the pick survives the temp file the
    /// picker hands over, and so a deleted Photos original cannot break it.
    @discardableResult
    static func importVideo(from source: URL, for videoId: String) throws -> URL {
        var map = picks()
        var pick = map[videoId] ?? Pick()
        let old = pick.localFile
        let file = "\(UUID().uuidString).mov"
        let destination = directory.appendingPathComponent(file)
        do {
            try FileManager.default.copyItem(at: source, to: destination)
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }

        pick.localFile = file
        pick.remote = nil
        pick.youTube = nil
        map[videoId] = pick
        save(map)
        if let old { try? FileManager.default.removeItem(at: directory.appendingPathComponent(old)) }
        return destination
    }

    static func clear(for videoId: String) {
        var map = picks()
        if let pick = map.removeValue(forKey: videoId), let file = pick.localFile {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(file))
        }
        save(map)
    }

    // MARK: - Storage

    private static var directory: URL {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let url = base.appendingPathComponent("Canvases", isDirectory: true)
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        return url
    }

    private static func picks() -> [String: Pick] {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let map = try? JSONDecoder().decode([String: Pick].self, from: data) else { return [:] }
        return map
    }

    private static func save(_ map: [String: Pick]) {
        guard let data = try? JSONEncoder().encode(map) else { return }
        UserDefaults.standard.set(data, forKey: defaultsKey)
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .canvasStoreDidChange, object: nil)
        }
    }
}

extension Notification.Name {
    static let canvasStoreDidChange = Notification.Name("canvasStoreDidChange")
}
