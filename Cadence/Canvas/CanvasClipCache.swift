//
//  CanvasClipCache.swift
//  Cadence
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
            defer { release(key) }
            guard let temp, (response as? HTTPURLResponse)?.statusCode == 200,
                  isClipType(response?.mimeType) else { return }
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

    /// A clip, or a server that did not name a type at all. An HTML error
    /// page is far under the size floor, so the length check already catches it.
    private static func isClipType(_ mime: String?) -> Bool {
        guard let mime else { return true }
        return mime.hasPrefix("video/") || mime == "application/octet-stream"
    }

    private static func reserve(_ key: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return inFlight.insert(key).inserted
    }

    private static func release(_ key: String) {
        lock.lock()
        defer { lock.unlock() }
        inFlight.remove(key)
    }

    /// Fetch only small complete files. HLS playback reuses the resolved URL.
    static func prefetch(key: String, url: URL) async {
        guard url.scheme == "https", url.pathExtension.lowercased() != "m3u8",
              isEnabled, existing(for: key) == nil, reserve(key) else { return }
        defer { release(key) }
        let budget = min(12, SettingsStore.shared.cacheLimitMB) * 1024 * 1024
        guard budget > 0 else { return }
        var request = URLRequest(url: url, timeoutInterval: 12)
        request.allowsCellularAccess = false
        request.allowsExpensiveNetworkAccess = false
        request.allowsConstrainedNetworkAccess = false
        request.httpMethod = "HEAD"
        do {
            let (_, head) = try await URLSession.shared.data(for: request)
            guard (head as? HTTPURLResponse)?.statusCode == 200,
                  head.expectedContentLength > 0, head.expectedContentLength <= Int64(budget) else { return }
            try Task.checkCancellation()
            request.httpMethod = "GET"
            let (temporary, response) = try await URLSession.shared.download(for: request)
            defer { try? FileManager.default.removeItem(at: temporary) }
            guard !Task.isCancelled, isEnabled, (response as? HTTPURLResponse)?.statusCode == 200,
                  let size = try temporary.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                  Int64(size) == head.expectedContentLength, size > 64 * 1024,
                  isClipType(response.mimeType) else { return }
            let target = fileURL(for: key)
            try? FileManager.default.removeItem(at: target)
            try FileManager.default.moveItem(at: temporary, to: target)
        } catch { /* Playback can resolve the clip on demand. */ }
    }

    /// One download per clip, however many times the stage is rebuilt.
    private static let lock = NSLock()
    private nonisolated(unsafe) static var inFlight = Set<String>()
}
