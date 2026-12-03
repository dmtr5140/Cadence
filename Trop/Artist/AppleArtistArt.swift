//
// AppleArtistArt.swift
// Cadence
//
// What Apple Music puts on top of an artist's page: a hero photograph, the
// artist's own title logo drawn over it as a transparent PNG, and — for some
// artists — a looping video standing in for the photograph.
//
// No Apple account is involved. The iTunes search API turns a name into an
// artist id, and the artist page at music.apple.com carries its header art in
// the JSON it embeds for hydration. That JSON is not a published API, so every
// step treats a surprise as "no art" and the page from YouTube stays underneath.
//
// A name is not an identity: Apple has artists who share a name with somebody
// else entirely. A same-named Apple artist is only accepted when their
// catalogue shares a song title with the channel's own. Answers are cached per
// browse id, and misses are remembered too, so a revisit costs nothing.
//

import SwiftUI

struct AppleArtistArt: Codable, Equatable {
    let heroURL: String
    let logoURL: String?
    /// Width over height of the logo, so it can be laid out before it decodes.
    let logoAspect: Double
    let videoURL: String?
    /// Apple's own colours for the art (six hex digits, no prefix): the page is
    /// tinted from these instead of digging them out of the pixels.
    let backgroundHex: String
    let accentHex: String
    let keyHex: String?

    var background: Color { Self.color(backgroundHex) ?? .black }
    var accent: Color { Self.color(accentHex) ?? .white }
    /// The colour Apple fills the Play button with; falls back to the accent.
    var key: Color { keyHex.flatMap(Self.color) ?? accent }

    static func color(_ hex: String) -> Color? {
        guard hex.count == 6, let value = UInt32(hex, radix: 16) else { return nil }
        return Color(hex: value)
    }
}

@MainActor
@Observable
final class AppleArtistArtRepository {
    static let shared = AppleArtistArtRepository()

    private var cache: [String: AppleArtistArt] = [:]
    private var misses: Set<String> = []
    private var running: [String: Task<AppleArtistArt?, Never>] = [:]
    private var loadedFromDisk = false

    private static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
        + "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
    private static let heroWidth = 1200
    private static let logoWidth = 1000

    /// What is already known, without a request.
    func cached(_ browseId: String) -> AppleArtistArt? {
        loadFromDiskIfNeeded()
        return cache[browseId]
    }

    /// The header art for the channel [browseId], billed as [name], or nil when
    /// Apple has none — or none that provably is this artist. [titles] is the
    /// page's own evidence: song and album names the two catalogues can share.
    func art(browseId: String, name: String, titles: [String]) async -> AppleArtistArt? {
        loadFromDiskIfNeeded()
        if let known = cache[browseId] { return known }
        if misses.contains(browseId) { return nil }
        if let pending = running[browseId] { return await pending.value }

        let evidence = Self.titleKeys(titles)
        guard !evidence.isEmpty else { return nil }

        let task = Task { await Self.lookup(name: name, titles: evidence) }
        running[browseId] = task
        let found = await task.value
        running[browseId] = nil

        if let found {
            cache[browseId] = found
            saveToDisk()
        } else {
            misses.insert(browseId)
        }
        return found
    }

    // MARK: - Lookup

    private static func lookup(name: String, titles: Set<String>) async -> AppleArtistArt? {
        guard let term = name.addingPercentEncoding(withAllowedCharacters: .alphanumerics),
              let search = await json("https://itunes.apple.com/search?term=\(term)&entity=musicArtist&limit=5"),
              let results = search["results"] as? [[String: Any]] else { return nil }

        let wanted = normalize(name)
        for result in results {
            guard normalize(result["artistName"] as? String ?? "") == wanted,
                  let id = result["artistId"] as? Int else { continue }
            // Every same-named candidate is checked, not only the first: the
            // one Apple ranks highest is often the wrong one of two.
            guard await sharesTitles(artistId: id, titles: titles) else { continue }
            let link = (result["artistLinkUrl"] as? String)?.split(separator: "?").first.map(String.init)
            let page = link?.isEmpty == false ? link! : "https://music.apple.com/us/artist/\(id)"
            guard let html = await text(page) else { continue }
            if let art = parse(html) { return art }
        }
        return nil
    }

    /// Does this Apple artist sing anything the channel also has? Names collide;
    /// a shared song title is the cheapest proof that they are the same act.
    private static func sharesTitles(artistId: Int, titles: Set<String>) async -> Bool {
        guard let lookup = await json("https://itunes.apple.com/lookup?id=\(artistId)&entity=song&limit=60"),
              let results = lookup["results"] as? [[String: Any]] else { return false }
        for result in results {
            guard let track = result["trackName"] as? String else { continue }
            if titles.contains(normalize(track)) { return true }
        }
        return false
    }

