//
//  CanvasYouTube.swift
//  Trop
//
//  A clip taken from a YouTube music video: the video the listener searched
//  for, cut to a window they chose. Stream links from the player expire after
//  a few hours, so a pick stores the video id and the window, never the URL,
//  and the link is resolved again whenever the clip is played.
//

import Foundation

enum CanvasYouTube {
    /// One search hit.
    struct Clip: Identifiable, Hashable {
        let id: String
        let title: String
        let channel: String
        let duration: String
        /// Length in seconds when the service sent one.
        let seconds: Double?
        let thumbnail: URL?
    }

    // MARK: - Search

    /// Music-video search. The service answers with deeply nested JSON and
    /// changes its shape between builds: older pages wrap every hit in a
    /// `videoRenderer`, current ones in a `lockupViewModel` whose id sits in
    /// `contentId`. Both are read, and the parser walks the tree instead of
    /// naming every wrapper, so an unknown layer costs nothing.
    static func search(_ query: String, limit: Int = 24) async -> [Clip] {
        var term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if term.isEmpty {
            // The screen opens with the track's name already typed in; if the
            // field was cleared, fall back to it rather than searching nothing.
            // NowPlaying lives on the main actor; read it there instead of
            // touching the properties from this detached search.
            let current = await MainActor.run { (NowPlaying.shared.title, NowPlaying.shared.displayArtist) }
            term = [current.0, current.1]
                .filter { !$0.isEmpty }
                .joined(separator: " ")
        }
        guard term.count >= 2 else { return [] }

        guard let json = try? await InnerTubeClient.tropShared.search(
            query: term,
            params: nil,
            client: .webRemix
        ) else { return [] }

        var seen = Set<String>()
        var clips: [Clip] = []
        collect(json, clips: &clips, seen: &seen, limit: limit)
        return clips
    }

    private static func collect(_ node: Any, clips: inout [Clip], seen: inout Set<String>, limit: Int) {
        guard clips.count < limit else { return }

        if let dictionary = node as? [String: Any] {
            if let id = videoId(dictionary), !seen.contains(id) {
                seen.insert(id)
                let length = lengthText(dictionary)
                clips.append(Clip(
                    id: id,
                    title: titleText(dictionary) ?? "Untitled",
                    channel: channelText(dictionary),
                    duration: length.text,
                    seconds: length.seconds,
                    thumbnail: thumbnailURL(dictionary)
                ))
            }
            for value in dictionary.values { collect(value, clips: &clips, seen: &seen, limit: limit) }
            return
        }

        if let array = node as? [Any] {
            for value in array { collect(value, clips: &clips, seen: &seen, limit: limit) }
        }
    }

    /// The id of a playable video, in either the old or the current shape.
    private static func videoId(_ dictionary: [String: Any]) -> String? {
        if let id = dictionary["videoId"] as? String, !id.isEmpty { return id }
        // Current pages: a lockup that describes a video, not a playlist,
        // channel or album.
        if let type = dictionary["contentType"] as? String,
           !type.contains("VIDEO") { return nil }
        if let id = dictionary["contentId"] as? String, id.count == 11, !id.isEmpty { return id }
        return nil
    }

    /// Walks `metadata.lockupMetadataViewModel.title.content`, the place the
    /// current pages keep the video's name.
    private static func lockupTitle(_ dictionary: [String: Any]) -> String? {
        guard let metadata = dictionary["metadata"] as? [String: Any],
              let lockup = metadata["lockupMetadataViewModel"] as? [String: Any] else { return nil }
        if let title = lockup["title"], let value = text(title) { return value }
        if let metadataRows = lockup["metadata"] as? [String: Any],
           let parts = firstText(metadataRows) { return parts }
        return nil
    }

    // MARK: - Stream

    /// Resolved links live a few hours; the memo keeps scrolling cheap.
    private static let resolver = CanvasStreamResolver()

