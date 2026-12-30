"""Exercise real catalogue settings, request order and source badges without network."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
models = root / "Cadence/Sources"

fixture = r'''
#if os(Linux)
import FoundationNetworking
extension String { init(localized value: String) { self = value } }
#endif
struct SongItem {
    struct Artist { let name: String }
    let title: String
    let artists: [Artist]
    let duration: Int
    var isAvailable: Bool { true }
}
actor NativeStreamTable {
    static let shared = NativeStreamTable()
    func register(key: String, resolver: @escaping @Sendable () async throws -> NativeStream) {}
}
actor Calls {
    static let shared = Calls()
    var ids: [SourceID] = []
    func note(_ id: SourceID) { ids.append(id) }
    func take() -> [SourceID] { defer { ids = [] }; return ids }
}
func sample(_ id: SourceID, duration: Int = 150) -> SourceTrack {
    SourceTrack(source: id, id: "123", title: "16 Lines", artist: "Lil Peep", duration: duration)
}
extension MusicSource {
    var isConfigured: Bool { true }
    func stream(for track: SourceTrack) async throws -> NativeStream { throw SourceError.badResponse }
    func search(_ query: String, limit: Int) async throws -> [SourceTrack] {
        await Calls.shared.note(id)
        return [sample(id), sample(id)]
    }
}
struct SoundCloudSource: MusicSource { let id: SourceID = .soundcloud }
struct YandexSource: MusicSource { let id: SourceID = .yandex }
enum YouTubeTrackSearch {
    static func search(_ query: String, limit: Int) async throws -> [SourceTrack] {
        await Calls.shared.note(.youtube)
        return [sample(.youtube)]
    }
}

@MainActor func runChecks() async {
    let suite = "check-source-modes-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let registry = SourceRegistry(defaults: defaults)
    precondition(registry.searchSourceIDs == [.youtube, .soundcloud])
    registry.setBase(.soundcloud)
    precondition(registry.primary == .soundcloud)
    let mixed = await registry.searchGrouped("16 Lines")
    precondition(mixed.sections.map(\.id) == [.soundcloud, .youtube])
    precondition(mixed.sections.first?.isBase == true && mixed.sections.first?.tracks.count == 1)
    let mixedCalls = await Calls.shared.take()
    precondition(Set(mixedCalls) == [.soundcloud, .youtube])

    registry.mode = .only
    registry.only = .yandex
    let only = await registry.searchGrouped("16 Lines")
    precondition(only.sections.map(\.id) == [.yandex])
    let onlyCalls = await Calls.shared.take()
    precondition(onlyCalls == [.yandex])
    precondition(!registry.usesYouTube && !registry.permitsNetworkPlayback("abc"))
    precondition(!registry.permitsNetworkPlayback("soundcloud:123") && registry.permitsNetworkPlayback("yandex:123"))
    registry.only = .youtube
    precondition(registry.searchSourceIDs == [.youtube])
    registry.mode = .mixed
    registry.setEnabled(.youtube, false)
    registry.setEnabled(.soundcloud, false)
    registry.setEnabled(.yandex, false)
    precondition(registry.searchSourceIDs == [.yandex])
    let reopened = SourceRegistry(defaults: defaults)
    precondition(reopened.searchSourceIDs == [.yandex] && !reopened.usesYouTube)
    reopened.setEnabled(.soundcloud, false)
    precondition(SourceTrack.nativeID(for: sample(.soundcloud).playbackKey)?.id == "123")
    precondition(SourceTrack.nativeID(for: "soundcloud:123/456") == nil)
    precondition(sample(.youtube).playbackKey == "123")
    precondition(RecordingMatch.key(title: "16-Lines", artist: "LIL PEEP") == RecordingMatch.key(title: "16 Lines", artist: "Lil Peep"))
    precondition(RecordingMatch.key(title: "16 Lines (Live)", artist: "Lil Peep") != RecordingMatch.key(title: "16 Lines", artist: "Lil Peep"))
    precondition(RecordingMatch.agrees(150, 153) && !RecordingMatch.agrees(150, 154) && !RecordingMatch.agrees(0, 150))
    precondition(SourceID.allCases == [.youtube, .soundcloud, .yandex])
    defaults.set(["spotify", "vk", "yandex"], forKey: "sources.enabled.v1")
    defaults.set("spotify", forKey: "sources.base.v1")
    defaults.set("vk", forKey: "sources.only.v1")
    defaults.set("only", forKey: "sources.mode.v1")
    defaults.set(false, forKey: "sources.youtube.enabled.v1")
    let upgraded = SourceRegistry(defaults: defaults)
    precondition(upgraded.searchSourceIDs == [.yandex] && !upgraded.usesYouTube)
    precondition(!upgraded.permitsNetworkPlayback("spotify:123") && !upgraded.permitsNetworkPlayback("vk:123"))
    defaults.set(["spotify", "vk"], forKey: "sources.enabled.v1")
    let noActiveLegacySource = SourceRegistry(defaults: defaults)
    precondition(noActiveLegacySource.searchSourceIDs == [.soundcloud] && !noActiveLegacySource.usesYouTube)
    print("PASS: catalogue priority, Only One, disabled YouTube, persistence, retired catalogues, ID routing and matching")
}
await runChecks()
'''

with tempfile.TemporaryDirectory() as work:
    work = Path(work)
    source = work / "main.swift"
    source.write_text("\n".join((models / f).read_text() for f in (
        "SourceModel.swift", "SourceSelection.swift", "SourceAvailability.swift", "SourceRegistry.swift"
    )) + fixture)
    binary = work / "source-modes"
    subprocess.run(["swiftc", str(source), "-o", str(binary)], check=True)
    subprocess.run([str(binary)], check=True)
