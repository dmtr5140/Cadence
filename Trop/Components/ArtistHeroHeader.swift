//
// ArtistHeroHeader.swift
// Cadence
//
// The top of an artist page: the big round portrait over the blurred sleeve,
// the name, one line of facts, then Play, Shuffle and Follow.
//
// It is its own view rather than `DetailHeaderCard`, because Apple Music gives
// an artist a wider, centred arrangement: the sleeve is round and larger than
// life, the name is set in a display size under it, and the buttons sit in a
// row beneath both. The square card that fits albums and playlists squeezes
// all of that into a column beside a 48 pt cover.
//

import SwiftUI

struct ArtistHeroHeader: View {
    let name: String
    /// Already sized by the caller, so the header knows nothing about artwork URLs.
    let thumbnailUrl: String?
    /// "Artist", "Rapper", "Creator": the page decides, this only prints it.
    let kind: String
    let subscriberText: String?
    /// The channel wears a crown in the player too.
    let crown: Bool
    let isSubscribed: Bool
    /// A profile with no songs has nothing to start, so Play is left out.
    let canPlay: Bool
    /// Drives the little glyph animation when the follow state flips.
    let followTrigger: Bool

    /// The landscape side column has no room for a 132 pt portrait or a
    /// full-page blur, so the header collapses to a smaller portrait with no
    /// backdrop of its own: the page already draws one behind the column.
    var compact: Bool = false

    let onFollow: () -> Void
    let onShuffle: () -> Void
    let onPlay: () -> Void

    /// Big enough to read as a portrait, small enough to leave the name a line.
    private var portrait: CGFloat { compact ? 92 : 132 }
    private let circle: CGFloat = 44

    var body: some View {
        VStack(spacing: 0) {
            portraitView

            titleRow
                .padding(.top, 16)
                .padding(.horizontal, 24)

            Text(metaLine)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .padding(.top, 4)
                .padding(.horizontal, 24)

            actions
                .padding(.top, 20)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, compact ? 0 : 6)
        .padding(.bottom, compact ? 16 : 24)
        .background(alignment: .top) { if !compact { backdrop } }
        .accessibilityElement(children: .contain)
    }

    /// "Artist · 1.2M subscribers", the way Apple Music introduces a page.
    private var metaLine: String {
        [kind, subscriberText]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    // MARK: - Pieces

    private var portraitView: some View {
        AsyncImageView(url: thumbnailUrl, contentMode: .fill)
            .frame(width: portrait, height: portrait)
            .clipShape(Circle())
            // A hairline ring keeps a dark portrait from melting into the blur.
            .overlay { Circle().strokeBorder(.white.opacity(0.16), lineWidth: 1) }
            .shadow(color: .black.opacity(0.32), radius: 20, y: 9)
            // Long names are the only thing here that can push the layout around.
            .accessibilityHidden(true)
    }

    private var titleRow: some View {
        HStack(alignment: .center, spacing: 8) {
            Text(name)
                .font(.system(size: compact ? 26 : 34, weight: .bold))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.72)

            if crown {
                ArtistCrown(size: compact ? 20 : 26)
                    // Level with the cap height instead of hanging off the baseline.
                    .padding(.bottom, 6)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var actions: some View {
        HStack(spacing: 12) {
            Button(action: onPlay) {
                HStack(spacing: 8) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 15, weight: .bold))
                    Text("Play")
                        .font(.system(size: 16, weight: .semibold))
                }
                .foregroundStyle(.black)
                .padding(.horizontal, 24)
                .frame(height: circle)
                .background(Capsule().fill(.white))
                .contentShape(Capsule())
            }
            .buttonStyle(ZoomPressStyle(scale: 0.95))
            .accessibilityLabel("Play songs")
            .opacity(canPlay ? 1 : 0)
            .disabled(!canPlay)
            .accessibilityHidden(!canPlay)

            Button(action: onShuffle) {
                glyph("shuffle")
            }
            .buttonStyle(ZoomPressStyle(scale: 0.92))
            .accessibilityLabel("Shuffle artist")

            Button(action: onFollow) {
                glyph(isSubscribed ? "person.fill.checkmark" : "person.badge.plus")
                    .contentTransition(.symbolEffect(.replace))
                    .glyphMotion(
                        followTrigger ? (isSubscribed ? .followArtist : .deflate) : nil,
                        trigger: followTrigger
                    )
            }
            .buttonStyle(ZoomPressStyle(scale: 0.92))
            .accessibilityLabel(isSubscribed ? "Unsubscribe" : "Subscribe")
        }
        .frame(maxWidth: .infinity)
    }

    /// The quiet circles: no fill accent, a tint that reads on the blur.
    private func glyph(_ systemName: String) -> some View {
        Image(systemName: systemName)
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(.primary)
            .frame(width: circle, height: circle)
            .background(Circle().fill(.primary.opacity(0.12)))
            .contentShape(Circle())
    }

    /// The page's own blur, plus two scrims: one at the top so the back button
    /// keeps its contrast over a bright portrait, one at the bottom so the
    /// portrait does not end on a hard line above the songs.
    private var backdrop: some View {
        ZStack(alignment: .top) {
            BlurredArtworkBackdrop(url: thumbnailUrl, height: 460)

            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.22), location: 0),
                    .init(color: .clear, location: 0.34)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .allowsHitTesting(false)
        }
        .ignoresSafeArea(edges: .horizontal)
        .accessibilityHidden(true)
    }
}
