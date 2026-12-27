//
//  ClassicYouTubeService.swift
//  CadenceClassic
//

import Foundation
import SwiftyTube

@MainActor
final class ClassicAccount: ObservableObject {
    static let shared = ClassicAccount()

    @Published private(set) var isSignedIn = false
    @Published private(set) var accountName: String = ""

    private let authStore = SecureStore(service: "com.cadence.classic.yt.auth")
    private let authKey = "authState"

    private init() {}

    func restore() async {
        guard let data = try? authStore.load(for: authKey),
              let state = try? JSONDecoder().decode(AuthState.self, from: data),
              state.sapisid != nil else {
            return
        }
        await ClassicYouTubeService.shared.applyAuth(state)
        isSignedIn = true
        await refreshAccountName()
    }

    func applySession(cookies: [String: String], sapisid: String) async {
        let state = AuthState(
            cookies: cookies,
            sapisid: sapisid,
            visitorData: cookies["VISITOR_INFO1_LIVE"],
            dataSyncId: nil
        )
        if let encoded = try? JSONEncoder().encode(state) {
            try? authStore.save(encoded, for: authKey)
        }
        await ClassicYouTubeService.shared.applyAuth(state)
        isSignedIn = true
        await refreshAccountName()
    }

    func importCookiesFile(url: URL) async -> Bool {
        guard let raw = try? String(contentsOf: url, encoding: .utf8),
              let state = try? SessionImporter.importSession(from: raw),
              state.sapisid != nil else { return false }
        await applySession(cookies: state.cookies, sapisid: state.sapisid ?? "")
        return true
    }

    func signOut() async {
        try? authStore.delete(for: authKey)
        await ClassicYouTubeService.shared.applyAuth(.guest)
        isSignedIn = false
        accountName = ""
    }

    private func refreshAccountName() async {
        if let info = try? await ClassicYouTubeService.shared.accountInfo() {
            accountName = info.name
        }
    }
}

actor ClassicYouTubeService {
    static let shared = ClassicYouTubeService()
    static let sessionId = UUID().uuidString

    let musicClient = InnerTubeClient(config: .music)
    let youtubeClient = InnerTubeClient(config: SwiftyTubeConfig(
        service: .youtube, defaultClient: .web, timeoutSeconds: 8
    ))

    private var providers: StreamResolveProviders {
        var base = StreamResolveProviders.live
        base.poTokenProvider = { videoId in
            try? await PoTokenGenerator.shared.generate(videoId: videoId, sessionId: Self.sessionId)
        }
        return base
    }

    func applyAuth(_ auth: AuthState) async {
        await musicClient.updateAuth(auth)
        await youtubeClient.updateAuth(auth)
    }

    func accountInfo() async throws -> AccountInfo? {
        try await musicClient.accountInfo()
    }

    func fetchHome() async throws -> [ClassicFeedSection] {
        let json = try await musicClient.browse(browseId: "FEmusic_home")
        return Self.parseBrowseSections(json)
    }

    func fetchLikedSongs() async throws -> [ClassicSong] {
        let json = try await musicClient.browse(browseId: "FEmusic_liked_videos")
        return Self.parseBrowseSections(json).flatMap { $0.items.compactMap(\.song) }
    }

    func fetchLibraryPlaylists() async throws -> [ClassicFeedItem] {
        let json = try await musicClient.browse(browseId: "FEmusic_liked_playlists")
        return Self.parseBrowseSections(json).flatMap(\.items)
    }

    func fetchCollection(browseId: String) async throws -> ClassicCollectionDetail {
        let json = try await musicClient.browse(browseId: browseId)
        let title = Self.extractHeaderTitle(json) ?? "Collection"
        let subtitle = Self.extractHeaderSubtitle(json) ?? ""
        let artwork = Self.extractHeaderArtwork(json)
        let songs = Self.parseBrowseSections(json).flatMap { $0.items.compactMap(\.song) }
        return ClassicCollectionDetail(
            browseId: browseId,
            title: title,
            subtitle: subtitle,
            thumbnailURL: artwork,
            songs: songs
        )
    }

    func search(query: String, params: String? = nil) async throws -> [ClassicFeedSection] {
        let json = try await musicClient.search(query: query, params: params)
        return Self.parseSearchSections(json)
    }

    func fetchRadio(videoId: String) async throws -> [ClassicSong] {
        let json = try await musicClient.next(videoId: videoId, playlistId: "RDAMVM\(videoId)")
        var out: [ClassicSong] = []
        Self.collectWatchSongs(json, into: &out)
        var seen = Set<String>()
        return out.filter { $0.videoId != videoId && seen.insert($0.videoId).inserted }
    }

    func resolveStream(videoId: String, quality: AudioQuality, forDownload: Bool = false) async throws -> PlaybackResult {
        var req = forDownload ? StreamResolveRequest.download(videoId: videoId) : .playback(videoId: videoId)
        req.options.audioQuality = quality
        return try await StreamFallback.resolveFirstValid(req, using: musicClient, providers: providers)
    }

    func resolveCanvasURL(for videoId: String) async -> URL? {
        let ytReq = StreamResolveRequest(
            videoId: videoId,
            chain: ClientFallbackChain.youtube,
            options: StreamResolveOptions(videoQuality: .p720)
        )
        if let stream = try? await StreamFallback.resolveVideo(ytReq, using: youtubeClient, providers: providers) {
            return Self.extractURL(from: stream)
        }
        let musicReq = StreamResolveRequest(
            videoId: videoId,
            chain: ClientFallbackChain.preferred,
            options: StreamResolveOptions(videoQuality: .p720)
        )
        if let stream = try? await StreamFallback.resolveVideo(musicReq, using: musicClient, providers: providers) {
            return Self.extractURL(from: stream)
        }
        return nil
    }

    func searchCanvasClips(query: String) async throws -> [ClassicCanvasClip] {
        let json = try await youtubeClient.search(query: query)
        var results: [ClassicCanvasClip] = []
        var seen = Set<String>()
        Self.collectCanvasClips(json, out: &results, seen: &seen)
        return results
    }

    private static func extractURL(from stream: VideoStream) -> URL? {
        switch stream {
        case .muxed(let url), .hls(let url): return URL(string: url)
        case .split(let video, _, _): return URL(string: video)
        }
    }
}