    private static func parse(_ html: String) -> AppleArtistArt? {
        guard let marker = html.range(of: "id=\"serialized-server-data\""),
              let open = html[marker.upperBound...].firstIndex(of: ">"),
              let close = html.range(of: "</script>", options: [], range: open..<html.endIndex) else { return nil }
        let body = String(html[html.index(after: open)..<close.lowerBound])
        guard let data = body.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) else { return nil }
        guard let header = findHeader(root) else { return nil }

        // Absent for most artists: the key is there and null.
        let logo = (header["artistLogo"] as? [String: Any])?["dictionary"] as? [String: Any]
        guard let hero = ((header["artwork"] as? [String: Any])?["dictionary"] as? [String: Any])
            ?? ((header["colorBackdropArtwork"] as? [String: Any])?["dictionary"] as? [String: Any])
        else { return nil }

        let heroWidth = hero["width"] as? Int ?? 0
        let heroHeight = hero["height"] as? Int ?? 0
        guard heroWidth > 0, heroHeight > 0,
              let heroURL = fill(hero["url"] as? String ?? "",
                                 width: self.heroWidth,
                                 height: self.heroWidth * heroHeight / heroWidth,
                                 format: "jpg") else { return nil }

        let logoWidth = logo?["width"] as? Int ?? 0
        let logoHeight = logo?["height"] as? Int ?? 0
        var logoURL: String?
        var logoAspect = 1.0
        if let logo, logoWidth > 0, logoHeight > 0 {
            logoURL = fill(logo["url"] as? String ?? "",
                           width: self.logoWidth,
                           height: self.logoWidth * logoHeight / logoWidth,
                           format: "png")
            logoAspect = Double(logoWidth) / Double(logoHeight)
        }

        let clip = ((header["videoArtwork"] as? [String: Any])?["dictionary"] as? [String: Any])?["motionArtistSquare1x1"] as? [String: Any]
        let video = (clip?["video"] as? String).flatMap { $0.hasPrefix("http") ? $0 : nil }
        // The clip is a different picture from the still, with its own colours,
        // so the page has to match whichever one is actually on screen.
        let colours = (video != nil ? clip?["previewFrame"] as? [String: Any] : nil) ?? hero
        guard let background = colours["bgColor"] as? String, background.count == 6 else { return nil }

        return AppleArtistArt(
            heroURL: heroURL,
            logoURL: logoURL,
            logoAspect: logoAspect,
            videoURL: video,
            backgroundHex: background,
            accentHex: colours["textColor1"] as? String ?? background,
            keyHex: header["keyColor"] as? String
        )
    }

    /// The first object anywhere in [node] that carries an `artistLogo` key.
    private static func findHeader(_ node: Any) -> [String: Any]? {
        if let object = node as? [String: Any] {
            if object.keys.contains("artistLogo") { return object }
            for value in object.values {
                if let found = findHeader(value) { return found }
            }
        } else if let array = node as? [Any] {
            for value in array {
                if let found = findHeader(value) { return found }
            }
        }
        return nil
    }

    /// Apple's template is `{w}x{h}{c}.{f}`, where `{c}` is the crop code.
    private static func fill(_ template: String, width: Int, height: Int, format: String) -> String? {
        guard template.contains("{w}") else { return nil }
        return template
            .replacingOccurrences(of: "{w}", with: String(width))
            .replacingOccurrences(of: "{h}", with: String(height))
            .replacingOccurrences(of: "{c}", with: "bb")
            .replacingOccurrences(of: "{f}", with: format)
    }

    // MARK: - Evidence

    /// Lowercased, punctuation flattened, parenthetical credits dropped: the
    /// same song is "Lunch (feat. …)" on one service and "Lunch" on the other.
    static func normalize(_ title: String) -> String {
        var trimmed = title
        if let paren = trimmed.firstIndex(of: "(") {
            trimmed = String(trimmed[trimmed.startIndex..<paren])
        }
        let cleaned = trimmed.lowercased().map { character -> Character in
            character.isLetter || character.isNumber ? character : " "
        }
        return String(cleaned).split(separator: " ").joined(separator: " ")
    }

    static func titleKeys(_ titles: [String]) -> Set<String> {
        Set(titles.map(normalize).filter { $0.count >= 3 })
    }

    // MARK: - HTTP

    private static func json(_ url: String) async -> [String: Any]? {
        guard let data = await raw(url) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    private static func text(_ url: String) async -> String? {
        guard let data = await raw(url) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func raw(_ url: String) async -> Data? {
        guard let url = URL(string: url) else { return nil }
        var request = URLRequest(url: url)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
        request.timeoutInterval = 15
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else { return nil }
        return data
    }

    // MARK: - Disk

    private static var cacheURL: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("AppleArtistArt.json")
    }

    private func loadFromDiskIfNeeded() {
        guard !loadedFromDisk else { return }
        loadedFromDisk = true
        guard let url = Self.cacheURL,
              let data = try? Data(contentsOf: url),
              let stored = try? JSONDecoder().decode([String: AppleArtistArt].self, from: data)
        else { return }
        cache = stored
    }

    private func saveToDisk() {
        guard let url = Self.cacheURL,
              let data = try? JSONEncoder().encode(cache) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
