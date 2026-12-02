//
//  CanvasClipCache.swift
//  Trop
//
//  Clips kept on disk, so a track that already played once opens on its first
//  frame instead of resolving the stream and buffering again. Off when the
//  listener set the cache limit to zero in Settings → Appearance → Cache.
//

import Foundation

enum CanvasClipCache {
    /// Clips live next to the rest of the app's caches.
    private static var directory: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let url = base.appendingPathComponent("CanvasClips", isDirectory: true)
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        return url
    }

    /// True when the listener wants caching at all.
    static var isEnabled: Bool {
        SettingsStore.shared.cacheLimitMB > 0
    }

    private static func fileURL(for key: String) -> URL {
        // The key is a video id, so it is already a safe file name.
        directory.appendingPathComponent(key).appendingPathExtension("mp4")
    }

    /// A clip already on disk, when it is complete and non-empty.
    static func existing(for key: String) -> URL? {
        guard isEnabled, !key.isEmpty else { return nil }
        let url = fileURL(for: key)
        guard let size = try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int,
              size > 64 * 1024 else { return nil }
        return url
    }

    /// Downloads the clip in the background. The stream keeps playing from the
    /// network meanwhile, so the next visit is the one that is instant.
    static func warm(key: String, url: URL) {
        guard isEnabled, !key.isEmpty else { return }
        // HLS playlists are dozens of segments: a single file cannot hold them.
        guard url.pathExtension.lowercased() != "m3u8" else { return }
        guard existing(for: key) == nil else { return }
        lock.lock()
        let alreadyRunning = !inFlight.insert(key).inserted
        lock.unlock()
        guard !alreadyRunning else { return }

        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        URLSession.shared.downloadTask(with: request) { temp, response, _ in
            lock.lock()
            inFlight.remove(key)
            lock.unlock()
            guard let temp else { return }
            if let expected = (response as? HTTPURLResponse)?.expectedContentLength,
               expected > 160 * 1024 * 1024 {
                try? FileManager.default.removeItem(at: temp)
                return
            }
            let target = fileURL(for: key)
            try? FileManager.default.removeItem(at: target)
            try? FileManager.default.moveItem(at: temp, to: target)
        }.resume()
    }

    /// One download per clip, however many times the stage is rebuilt.
    private static let lock = NSLock()
    private nonisolated(unsafe) static var inFlight = Set<String>()
}