// MARK: - InnerTube JSON Parsers

extension ClassicYouTubeService {
    static func parseBrowseSections(_ json: [String: Any]) -> [ClassicFeedSection] {
        guard let shelves = BrowseLens.browseSections(json) else { return [] }
        var sections: [ClassicFeedSection] = []
        for shelf in shelves {
            if let carousel = shelf["musicCarouselShelfRenderer"] as? [String: Any] {
                let header = (carousel["header"] as? [String: Any])?["musicCarouselShelfBasicHeaderRenderer"] as? [String: Any]
                let title = InnerTubeJSON.runsText(header?["title"] as? [String: Any]) ?? "Recommended"
                let contents = carousel["contents"] as? [[String: Any]] ?? []
                let items = contents.compactMap { parseItem($0) }
                if !items.isEmpty { sections.append(ClassicFeedSection(title: title, items: items)) }
            } else if let musicShelf = shelf["musicShelfRenderer"] as? [String: Any] {
                let title = InnerTubeJSON.runsText(musicShelf["title"] as? [String: Any]) ?? "Tracks"
                let contents = musicShelf["contents"] as? [[String: Any]] ?? []
                let items = contents.compactMap { parseItem($0) }
                if !items.isEmpty { sections.append(ClassicFeedSection(title: title, items: items)) }
            } else if let grid = shelf["gridRenderer"] as? [String: Any] {
                let title = InnerTubeJSON.runsText(grid["header"] as? [String: Any]) ?? "Library"
                let contents = grid["items"] as? [[String: Any]] ?? []
                let items = contents.compactMap { parseItem($0) }
                if !items.isEmpty { sections.append(ClassicFeedSection(title: title, items: items)) }
            }
        }
        return sections
    }

    static func parseSearchSections(_ json: [String: Any]) -> [ClassicFeedSection] {
        var sections: [ClassicFeedSection] = []
        let tabs = (json["contents"] as? [String: Any])?["tabbedSearchResultsRenderer"] as? [String: Any]
        let firstTab = (tabs?["tabs"] as? [[String: Any]])?.first?["tabRenderer"] as? [String: Any]
        let shelves = ((firstTab?["content"] as? [String: Any])?["sectionListRenderer"] as? [String: Any])?["contents"] as? [[String: Any]] ?? []
        for shelf in shelves {
            if let musicShelf = shelf["musicShelfRenderer"] as? [String: Any] {
                let title = InnerTubeJSON.runsText(musicShelf["title"] as? [String: Any]) ?? "Results"
                let contents = musicShelf["contents"] as? [[String: Any]] ?? []
                let items = contents.compactMap { parseItem($0) }
                if !items.isEmpty { sections.append(ClassicFeedSection(title: title, items: items)) }
            } else if let cardShelf = shelf["musicCardShelfRenderer"] as? [String: Any] {
                if let topItem = parseCardShelf(cardShelf) {
                    sections.append(ClassicFeedSection(title: "Top Result", items: [topItem]))
                }
            }
        }
        return sections
    }

