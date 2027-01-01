//
//  CanvasBackdrop.swift
//  Cadence
//
//  The looping video layer that sits under the player. Muted, gapless, and
//  invisible when the track has no clip — no black rectangle, no placeholder.
//

import AVFoundation
import AVKit
import SwiftUI

struct CanvasBackdrop: View {
    let videoId: String
    let title: String
    let artist: String
    let album: String?
    /// How dark the scrim over the video is; the lyrics need contrast.
    var dim: Double = 0.4
    /// Called once the first frame can actually be shown. Until then the
    /// stage draws a blurred sleeve instead of a black screen.
    var onReady: () -> Void = {}
    /// Pauses this layer when a fullscreen stage owns the clip, avoiding
    /// two concurrent AVPlayers for the same stream.
    var isPaused = false

    @State private var player: AVPlayer?
    @State private var looper: AVPlayerLooper?
    @State private var timeObserver: Any?
    @State private var statusObservation: NSKeyValueObservation?
    @State private var didReportReady = false
    @State private var reloadToken = 0

    var body: some View {
        ZStack {
            if let player {
                CanvasPlayerLayer(player: player) {
                    guard self.player === player, !didReportReady else { return }
                    didReportReady = true
                    onReady()
                }
                if didReportReady { Color.black.opacity(dim) }
            }
        }
        .allowsHitTesting(false)
        .task(id: "\(videoId):\(reloadToken)") { await load() }
        .onReceive(NotificationCenter.default.publisher(for: .canvasStoreDidChange)) { _ in
            reloadToken &+= 1
        }
        .onChange(of: SettingsStore.shared.autoCanvas) { _, _ in
            reloadToken &+= 1
        }
        .onChange(of: isPaused) { _, paused in
            if paused { player?.pause() } else { player?.play() }
        }
        .onDisappear { stop() }
    }

    private func load() async {
        stop()
        didReportReady = false
        guard !videoId.isEmpty, !LocalMusicStore.isLocal(videoId) else { return }

        // A manual video file or URL must win over old cached automatic clips.
        if let picked = CanvasStore.url(for: videoId) {
            playLooping(picked)
            return
        }

        // A moment picked by hand wins over both automatic sources. Its link
        // expires between launches, so it is resolved here every time.
        if let pick = CanvasStore.youTubePick(for: videoId) {
            if let cached = CanvasClipCache.existing(for: "yt-" + pick.clipId) {
                playFile(cached, window: pick)
                return
            }
            guard let url = await CanvasYouTube.streamURL(for: pick.clipId), !Task.isCancelled else { return }
            CanvasClipCache.warm(key: "yt-" + pick.clipId, url: url)
            let player = AVPlayer(playerItem: AVPlayerItem(url: url))
            player.isMuted = true
            player.preventsDisplaySleepDuringVideoPlayback = false
            self.player = player
            playWindow(pick, on: player)
            return
        }

        // A clip already downloaded starts instantly.
        if let cached = CanvasClipCache.existing(for: videoId) {
            playLooping(cached)
            return
        }

        if let url = await CanvasService.shared.canvas(videoId: videoId,
                                                       title: title,
                                                       artist: artist,
                                                       album: album) {
            guard !Task.isCancelled else { return }
            CanvasClipCache.warm(key: videoId, url: url)
            playLooping(url)
            return
        }
        guard !Task.isCancelled else { return }

        // The stand-in: the middle of the track's own video, chosen when the
        // catalogue had nothing. A hand pick above wins over it.
        if SettingsStore.shared.autoCanvas,
           let pick = CanvasStore.autoYouTubePick(for: videoId) {
            if let cached = CanvasClipCache.existing(for: "yt-" + pick.clipId) {
                playFile(cached, window: pick)
                return
            }
            guard let url = await CanvasYouTube.streamURL(for: pick.clipId), !Task.isCancelled else { return }
            CanvasClipCache.warm(key: "yt-" + pick.clipId, url: url)
            let player = AVPlayer(playerItem: AVPlayerItem(url: url))
            player.isMuted = true
            player.preventsDisplaySleepDuringVideoPlayback = false
            self.player = player
            playWindow(pick, on: player)
            return
        }
    }

