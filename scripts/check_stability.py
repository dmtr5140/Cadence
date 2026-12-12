"""Run portability, local-media and session migration regressions with Swift."""
from pathlib import Path
import json
import shutil
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
swift = shutil.which("swift")
if not swift:
    raise SystemExit("Swift is required to run the stability checks")

stubs = r'''
import Foundation
struct SecureStore {
    static var data: [String: Data] = [:]
    static var unavailable = false
    enum Failure: Error { case unavailable, notFound }
    let service: String
    func load(for key: String) throws -> Data {
        guard !Self.unavailable else { throw Failure.unavailable }
        guard let value = Self.data[service + ":" + key] else { throw Failure.notFound }
        return value
    }
    func save(_ value: Data, for key: String) throws {
        guard !Self.unavailable else { throw Failure.unavailable }
        Self.data[service + ":" + key] = value
    }
    func delete(for key: String) throws {
        guard !Self.unavailable else { throw Failure.unavailable }
        Self.data[service + ":" + key] = nil
    }
}
struct ServiceLoginOutcome { var token: String?; var cookies: [String: String] }
enum YandexSource { static func setToken(_ token: String) -> Bool { true } }
enum SoundCloudSource { static func setClientID(_ id: String) {} }
#if os(Linux)
extension String { init(localized: String) { self = localized } }
#endif
'''
checks = r'''
for invalid in [Double.nan, .infinity, -.infinity, -0.5, 0, .greatestFiniteMagnitude, Double(Int32.max) + 1] {
    precondition(LocalAudioDuration.seconds(invalid) == 0)
}
precondition(LocalAudioDuration.seconds(182.6) == 183)
precondition(LocalAudioDuration.seconds(0.4) == 0)
precondition(LocalAudioDuration.seconds(Double(Int32.max)) == Int(Int32.max))

let legacyKey = "service.session.v1.soundcloud"
let defaults = UserDefaults.standard
let before = defaults.object(forKey: legacyKey)
defer { defaults.set(before, forKey: legacyKey) }
var legacy = ServiceSession()
legacy.token = "fake-session"
defaults.set(try JSONEncoder().encode(legacy), forKey: legacyKey)
SecureStore.unavailable = true
precondition(ServiceSessionStore.session(.soundcloud)?.token == legacy.token)
precondition(defaults.data(forKey: legacyKey) != nil)
precondition(!ServiceSessionStore.clear(.soundcloud))
SecureStore.unavailable = false
precondition(ServiceSessionStore.session(.soundcloud)?.token == legacy.token)
precondition(defaults.data(forKey: legacyKey) == nil)
precondition(ServiceSessionStore.session(.soundcloud)?.token == legacy.token)
precondition(ServiceSessionStore.clear(.soundcloud))
precondition(ServiceSessionStore.session(.soundcloud) == nil)

precondition(ServiceAccount.allCases == [.youtube, .soundcloud, .yandex])
let retirementSuite = "check-retired-services-\(UUID().uuidString)"
let migrationDefaults = UserDefaults(suiteName: retirementSuite)!
defer { migrationDefaults.removePersistentDomain(forName: retirementSuite) }
let sessions = SecureStore(service: "com.trop.service.sessions")
let canvasCredentials = SecureStore(service: "com.trop.spotify.canvas")
let retired = ["service.session.v1.spotify", "service.session.v1.vk"]
let fake = Data("fixture".utf8)
for key in retired {
    try sessions.save(fake, for: key)
    migrationDefaults.set(fake, forKey: key)
}
try sessions.save(fake, for: legacyKey)
try canvasCredentials.save(fake, for: "spDc")
migrationDefaults.set("fixture", forKey: "settings.spotifySessionCookie")
migrationDefaults.set(true, forKey: "canvas.prefetch.wifi")
SecureStore.unavailable = true
precondition(!ServiceSessionStore.removeRetiredCredentials(defaults: migrationDefaults))
precondition(retired.allSatisfy { migrationDefaults.object(forKey: $0) == nil })
precondition(migrationDefaults.object(forKey: "settings.spotifySessionCookie") == nil)
SecureStore.unavailable = false
precondition((try? canvasCredentials.load(for: "spDc")) == fake)
precondition(ServiceSessionStore.removeRetiredCredentials(defaults: migrationDefaults))
precondition(ServiceSessionStore.removeRetiredCredentials(defaults: migrationDefaults))
precondition(retired.allSatisfy { (try? sessions.load(for: $0)) == nil })
precondition((try? canvasCredentials.load(for: "spDc")) == nil)
precondition((try? sessions.load(for: legacyKey)) == fake)
precondition(migrationDefaults.bool(forKey: "canvas.prefetch.wifi"))

let videoID = UUID().uuidString
let source = testDirectory.appendingPathComponent("source.mov")
let old = Data("existing pick".utf8)
try old.write(to: source)
defer { CanvasStore.clear(for: videoID) }
let first = try CanvasStore.importVideo(from: source, for: videoID)
let missing = testDirectory.appendingPathComponent("missing.mov")
do {
    try CanvasStore.importVideo(from: missing, for: videoID)
    preconditionFailure("missing video must not be accepted")
} catch {}
let previousData = try Data(contentsOf: first)
precondition(previousData == old && CanvasStore.url(for: videoID) == first)
let new = Data("new pick".utf8)
try new.write(to: source)
let second = try CanvasStore.importVideo(from: source, for: videoID)
let newData = try Data(contentsOf: second)
precondition(newData == new && CanvasStore.url(for: videoID) == second && first != second)
precondition(!FileManager.default.fileExists(atPath: first.path))
print("PASS: audio duration boundaries, Keychain retry/logout and retired credentials, failed and successful Canvas replacement")
'''

with tempfile.TemporaryDirectory() as directory:
    path = Path(directory) / "main.swift"
    canvas = (root / "Trop/Canvas/CanvasStore.swift").read_text()
    location = "FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]"
    assert canvas.count(location) == 1
    components = [
        stubs,
        f"let testDirectory = URL(fileURLWithPath: {json.dumps(directory)}, isDirectory: true)",
        (root / "Trop/Services/LocalAudioDuration.swift").read_text(),
        (root / "Trop/Auth/ServiceSessionStore.swift").read_text(),
        canvas.replace(location, "testDirectory"),
        checks,
    ]
    path.write_text("\n".join(components))
    subprocess.run([swift, str(path)], check=True)