    private static func parseCardShelf(_ card: [String: Any]) -> ClassicFeedItem? {
        let title = InnerTubeJSON.runsText(card["title"] as? [String: Any]) ?? ""
        guard !title.isEmpty else { return nil }
        let subtitle = InnerTubeJSON.runsText(card["subtitle"] as? [String: Any]) ?? ""
        let thumb = extractThumb(card["thumbnail"])
        let onTap = card["onTap"] as? [String: Any]
        if let videoId = (onTap?["watchEndpoint"] as? [String: Any])?["videoId"] as? String {
            let song = ClassicSong(
                videoId: videoId, title: title, artist: subtitle,
                album: nil, albumId: nil, duration: 0, thumbnailURL: thumb
            )
            return ClassicFeedItem(id: videoId, kind: .song, title: title, subtitle: subtitle,
                                   thumbnailURL: thumb, song: song, browseId: nil)
        }
        if let browseId = (onTap?["browseEndpoint"] as? [String: Any])?["browseId"] as? String {
            let kind: ClassicItemKind = browseId.hasPrefix("MPRE") ? .album : browseId.hasPrefix("UC") ? .artist : .playlist
            return ClassicFeedItem(id: browseId, kind: kind, title: title, subtitle: subtitle,
                                   thumbnailURL: thumb, song: nil, browseId: browseId)
        }
        return nil
    }

    static func parseItem(_ container: [String: Any]) -> ClassicFeedItem? {
        if let row = container["musicResponsiveListItemRenderer"] as? [String: Any] {
            return parseResponsiveRow(row)
        }
        if let card = container["musicTwoRowItemRenderer"] as? [String: Any] {
            return parseTwoRowItem(card)
        }
        return nil
    }

    private static func parseResponsiveRow(_ row: [String: Any]) -> ClassicFeedItem? {
        let flex = row["flexColumns"] as? [[String: Any]] ?? []
        let title = columnText(flex, index: 0) ?? ""
        guard !title.isEmpty else { return nil }
        let sub = columnText(flex, index: 1) ?? ""
        let thumb = extractThumb(row["thumbnail"])
        if let videoId = rowVideoId(row) {
            let dur = DurationFormat.parseClock(sub.components(separatedBy: "•").last?.trimmingCharacters(in: .whitespaces) ?? "") ?? 0
            let artist = sub.components(separatedBy: "•").first?.trimmingCharacters(in: .whitespaces) ?? sub
            let song = ClassicSong(
                videoId: videoId, title: title, artist: artist,
                album: nil, albumId: nil, duration: dur, thumbnailURL: thumb
            )
            return ClassicFeedItem(id: videoId, kind: .song, title: title, subtitle: sub,
                                   thumbnailURL: thumb, song: song, browseId: nil)
        }
        if let browseId = ((row["navigationEndpoint"] as? [String: Any])?["browseEndpoint"] as? [String: Any])?["browseId"] as? String {
            let kind: ClassicItemKind = browseId.hasPrefix("MPRE") ? .album : browseId.hasPrefix("UC") ? .artist : .playlist
            return ClassicFeedItem(id: browseId, kind: kind, title: title, subtitle: sub,
                                   thumbnailURL: thumb, song: nil, browseId: browseId)
        }
        return nil
    }

    private static func parseTwoRowItem(_ card: [String: Any]) -> ClassicFeedItem? {
        let title = InnerTubeJSON.runsText(card["title"] as? [String: Any]) ?? ""
        guard !title.isEmpty else { return nil }
        let sub = InnerTubeJSON.runsText(card["subtitle"] as? [String: Any]) ?? ""
        let thumb = extractThumb(card["thumbnailRenderer"])
        let endpoint = card["navigationEndpoint"] as? [String: Any]
        if let videoId = (endpoint?["watchEndpoint"] as? [String: Any])?["videoId"] as? String {
            let song = ClassicSong(
                videoId: videoId, title: title, artist: sub,
                album: nil, albumId: nil, duration: 0, thumbnailURL: thumb
            )
            return ClassicFeedItem(id: videoId, kind: .song, title: title, subtitle: sub,
                                   thumbnailURL: thumb, song: song, browseId: nil)
        }
        if let browseId = (endpoint?["browseEndpoint"] as? [String: Any])?["browseId"] as? String {
            let kind: ClassicItemKind = browseId.hasPrefix("MPRE") ? .album : browseId.hasPrefix("UC") ? .artist : .playlist
            return ClassicFeedItem(id: browseId, kind: kind, title: title, subtitle: sub,
                                   thumbnailURL: thumb, song: nil, browseId: browseId)
        }
        return nil
    }

    private static func columnText(_ columns: [[String: Any]], index: Int) -> String? {
        guard columns.indices.contains(index),
              let inner = columns[index]["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any] else {
            return nil
        }
        return InnerTubeJSON.runsText(inner["text"] as? [String: Any])
    }