    static func streamURL(for videoId: String) async -> URL? {
        guard !videoId.isEmpty, !Task.isCancelled else { return nil }
        return await resolver.url(for: videoId) {
            await Self.resolveStreamURL(for: videoId)
        }
    }

    private static func resolveStreamURL(for videoId: String) async -> URL? {
        guard let stream = try? await StreamFallback.resolveVideo(
            .playback(videoId: videoId),
            using: InnerTubeClient.tropShared,
            providers: .tropLive
        ) else { return nil }

        let link: String
        switch stream {
        case .muxed(let url): link = url
        case .hls(let url): link = url
        case .split(let video, _, _): link = video
        }

        return URL(string: link)
    }

    // MARK: - JSON helpers

    private static func text(_ node: Any?) -> String? {
        if let string = node as? String { return string.isEmpty ? nil : string }
        guard let dictionary = node as? [String: Any] else { return nil }
        if let simple = dictionary["simpleText"] as? String, !simple.isEmpty { return simple }
        if let content = dictionary["content"] as? String, !content.isEmpty { return content }
        if let runs = dictionary["runs"] as? [[String: Any]] {
            let joined = runs.compactMap { $0["text"] as? String }.joined()
            return joined.isEmpty ? nil : joined
        }
        return nil
    }

    private static func titleText(_ dictionary: [String: Any]) -> String? {
        for key in ["title", "headline", "primaryText"] {
            if let value = text(dictionary[key]), !value.isEmpty { return value }
        }
        return lockupTitle(dictionary)
    }

    /// The first non-empty `content`/`simpleText` anywhere under the node.
    private static func firstText(_ node: Any) -> String? {
        if let string = node as? String { return string.isEmpty ? nil : string }
        if let array = node as? [Any] {
            for value in array { if let found = firstText(value) { return found } }
            return nil
        }
        guard let dictionary = node as? [String: Any] else { return nil }
        if let direct = dictionary["content"] as? String, !direct.isEmpty { return direct }
        if let simple = dictionary["simpleText"] as? String, !simple.isEmpty { return simple }
        for value in dictionary.values { if let found = firstText(value) { return found } }
        return nil
    }

    private static func channelText(_ dictionary: [String: Any]) -> String {
        for key in ["ownerText", "longBylineText", "shortBylineText", "subtitle", "secondaryText"] {
            if let value = text(dictionary[key]), !value.isEmpty { return value }
        }
        // Current pages list the uploader as the first metadata row.
        guard let metadata = dictionary["metadata"] as? [String: Any],
              let lockup = metadata["lockupMetadataViewModel"] as? [String: Any],
              let inner = lockup["metadata"] as? [String: Any],
              let rows = inner["contentMetadataViewModel"] as? [String: Any],
              let value = firstText(rows) else { return "" }
        return value
    }

    private static func lengthText(_ dictionary: [String: Any]) -> (text: String, seconds: Double?) {
        let raw = text(dictionary["lengthText"])
            ?? text(dictionary["duration"])
            ?? durationFromOverlays(dictionary)
        guard let raw, !raw.isEmpty else { return ("", nil) }
        return (raw, seconds(from: raw))
    }

    /// The length badge on a current-page thumbnail, e.g. "3:45".
    private static func durationFromOverlays(_ dictionary: [String: Any]) -> String? {
        guard let image = dictionary["contentImage"] as? [String: Any],
              let viewModel = image["thumbnailViewModel"] as? [String: Any] else { return nil }
        return firstTimecode(viewModel)
    }

    private static func firstTimecode(_ node: Any) -> String? {
        if let string = node as? String {
            let parts = string.split(separator: ":")
            guard parts.count == 2 || parts.count == 3, parts.allSatisfy({ Int($0) != nil }) else { return nil }
            return string
        }
        if let array = node as? [Any] {
            for value in array { if let found = firstTimecode(value) { return found } }
            return nil
        }
        guard let dictionary = node as? [String: Any] else { return nil }
        for value in dictionary.values { if let found = firstTimecode(value) { return found } }
        return nil
    }

