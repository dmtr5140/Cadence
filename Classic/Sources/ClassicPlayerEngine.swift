//
//  ClassicPlayerEngine.swift
//  CadenceClassic
//

import AVFoundation
import Foundation
import Libmpv
import MediaPlayer
import SwiftyTube

@MainActor
final class ClassicPlayerEngine: ObservableObject {
    static let shared = ClassicPlayerEngine()

    @Published var currentSong: ClassicSong?
    @Published var queue: [ClassicSong] = []
    @Published var queueIndex: Int = 0
    @Published var isPlaying: Bool = false
    @Published var isLoading: Bool = false
    @Published var currentTime: Double = 0
    @Published var duration: Double = 0
    @Published var isShuffleOn: Bool = false
    @Published var repeatMode: ClassicRepeatMode = .off

    nonisolated(unsafe) private var _mpv: OpaquePointer?
    private let mpvQueue = DispatchQueue(label: "com.cadence.classic.mpv")
    private var eventThread: Thread?
    nonisolated(unsafe) private var isRunning = true
    private var progressTimer: Timer?
    private var pendingVideoId: String?
    private var playGeneration: Int = 0
    private var lastFailureAt: [String: Date] = [:]
    private var unshuffledQueue: [ClassicSong]?

    private init() {
        setupRemoteCommands()
        startMpv()
    }

    var hasNext: Bool {
        queueIndex + 1 < queue.count || (repeatMode == .all && !queue.isEmpty)
    }

    var hasPrevious: Bool {
        queueIndex > 0 || currentTime > 3
    }

    func play(_ song: ClassicSong, in list: [ClassicSong]? = nil) {
        if let list, !list.isEmpty {
            if isShuffleOn {
                unshuffledQueue = list
                var rest = list.filter { $0.videoId != song.videoId }.shuffled()
                rest.insert(song, at: 0)
                queue = rest
                queueIndex = 0
            } else {
                queue = list
                queueIndex = list.firstIndex(where: { $0.videoId == song.videoId }) ?? 0
            }
        } else if let idx = queue.firstIndex(where: { $0.videoId == song.videoId }) {
            queueIndex = idx
        } else {
            queue = [song]
            queueIndex = 0
        }
        startPlayback(song: song)
    }

    func playIndex(_ index: Int) {
        guard queue.indices.contains(index) else { return }
        queueIndex = index
        startPlayback(song: queue[index])
    }

    func togglePlayPause() {
        guard currentSong != nil else { return }
        let targetPause = isPlaying
        withMpv { mpv in
            mpv_set_property_string(mpv, "pause", targetPause ? "yes" : "no")
        }
        isPlaying = !targetPause
        publishNowPlayingInfo()
    }

    func playNext(automatic: Bool = false) {
        if automatic && repeatMode == .one, let currentSong {
            seek(to: 0)
            startPlayback(song: currentSong)
            return
        }
        if queueIndex + 1 < queue.count {
            queueIndex += 1
            startPlayback(song: queue[queueIndex])
        } else if repeatMode == .all, !queue.isEmpty {
            queueIndex = 0
            startPlayback(song: queue[0])
        } else if automatic, let song = currentSong {
            Task {
                if let radio = try? await ClassicYouTubeService.shared.fetchRadio(videoId: song.videoId),
                   let first = radio.first {
                    queue = radio
                    queueIndex = 0
                    startPlayback(song: first)
                } else {
                    isPlaying = false
                }
            }
        }
    }

    func playPrevious() {
        if currentTime > 3 {
            seek(to: 0)
            return
        }
        if queueIndex > 0 {
            queueIndex -= 1
            startPlayback(song: queue[queueIndex])
        } else {
            seek(to: 0)
        }
    }

    func seek(to seconds: Double) {
        let clamped = max(0, seconds)
        currentTime = clamped
        withMpv { mpv in
            var val = clamped
            mpv_set_property(mpv, "time-pos", MPV_FORMAT_DOUBLE, &val)
        }
        publishNowPlayingInfo()
    }