    /// A downloaded clip: the same looping window, no network at all.
    private func playFile(_ url: URL, window pick: CanvasStore.YouTubePick) {
        let player = AVPlayer(playerItem: AVPlayerItem(url: url))
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false
        self.player = player
        playWindow(pick, on: player)
    }

    /// A catalogue clip kept on disk: looped the way the stream is.
    private func playLooping(_ url: URL) {
        let item = AVPlayerItem(url: url)
        if !url.isFileURL { item.preferredForwardBufferDuration = 2 }
        let queue = AVQueuePlayer()
        queue.isMuted = true
        queue.actionAtItemEnd = .advance
        queue.preventsDisplaySleepDuringVideoPlayback = false
        let loop = AVPlayerLooper(player: queue, templateItem: item)
        if !isPaused { queue.play() }
        player = queue
        looper = loop
    }

    private func stop() {
        statusObservation?.invalidate()
        statusObservation = nil
        if let timeObserver, let player {
            player.removeTimeObserver(timeObserver)
        }
        timeObserver = nil
        player?.pause()
        player = nil
        looper = nil
    }

    /// Plays the chosen window: waits until the item is ready, seeks to its
    /// start, and jumps back with a small tolerance so remote streams loop smoothly.
    private func playWindow(_ pick: CanvasStore.YouTubePick, on player: AVPlayer) {
        let begin = CMTime(seconds: max(0, pick.start), preferredTimescale: 600)
        let finish = pick.start + max(2, pick.length)
        let tolerance = CMTime(seconds: 0.08, preferredTimescale: 600)

        if let item = player.currentItem {
            statusObservation = item.observe(\.status, options: [.initial, .new]) { observed, _ in
                if observed.status == .failed {
                    let nsError = observed.error as NSError?
                    let detail = nsError.map { "\($0.domain)(\($0.code)): \($0.localizedDescription)" } ?? "unknown"
                    let comment = observed.errorLog()?.events.last?.errorComment ?? ""
                    Log.player.warning("Canvas backdrop failed for \(pick.clipId): \(detail) \(comment)")
                    Task { await CanvasYouTube.invalidateStream(for: pick.clipId) }
                    return
                }
                guard observed.status == .readyToPlay else { return }
                Task { @MainActor in
                    guard self.player === player else { return }
                    player.seek(to: begin, toleranceBefore: tolerance, toleranceAfter: tolerance)
                    if !isPaused { player.play() }
                }
            }
        } else {
            player.seek(to: begin, toleranceBefore: tolerance, toleranceAfter: tolerance)
        }

        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.15, preferredTimescale: 600),
            queue: .main
        ) { time in
            if time.seconds >= finish {
                player.seek(to: begin, toleranceBefore: tolerance, toleranceAfter: tolerance)
            }
        }
        if !isPaused { player.play() }
    }
}

// MARK: - Layer

private struct CanvasPlayerLayer: UIViewRepresentable {
    let player: AVPlayer
    let onReady: () -> Void

    func makeUIView(context: Context) -> PlayerView {
        let view = PlayerView()
        view.backgroundColor = .clear
        view.playerLayer.videoGravity = .resizeAspectFill
        view.attach(player, onReady: onReady)
        return view
    }

    func updateUIView(_ view: PlayerView, context: Context) {
        view.attach(player, onReady: onReady)
    }

    final class PlayerView: UIView {
        private var readiness: NSKeyValueObservation?
        private var onReady: (() -> Void)?

        func attach(_ player: AVPlayer, onReady: @escaping () -> Void) {
            self.onReady = onReady
            guard playerLayer.player !== player else { return }
            readiness?.invalidate()
            playerLayer.player = player
            // An AVPlayerItem can be playable before its layer has a frame.
            // KVO also handles streams that take longer than the old timeout.
            readiness = playerLayer.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] _, _ in
                Task { @MainActor [weak self] in
                    guard let self, self.playerLayer.isReadyForDisplay else { return }
                    self.onReady?()
                }
            }
        }

        override static var layerClass: AnyClass { AVPlayerLayer.self }

        var playerLayer: AVPlayerLayer {
            // `layerClass` makes the backing layer an AVPlayerLayer.
            layer as! AVPlayerLayer
        }
    }
}
