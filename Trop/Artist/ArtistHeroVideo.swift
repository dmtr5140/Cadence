//
// ArtistHeroVideo.swift
// Cadence
//
// The looping clip that some artists have in place of a still hero photo on
// Apple Music. Muted, gapless, and silent about failure: when the stream is
// slow or gone the caller keeps the photograph underneath, so the header is
// never an empty black rectangle.
//
// The clip is decorative, so Reduce Motion turns it into the still image: a
// moving background behind a page of text is exactly what that setting exists
// to stop.
//

import AVFoundation
import SwiftUI

struct ArtistHeroVideo: View {
    let url: String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var player: AVQueuePlayer?
    @State private var looper: AVPlayerLooper?

    var body: some View {
        ZStack {
            if let player, !reduceMotion {
                HeroPlayerLayer(player: player)
            }
        }
        .onAppear { start() }
        .onDisappear { player?.pause() }
        .onChange(of: url) { _, _ in start() }
        .onChange(of: reduceMotion) { _, _ in
            if reduceMotion {
                player?.pause()
            } else {
                start()
            }
        }
        .accessibilityHidden(true)
    }

    private func start() {
        // A different artist means a different clip: drop the old loop first,
        // otherwise the guard below would keep the previous face on screen.
        player?.pause()
        player = nil
        looper = nil
        guard !reduceMotion, let stream = URL(string: url) else { return }
        let item = AVPlayerItem(url: stream)
        let queue = AVQueuePlayer()
        queue.isMuted = true
        queue.actionAtItemEnd = .advance
        looper = AVPlayerLooper(player: queue, templateItem: item)
        player = queue
        queue.play()
    }
}

private struct HeroPlayerLayer: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerView {
        let view = PlayerView()
        view.backgroundColor = .clear
        view.playerLayer.videoGravity = .resizeAspectFill
        view.playerLayer.player = player
        return view
    }

    func updateUIView(_ view: PlayerView, context: Context) {
        if view.playerLayer.player !== player {
            view.playerLayer.player = player
        }
    }

    final class PlayerView: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }

        var playerLayer: AVPlayerLayer {
            // `layerClass` makes the backing layer an AVPlayerLayer.
            layer as! AVPlayerLayer
        }
    }
}