    func toggleShuffle() {
        isShuffleOn.toggle()
        guard let current = currentSong else { return }
        if isShuffleOn {
            unshuffledQueue = queue
            var rest = queue.filter { $0.videoId != current.videoId }.shuffled()
            rest.insert(current, at: 0)
            queue = rest
            queueIndex = 0
        } else if let original = unshuffledQueue {
            queue = original
            queueIndex = original.firstIndex(where: { $0.videoId == current.videoId }) ?? 0
            unshuffledQueue = nil
        }
    }

    func cycleRepeat() {
        switch repeatMode {
        case .off: repeatMode = .all
        case .all: repeatMode = .one
        case .one: repeatMode = .off
        }
    }

    func applyPlaybackSettings() {
        let settings = ClassicSettings.shared
        let speedText = String(format: "%.2f", settings.playbackSpeed)
        let filter = buildFilterChain(settings: settings)
        withMpv { mpv in
            mpv_set_property_string(mpv, "speed", speedText)
            mpv_set_property_string(mpv, "af", filter)
        }
    }

    func removeFromQueue(at offsets: IndexSet) {
        queue.remove(atOffsets: offsets)
        if queue.isEmpty {
            queueIndex = 0
        } else if queueIndex >= queue.count {
            queueIndex = queue.count - 1
        }
    }

    func enqueueNext(_ song: ClassicSong) {
        if queue.isEmpty {
            play(song)
            return
        }
        let target = min(queueIndex + 1, queue.count)
        queue.insert(song, at: target)
    }

    func appendToQueue(_ song: ClassicSong) {
        if queue.isEmpty {
            play(song)
        } else {
            queue.append(song)
        }
    }

    private func startPlayback(song: ClassicSong) {
        currentSong = song
        currentTime = 0
        duration = Double(song.duration)
        isLoading = true
        playGeneration &+= 1
        let gen = playGeneration
        let quality = ClassicSettings.shared.audioQuality
        publishNowPlayingInfo()

        Task {
            if let local = ClassicLibraryStore.shared.localURL(for: song.videoId) {
                guard gen == self.playGeneration else { return }
                self.loadIntoMpv(url: local.absoluteString, song: song)
                return
            }
            do {
                let result = try await ClassicYouTubeService.shared.resolveStream(
                    videoId: song.videoId,
                    quality: quality
                )
                guard gen == self.playGeneration else { return }
                if let dur = result.duration, dur > 0 { self.duration = Double(dur) }
                self.loadIntoMpv(url: result.streamUrl, song: song)
            } catch {
                guard gen == self.playGeneration else { return }
                self.isLoading = false
                self.isPlaying = false
            }
        }
    }

    private func loadIntoMpv(url: String, song: ClassicSong) {
        activateAudioSession()
        pendingVideoId = song.videoId
        applyPlaybackSettings()
        withMpv { mpv in
            mpv_set_property_string(mpv, "pause", "no")
            _ = ["loadfile", url, "replace"].withUnsafeCArg { mpv_command(mpv, $0) }
        }
        isPlaying = true
        startProgressTimer()
        publishNowPlayingInfo()
    }

    private func buildFilterChain(settings: ClassicSettings) -> String {
        guard settings.equalizerEnabled else { return "" }
        let entries = zip(ClassicEqualizerPreset.frequencies, settings.equalizerGains)
            .map { String(format: "entry(%.0f,%.2f)", $0.0, $0.1) }
            .joined(separator: ";")
        return entries.isEmpty ? "" : "firequalizer=gain_entry=\"\(entries)\""
    }

    private func startMpv() {
        mpvQueue.async { [weak self] in
            guard let self, let mpv = mpv_create() else { return }
            mpv_set_option_string(mpv, "vo", "null")
            mpv_set_option_string(mpv, "vid", "no")
            mpv_set_option_string(mpv, "force-window", "no")
            mpv_set_option_string(mpv, "keep-open", "no")
            mpv_set_option_string(mpv, "cache", "yes")
            mpv_set_option_string(mpv, "cache-secs", "120")
            guard mpv_initialize(mpv) >= 0 else {
                mpv_destroy(mpv)
                return
            }
            if let ca = Bundle.main.path(forResource: "cacert", ofType: "pem") {
                mpv_set_property_string(mpv, "tls-ca-file", ca)
            }
            mpv_set_property_string(
                mpv,
                "user-agent",
                "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15"
            )
            mpv_observe_property(mpv, 0, "duration", MPV_FORMAT_DOUBLE)
            self._mpv = mpv
            let thread = Thread { [weak self] in self?.eventLoop(mpv) }
            thread.name = "classic.mpv.events"
            thread.start()
            self.eventThread = thread
        }
    }

