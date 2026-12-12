//
// SourceRegistry.swift
// Trop
//
// Which services are on, and whether a search goes to all of them or to one.
//

import Foundation
import Observation

@Observable
@MainActor
final class SourceRegistry {
    static let shared = SourceRegistry()

    enum Mode: String, CaseIterable, Identifiable {
        case mixed
        case only

        var id: String { rawValue }
        var title: String { self == .mixed ? String(localized: "Mixed") : String(localized: "Only One") }
    }

    private static let enabledKey = "sources.enabled.v1"
    private static let modeKey = "sources.mode.v1"
    private static let onlyKey = "sources.only.v1"
    private static let youtubeKey = "sources.youtube.enabled.v1"
    private static let baseKey = "sources.base.v1"

    private let defaults: UserDefaults
    private(set) var selection: SourceSelection {
        didSet {
            defaults.set(selection.enabled.filter { $0 != .youtube }.map(\.rawValue).sorted(), forKey: Self.enabledKey)
            defaults.set(selection.enabled.contains(.youtube), forKey: Self.youtubeKey)
            defaults.set(selection.base.rawValue, forKey: Self.baseKey)
            defaults.set(selection.only.rawValue, forKey: Self.onlyKey)
            defaults.set(mode.rawValue, forKey: Self.modeKey)
        }
    }

    var mode: Mode {
        get { selection.onlyOne ? .only : .mixed }
        set { selection.onlyOne = newValue == .only }
    }
    var only: SourceID {
        get { selection.only }
        set { selection.setOnly(newValue) }
    }
    var base: SourceID { selection.base }
    var primary: SourceID { selection.active[0] }
    var usesYouTube: Bool { selection.active.contains(.youtube) }
    var searchSourceIDs: [SourceID] { selection.active }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let raw = defaults.stringArray(forKey: Self.enabledKey)
        var enabled = Set((raw ?? [SourceID.soundcloud.rawValue]).compactMap(SourceID.init(rawValue:)))
        enabled.remove(.youtube)
        if defaults.object(forKey: Self.youtubeKey) as? Bool ?? true { enabled.insert(.youtube) }
        let base = defaults.string(forKey: Self.baseKey).flatMap(SourceID.init(rawValue:)) ?? .youtube
        let only = defaults.string(forKey: Self.onlyKey).flatMap(SourceID.init(rawValue:)) ?? .soundcloud
        selection = SourceSelection(enabled: enabled, base: base, only: only,
                                    onlyOne: defaults.string(forKey: Self.modeKey) == Mode.only.rawValue)
    }

    func isEnabled(_ id: SourceID) -> Bool { selection.enabled.contains(id) }
    func canDisable(_ id: SourceID) -> Bool { selection.enabled.count > 1 || !isEnabled(id) }
    func setEnabled(_ id: SourceID, _ value: Bool) { selection.setEnabled(id, value) }
    func setBase(_ id: SourceID) { selection.setBase(id) }

    let providers: [any MusicSource] = [SoundCloudSource(), YandexSource()]

    func provider(_ id: SourceID) -> (any MusicSource)? {
        providers.first { $0.id == id }
    }

    func permitsNetworkPlayback(_ key: String) -> Bool {
        if let native = SourceTrack.nativeID(for: key) { return searchSourceIDs.contains(native.source) }
        return !key.contains(":") && usesYouTube
    }

    var activeSources: [any MusicSource] { searchSourceIDs.compactMap { provider($0) } }

    /// One service's answer. A `Result` with an `Error` is not `Sendable`,
    /// so the failure travels as a message instead.
    private struct SourceOutcome: Sendable {
        let id: SourceID
        let tracks: [SourceTrack]
        let error: String?
    }

    /// One service's rows, for a list grouped by where they were found.
    struct SourceSection: Identifiable, Hashable {
        let id: SourceID
        let tracks: [SourceTrack]
        var isBase: Bool = false
    }

    /// A late secondary result must not hide the primary result while it loads.
    func searchGrouped(
        _ query: String, limit: Int = 25,
        onUpdate: (([SourceSection], [SourceID: String]) -> Void)? = nil
    ) async -> (sections: [SourceSection], failures: [SourceID: String]) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let ordered = searchSourceIDs
        guard !trimmed.isEmpty else { return ([], [:]) }

        return await withTaskGroup(of: SourceOutcome.self) { group in
            for id in ordered {
                let service = provider(id)
                group.addTask {
                    do {
                        let tracks: [SourceTrack]
                        if let service {
                            tracks = try await service.search(trimmed, limit: limit)
                        } else {
                            tracks = try await YouTubeTrackSearch.search(trimmed, limit: limit)
                        }
                        return SourceOutcome(id: id, tracks: tracks, error: nil)
                    } catch {
                        return SourceOutcome(id: id, tracks: [], error: error.localizedDescription)
                    }
                }
            }

            var buckets: [SourceID: [SourceTrack]] = [:]
            var failures: [SourceID: String] = [:]
            var sections: [SourceSection] = []
            for await outcome in group {
                guard !Task.isCancelled, searchSourceIDs == ordered else {
                    group.cancelAll()
                    return ([], [:])
                }
                var seen = Set<String>()
                buckets[outcome.id] = outcome.tracks.filter { seen.insert($0.playbackKey).inserted }
                failures[outcome.id] = outcome.error
                sections = ordered.compactMap { id in
                    guard let tracks = buckets[id], !tracks.isEmpty else { return nil }
                    return SourceSection(id: id, tracks: tracks, isBase: id == ordered.first)
                }
                SourceAvailability.shared.record(sections.flatMap(\.tracks))
                onUpdate?(sections, failures)
            }
            return (sections, failures)
        }
    }

    /// Teaches the playback layer how to fetch a native stream for this row.
    /// Called right before playing, so a rotated token is picked up on retry.
    func prepareNativePlayback(for tracks: [SourceTrack]) async {
        for track in tracks where track.source.hasNativeStream {
            guard let provider = provider(track.source) else { continue }
            await NativeStreamTable.shared.register(key: track.playbackKey) {
                try await provider.stream(for: track)
            }
        }
    }
}