    private static func rowVideoId(_ row: [String: Any]) -> String? {
        if let id = (row["playlistItemData"] as? [String: Any])?["videoId"] as? String { return id }
        let overlay = ((row["overlay"] as? [String: Any])?["musicItemThumbnailOverlayRenderer"] as? [String: Any])?["content"] as? [String: Any]
        let btn = overlay?["musicPlayButtonRenderer"] as? [String: Any]
        if let id = ((btn?["playNavigationEndpoint"] as? [String: Any])?["watchEndpoint"] as? [String: Any])?["videoId"] as? String {
            return id
        }
        return ((row["navigationEndpoint"] as? [String: Any])?["watchEndpoint"] as? [String: Any])?["videoId"] as? String
    }

    private static func extractThumb(_ node: Any?) -> String? {
        let dict = node as? [String: Any]
        let inner = (dict?["musicThumbnailRenderer"] as? [String: Any])?["thumbnail"] as? [String: Any]
            ?? (dict?["thumbnail"] as? [String: Any])
            ?? dict
        guard let list = inner?["thumbnails"] as? [[String: Any]],
              let raw = list.last?["url"] as? String else { return nil }
        return ArtworkURLs.artwork(raw, at: ArtworkURLs.cardPx) ?? raw
    }

    private static func extractHeaderTitle(_ json: [String: Any]) -> String? {
        let item = BrowseLens.firstSectionItem(json)
        let header = (item?["musicResponsiveHeaderRenderer"] as? [String: Any])
            ?? (json["header"] as? [String: Any])?["musicDetailHeaderRenderer"] as? [String: Any]
        return InnerTubeJSON.runsText(header?["title"] as? [String: Any])
    }

    private static func extractHeaderSubtitle(_ json: [String: Any]) -> String? {
        let item = BrowseLens.firstSectionItem(json)
        let header = (item?["musicResponsiveHeaderRenderer"] as? [String: Any])
            ?? (json["header"] as? [String: Any])?["musicDetailHeaderRenderer"] as? [String: Any]
        return InnerTubeJSON.runsText(header?["subtitle"] as? [String: Any])
    }

    private static func extractHeaderArtwork(_ json: [String: Any]) -> String? {
        let item = BrowseLens.firstSectionItem(json)
        let header = (item?["musicResponsiveHeaderRenderer"] as? [String: Any])
            ?? (json["header"] as? [String: Any])?["musicDetailHeaderRenderer"] as? [String: Any]
        return extractThumb(header?["thumbnail"])
    }

    private static func collectWatchSongs(_ node: Any, into out: inout [ClassicSong]) {
        if let dict = node as? [String: Any] {
            if let item = dict["playlistPanelVideoRenderer"] as? [String: Any],
               let videoId = item["videoId"] as? String {
                let title = InnerTubeJSON.runsText(item["title"] as? [String: Any]) ?? ""
                let artist = InnerTubeJSON.runsText(item["longBylineText"] as? [String: Any])
                    ?? InnerTubeJSON.runsText(item["shortBylineText"] as? [String: Any]) ?? ""
                let len = DurationFormat.parseClock(
                    InnerTubeJSON.runsText(item["lengthText"] as? [String: Any]) ?? ""
                ) ?? 0
                let thumb = extractThumb(item["thumbnail"])
                out.append(ClassicSong(
                    videoId: videoId, title: title, artist: artist,
                    album: nil, albumId: nil, duration: len, thumbnailURL: thumb
                ))
            }
            for val in dict.values { collectWatchSongs(val, into: &out) }
        } else if let arr = node as? [Any] {
            for val in arr { collectWatchSongs(val, into: &out) }
        }
    }

    private static func collectCanvasClips(_ node: Any, out: inout [ClassicCanvasClip], seen: inout Set<String>) {
        guard out.count < 20 else { return }
        if let dict = node as? [String: Any] {
            if let id = dict["videoId"] as? String, id.count == 11,
               let title = InnerTubeJSON.runsText(dict["title"] as? [String: Any])
                ?? (dict["title"] as? [String: Any])?["simpleText"] as? String,
               seen.insert(id).inserted {
                let channel = InnerTubeJSON.runsText(dict["ownerText"] as? [String: Any])
                    ?? InnerTubeJSON.runsText(dict["shortBylineText"] as? [String: Any]) ?? ""
                let len = InnerTubeJSON.runsText(dict["lengthText"] as? [String: Any])
                    ?? (dict["lengthText"] as? [String: Any])?["simpleText"] as? String ?? ""
                let secs = DurationFormat.parseClock(len).map(Double.init)
                let thumb = URL(string: "https://i.ytimg.com/vi/\(id)/mqdefault.jpg")
                out.append(ClassicCanvasClip(id: id, title: title, channel: channel, duration: len, seconds: secs, thumbnail: thumb))
            }
            for val in dict.values { collectCanvasClips(val, out: &out, seen: &seen) }
        } else if let arr = node as? [Any] {
            for val in arr { collectCanvasClips(val, out: &out, seen: &seen) }
        }
    }
}