    nonisolated private func eventLoop(_ mpv: OpaquePointer) {
        while isRunning {
            guard let event = mpv_wait_event(mpv, -1) else { continue }
            switch event.pointee.event_id {
            case MPV_EVENT_FILE_LOADED:
                Task { @MainActor in self.handleFileLoaded() }
            case MPV_EVENT_END_FILE:
                if let ptr = event.pointee.data {
                    let end = ptr.load(as: mpv_event_end_file.self)
                    let isEof = end.reason == MPV_END_FILE_REASON_EOF
                    let isErr = end.reason == MPV_END_FILE_REASON_ERROR
                    Task { @MainActor in self.handleEndFile(isEof: isEof, isError: isErr) }
                }
            case MPV_EVENT_PROPERTY_CHANGE:
                if let prop = event.pointee.data?.load(as: mpv_event_property.self),
                   let name = prop.name.map({ String(cString: $0) }),
                   name == "duration", prop.format == MPV_FORMAT_DOUBLE,
                   let val = prop.data?.load(as: Double.self), val > 0 {
                    Task { @MainActor in
                        self.duration = val
                        self.publishNowPlayingInfo()
                    }
                }
            default:
                break
            }
        }
        mpv_destroy(mpv)
    }

    private func handleFileLoaded() {
        isLoading = false
        isPlaying = true
        if let id = pendingVideoId {
            lastFailureAt.removeValue(forKey: id)
            pendingVideoId = nil
        }
        publishNowPlayingInfo()
    }

    private func handleEndFile(isEof: Bool, isError: Bool) {
        if isEof {
            playNext(automatic: true)
            return
        }
        guard isError else { return }
        isLoading = false
        isPlaying = false
        guard let song = currentSong else { return }
        if let last = lastFailureAt[song.videoId], Date().timeIntervalSince(last) < 30 {
            return
        }
        lastFailureAt[song.videoId] = Date()
        Task {
            await StreamCache.shared.remove(videoId: song.videoId)
            self.startPlayback(song: song)
        }
    }

    private func startProgressTimer() {
        progressTimer?.invalidate()
        progressTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isPlaying else { return }
                var pos: Double = 0
                let res = self.withMpv { mpv_get_property($0, "time-pos", MPV_FORMAT_DOUBLE, &pos) } ?? -1
                if res >= 0, pos.isFinite {
                    self.currentTime = max(0, pos)
                }
            }
        }
    }

    @discardableResult
    private func withMpv<T>(_ body: (OpaquePointer) -> T) -> T? {
        mpvQueue.sync { _mpv.map(body) }
    }

    private func activateAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default)
        try? session.setActive(true)
    }

    private func publishNowPlayingInfo() {
        guard let song = currentSong else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: song.title,
            MPMediaItemPropertyArtist: song.artist,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? ClassicSettings.shared.playbackSpeed : 0
        ]
        if duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func setupRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                if self?.isPlaying == false { self?.togglePlayPause() }
            }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                if self?.isPlaying == true { self?.togglePlayPause() }
            }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.playNext() }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.playPrevious() }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let ev = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            Task { @MainActor in self?.seek(to: ev.positionTime) }
            return .success
        }
    }
}

private extension Array where Element == String {
    func withUnsafeCArg<R>(_ body: (UnsafeMutablePointer<UnsafePointer<CChar>?>?) -> R) -> R {
        var cStrings: [UnsafeMutablePointer<CChar>?] = map { strdup($0) }
        cStrings.append(nil)
        defer { cStrings.forEach { if let p = $0 { free(p) } } }
        return cStrings.withUnsafeMutableBufferPointer { buf in
            buf.baseAddress!.withMemoryRebound(to: UnsafePointer<CChar>?.self, capacity: buf.count) { body($0) }
        }
    }
}
