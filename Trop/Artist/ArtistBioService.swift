//
// ArtistBioService.swift
// Cadence
//
// Fetches a concise artist summary from Wikipedia for the About sheet and
// section when YouTube Music provides little or no biography text.
//

import Foundation

actor ArtistBioService {
    static let shared = ArtistBioService()

    private var cache: [String: String] = [:]
    private var misses: Set<String> = []
    private var running: [String: Task<String?, Never>] = [:]

    private static let userAgent = "Cadence/3.0 (https://github.com/dmtr5140/Cadence)"
    private static let maxLength = 480

    private static let artistKeywords = [
        "singer", "rapper", "musician", "songwriter", "record producer", "producer",
        "dj", "disc jockey", "band", "rock band", "pop duo", "hip hop", "composer",
        "vocalist", "guitarist", "recording artist", "music artist", "musical artist",
        "певец", "певица", "рэпер", "музыкант", "группа", "композитор", "диджей",
        "исполнитель", "исполнительница", "автор-исполнитель", "хип-хоп"
    ]

    private static let nonArtistTerms = [
        "discography", "song)", "album)", "ep)", "single)", "film)",
        "дискография", "песня)", "альбом)", "сингл)", "фильм)"
    ]

    func cached(_ browseId: String) -> String? {
        cache[browseId]
    }

    func bio(browseId: String, name: String) async -> String? {
        if let known = cache[browseId] { return known }
        if misses.contains(browseId) { return nil }
        if let pending = running[browseId] { return await pending.value }

        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let task = Task { await Self.lookup(name: trimmed) }
        running[browseId] = task
        let found = await task.value
        running[browseId] = nil

        if let found {
            cache[browseId] = found
        } else {
            misses.insert(browseId)
        }
        return found
    }

    static func cleanYouTubeDescription(_ raw: String?, artistName: String) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let lower = trimmed.lowercased()
        let boilerplates = [
            "listen to \(artistName.lowercased()) on youtube music",
            "listen to ",
            "provided to youtube by"
        ]
        if boilerplates.contains(where: { lower.hasPrefix($0) }) && trimmed.count < 140 {
            return nil
        }
        return trimmed
    }

    // MARK: - Wikipedia Lookup

    private static func lookup(name: String) async -> String? {
        let prefersRussian = Locale.preferredLanguages.first?.hasPrefix("ru") == true
        let languages = prefersRussian ? ["ru", "en"] : ["en"]
        for lang in languages {
            if let text = await queryWikipedia(name: name, lang: lang) {
                return text
            }
        }
        return nil
    }

    private static func queryWikipedia(name: String, lang: String) async -> String? {
        let terms = lang == "ru"
            ? "(певец OR певица OR рэпер OR музыкант OR группа OR исполнитель)"
            : "(singer OR rapper OR musician OR band OR producer OR dj)"
        let query = "intitle:\"\(name)\" \(terms)"
        var components = URLComponents(string: "https://\(lang).wikipedia.org/w/api.php")
        components?.queryItems = [
            URLQueryItem(name: "action", value: "query"),
            URLQueryItem(name: "generator", value: "search"),
            URLQueryItem(name: "gsrsearch", value: query),
            URLQueryItem(name: "gsrlimit", value: "6"),
            URLQueryItem(name: "prop", value: "extracts|description"),
            URLQueryItem(name: "exintro", value: "1"),
            URLQueryItem(name: "explaintext", value: "1"),
            URLQueryItem(name: "exsentences", value: "3"),
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "utf8", value: "1")
        ]
        guard let url = components?.url else { return nil }

        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")

        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let queryDict = root["query"] as? [String: Any],
              let pagesDict = queryDict["pages"] as? [String: [String: Any]] else {
            return nil
        }

        let pages = pagesDict.values.sorted {
            ($0["index"] as? Int ?? 99) < ($1["index"] as? Int ?? 99)
        }
        let target = normalize(name)

        for page in pages {
            guard let title = page["title"] as? String else { continue }
            let normTitle = normalize(title)
            let isExactOrQualified = normTitle == target || title.lowercased().hasPrefix(name.lowercased() + " (")
            guard isExactOrQualified else { continue }
            guard !nonArtistTerms.contains(where: { title.lowercased().contains($0) }) else { continue }

            let desc = (page["description"] as? String ?? "").lowercased()
            let extract = (page["extract"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !extract.isEmpty else { continue }

            let haystack = desc + " " + extract.lowercased()
            guard artistKeywords.contains(where: { haystack.contains($0) }) else { continue }

            return formatExtract(extract)
        }

        return nil
    }

    private static func formatExtract(_ raw: String) -> String {
        let collapsed = raw
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")

        guard collapsed.count > maxLength else { return collapsed }
        let prefix = collapsed.prefix(maxLength)
        if let lastPeriod = prefix.lastIndex(of: ".") {
            let cut = String(prefix[...lastPeriod])
            if cut.count >= 120 { return cut }
        }
        if let lastSpace = prefix.lastIndex(of: " ") {
            return String(prefix[..<lastSpace]) + "…"
        }
        return String(prefix) + "…"
    }

    private static func normalize(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}