    /// "3:45" or "1:02:11" into seconds.
    private static func seconds(from text: String) -> Double? {
        let parts = text.split(separator: ":").compactMap { Double($0) }
        guard !parts.isEmpty else { return nil }
        return parts.reduce(0) { $0 * 60 + $1 }
    }

    private static func thumbnailURL(_ dictionary: [String: Any]) -> URL? {
        // Current pages: contentImage.thumbnailViewModel.image.sources.
        if let image = dictionary["contentImage"] as? [String: Any],
           let viewModel = image["thumbnailViewModel"] as? [String: Any],
           let inner = viewModel["image"] as? [String: Any],
           let sources = inner["sources"] as? [[String: Any]] {
            let ordered = sources.compactMap { entry -> (Int, URL)? in
                guard let raw = entry["url"] as? String, let url = URL(string: raw) else { return nil }
                let width = (entry["width"] as? Int) ?? (entry["width"] as? Double).map(Int.init) ?? 0
                return (width, url)
            }
            if let pick = ordered.min(by: { abs($0.0 - 320) < abs($1.0 - 320) }) { return pick.1 }
        }
        if let thumbnails = dictionary["thumbnails"] as? [[String: Any]] {
            for entry in thumbnails.reversed() {
                if let value = entry["url"] as? String, let url = URL(string: value) { return url }
            }
        }
        if let thumbnail = dictionary["thumbnail"] as? [String: Any],
           let thumbnails = thumbnail["thumbnails"] as? [[String: Any]] {
            for entry in thumbnails.reversed() {
                if let value = entry["url"] as? String, let url = URL(string: value) { return url }
            }
        }
        return nil
    }
}

// MARK: - Memo

/// Tiny TTL cache for resolved links. A class with a lock, not an actor, so the
/// backdrop can read it without an await hop inside its task.
/// Opening the player while Wi-Fi preloading is resolving the same video
/// must not start a second request. Either caller can leave without
/// cancelling a lookup the other one still needs.
private actor CanvasStreamResolver {
    private let memo = LinkMemo()
    private var running: [String: Task<URL?, Never>] = [:]

    func url(for id: String, load: @escaping @Sendable () async -> URL?) async -> URL? {
        if let cached = memo.value(for: id) { return cached }
        if let task = running[id] { return await task.value }
        let task = Task { await load() }
        running[id] = task
        let result = await task.value
        if let result { memo.store(result, for: id) }
        running[id] = nil
        return result
    }
}

private final class LinkMemo: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String: (url: URL, at: Date)] = [:]
    /// Links stay usable for hours, so they survive a relaunch: the stage then
    /// opens on the first frame instead of resolving the stream again.
    private let ttl: TimeInterval = 2 * 60 * 60
    private let defaultsKey = "canvas.stream.links.v1"

    func value(for key: String) -> URL? {
        lock.lock()
        defer { lock.unlock() }
        if let hit = items[key], Date().timeIntervalSince(hit.at) < ttl {
            return hit.url
        }
        guard let stored = UserDefaults.standard.dictionary(forKey: defaultsKey) as? [String: [String: Any]],
              let entry = stored[key],
              let stamp = entry["at"] as? Double,
              let raw = entry["url"] as? String,
              Date().timeIntervalSince1970 - stamp < ttl,
              let url = URL(string: raw) else { return nil }
        items[key] = (url, Date(timeIntervalSince1970: stamp))
        return url
    }

    func store(_ url: URL, for key: String) {
        lock.lock()
        defer { lock.unlock() }
        items[key] = (url, Date())
        var stored = (UserDefaults.standard.dictionary(forKey: defaultsKey) as? [String: [String: Any]]) ?? [:]
        // Keep the table small: stale entries are dropped as it is rewritten.
        let now = Date().timeIntervalSince1970
        stored = stored.filter { (($0.value["at"] as? Double) ?? 0) > now - ttl }
        stored[key] = ["url": url.absoluteString, "at": now]
        UserDefaults.standard.set(stored, forKey: defaultsKey)
    }
}
