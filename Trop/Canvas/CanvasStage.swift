//
//  CanvasStage.swift
//  Trop
//
//  The Canvas alone: the clip fills the screen, the cover and every control
//  are gone, and only the song's name, its artist and one button sit at the
//  bottom. A tap anywhere on the video returns to the player.
//

import SwiftUI

struct CanvasStage<Accessory: View>: View {
    let videoId: String
    let title: String
    let artist: String
    let album: String?
    let onClose: () -> Void
    /// Apple Music shows the clip for a heartbeat and then lets go. Nil keeps
    /// the stage until the user taps.
    var autoHideAfter: TimeInterval? = 5
    @ViewBuilder var accessory: () -> Accessory

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black
                .ignoresSafeArea()

            CanvasBackdrop(
                videoId: videoId,
                title: title,
                artist: artist,
                album: album,
                dim: 0
            )
            .ignoresSafeArea()

            LinearGradient(
                colors: [.clear, .black.opacity(0.55)],
                startPoint: .center,
                endPoint: .bottom
            )
            .ignoresSafeArea()
            .allowsHitTesting(false)

            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2)
                        .truncationMode(.tail)
                        .multilineTextAlignment(.leading)
                    Text(artist)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.75))
                        .lineLimit(1)
                }

                Spacer(minLength: 12)

                accessory()
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 20)
            .padding(.bottom, 34)
        }
        .contentShape(Rectangle())
        .onTapGesture { onClose() }
        // The timer dies with the view, so a tap and the timer never both
        // fire. A nil interval keeps the stage up until the tap.
        .task {
            guard let autoHideAfter else { return }
            try? await Task.sleep(for: .seconds(autoHideAfter))
            guard !Task.isCancelled else { return }
            onClose()
        }
        .accessibilityAction(.escape) { onClose() }
        // The stage is the whole screen: the clock, the battery and the home
        // bar would sit on top of the clip.
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
    }
}

