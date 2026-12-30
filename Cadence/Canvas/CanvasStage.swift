//
//  CanvasStage.swift
//  Cadence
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
    /// The sleeve shown, blurred, until the first video frame is ready.
    var cover: Image? = nil
    let onClose: () -> Void
    @ViewBuilder var accessory: () -> Accessory

    @State private var ready = false

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.ignoresSafeArea()
            CanvasBackdrop(
                videoId: videoId,
                title: title,
                artist: artist,
                album: album,
                dim: 0,
                onReady: {
                    withAnimation(.easeOut(duration: 0.4)) { ready = true }
                }
            )
            .ignoresSafeArea()

            // Keep the layer attached and drawing behind the cover until the
            // first frame arrives. Placed as an overlay on Color.clear so
            // `.scaledToFill()` never widens the stage past the screen.
            if !ready, let cover {
                Color.clear
                    .overlay {
                        cover
                            .resizable()
                            .scaledToFill()
                            .blur(radius: 42)
                            .overlay(Color.black.opacity(0.45))
                    }
                    .clipped()
                    .ignoresSafeArea()
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }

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
        .accessibilityAction(.escape) { onClose() }
        // The stage is the whole screen: the clock, the battery and the home
        // bar would sit on top of the clip.
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
    }
}

