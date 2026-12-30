//
// ArtistHeroHeader.swift
// Cadence
//
// The top of an artist page: the portrait running edge to edge and melting
// into the page, the name set over its lower edge, then Info, Play and Follow.
//
// This is the Apple Music arrangement. A square card with a small sleeve
// beside the name reads as an album; an artist needs the face large, the name
// in a display size, and one loud button in the middle of three.
//

import SwiftUI

struct ArtistHeroHeader: View {
    let name: String
    /// Already sized by the caller, so the header knows nothing about artwork URLs.
    let thumbnailUrl: String?
    /// Apple's own header art for this artist: the clip that replaces the still,
    /// the title logo drawn as a picture rather than typed, and the colours the
    /// page is tinted with. Nil for most artists, and the header is complete
    /// without it — the YouTube sleeve and a typed name are the fallback.
    var art: AppleArtistArt? = nil
    /// Dominant artwork colour used when Apple Music art is unavailable.
    var fallbackColor: Color? = nil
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

    /// The landscape side column keeps the same shape, only shorter: the
    /// portrait loses half its height and the name drops a size.
    var compact: Bool = false

    let onInfo: () -> Void
    let onFollow: () -> Void
    let onPlay: () -> Void

    private var photoHeight: CGFloat { compact ? 200 : 520 }
    private var titleSize: CGFloat { compact ? 30 : 44 }
    private var playSize: CGFloat { compact ? 58 : 72 }
    private let sideCircle: CGFloat = 44

    private var artistTint: Color {
        art?.key ?? art?.accent ?? art?.background ?? fallbackColor ?? SettingsStore.shared.accentColor
    }

    var body: some View {
        Group {
            if compact {
                VStack(spacing: 0) {
                    ZStack(alignment: .bottom) {
                        portrait
                        titleBlock
                            .padding(.horizontal, 24)
                            .padding(.bottom, 12)
                    }
                    .frame(height: photoHeight)

                    actions
                        .padding(.top, 18)
                        .padding(.bottom, 14)
                }
            } else {
                ZStack(alignment: .bottom) {
                    portrait

                    VStack(spacing: 16) {
                        titleBlock
                            .padding(.horizontal, 24)
                        actions
                    }
                    .padding(.bottom, 18)
                }
                .frame(height: photoHeight)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
    }

    /// "Artist · 1.2M subscribers", the way Apple Music introduces a page.
    private var metaLine: String {
        [kind, subscriberText]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    // MARK: - Portrait

    /// Edge to edge, with the bottom third fading to black where the name sits.
    /// A dark portrait would otherwise end on a hard line above the songs.
    private var portrait: some View {
        GeometryReader { geo in
            let pull = compact ? 0 : max(0, geo.frame(in: .named("detailScroll")).minY)
            let midGlow = artistTint.darkened(toLuminance: 0.16)
            let lowGlow = artistTint.darkened(toLuminance: 0.08)

            ZStack {
                // A profile with no picture still needs the same block of
                // colour: an empty rectangle reads as a loading failure.
                Color.primary.opacity(0.08)

                if thumbnailUrl != nil {
                    AsyncImageView(url: thumbnailUrl, contentMode: .fill)
                        .frame(width: geo.size.width, height: geo.size.height + pull)
                        .clipped()
                }

                // The clip plays over the photograph, so a slow stream shows
                // the face instead of a black hole. Landscape drops it: the
                // side column is too short for motion to read as anything.
                if !compact, let video = art?.videoURL {
                    ArtistHeroVideo(url: video)
                        .frame(width: geo.size.width, height: geo.size.height + pull)
                        .clipped()
                }
            }
            .overlay {
                if compact {
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.34),
                            .init(color: .black.opacity(0.5), location: 0.74),
                            .init(color: .black.opacity(0.96), location: 1)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                } else {
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.34),
                            .init(color: midGlow.opacity(0.68), location: 0.6),
                            .init(color: midGlow.opacity(0.92), location: 0.78),
                            .init(color: lowGlow.opacity(0.96), location: 0.91),
                            .init(color: Color(.systemBackground), location: 1)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
            }
            .overlay(alignment: .top) {
                // Keeps the back button and status bar readable over a bright photograph.
                LinearGradient(
                    colors: [.black.opacity(0.42), .clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 150)
            }
            .frame(width: geo.size.width, height: geo.size.height + pull)
            .offset(y: -pull)
        }
        .accessibilityHidden(true)
    }

    private var titleBlock: some View {
        VStack(spacing: 6) {
            HStack(alignment: .center, spacing: 10) {
                titleView

                if crown {
                    ArtistCrown(size: titleSize * 0.52)
                        .padding(.bottom, 6)
                }
            }
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.5), radius: 14, y: 3)

            if !metaLine.isEmpty {
                Text(metaLine)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.white.opacity(0.68))
                    .lineLimit(1)
                    .shadow(color: .black.opacity(0.5), radius: 8, y: 1)
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// The artist's own logo when Apple has one — many draw their name as art,
    /// and typing it in Helvetica is what makes a page look like a database.
    /// Sized by the logo's own aspect ratio, capped so a wide wordmark cannot
    /// push the meta line off the photograph.
    @ViewBuilder
    private var titleView: some View {
        if let logo = art?.logoURL, let aspect = art?.logoAspect, aspect > 0 {
            let ratio = CGFloat(max(aspect, 0.2))
            let width = min(compact ? 240.0 : 330.0, (compact ? 60.0 : 96.0) * ratio)
            AsyncImageView(url: logo, contentMode: .fit)
                .frame(width: width, height: width / ratio)
                .shadow(color: .black.opacity(0.45), radius: 12, y: 2)
                .accessibilityLabel(Text(name))
        } else {
            Text(name)
                .font(.system(size: titleSize, weight: .bold))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.6)
        }
    }

    // MARK: - Actions

    private var actions: some View {
        HStack(spacing: compact ? 20 : 26) {
            Button(action: onInfo) {
                glyph("info")
            }
            .buttonStyle(ZoomPressStyle(scale: 0.92))
            .accessibilityLabel("About the artist")

            Button(action: onPlay) {
                Image(systemName: "play.fill")
                    .font(.system(size: playSize * 0.36, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: playSize, height: playSize)
                    .background(Circle().fill(art?.key ?? SettingsStore.shared.accentColor))
                    .contentShape(Circle())
            }
            .buttonStyle(ZoomPressStyle(scale: 0.94))
            .accessibilityLabel("Play songs")
            .opacity(canPlay ? 1 : 0)
            .disabled(!canPlay)
            .accessibilityHidden(!canPlay)

            Button(action: onFollow) {
                glyph(isSubscribed ? "star.fill" : "star")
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

    /// The quiet circles either side of Play: a faint fill that reads on black.
    private func glyph(_ systemName: String) -> some View {
        Image(systemName: systemName)
            .font(.system(size: 18, weight: .semibold))
            .foregroundStyle(compact ? Color.primary : .white)
            .frame(width: sideCircle, height: sideCircle)
            .background(Circle().fill(compact ? Color.primary.opacity(0.1) : .white.opacity(0.16)))
            .contentShape(Circle())
    }
}

// MARK: - About

/// What the "i" opens: who this is, how many listen, and the profile text.
/// A sheet rather than a jump down the page, because the page is long and
/// Apple Music keeps this one tap away.
struct ArtistInfoSheet: View {
    let name: String
    let kind: String
    let subscriberText: String?
    let description: String?
    let crown: Bool
    var isLoadingBio: Bool = false

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .center, spacing: 8) {
                            Text(name)
                                .font(.title.bold())
                            if crown {
                                ArtistCrown(size: 22)
                            }
                        }

                        Text([kind, subscriberText].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }

                    if let description, !description.isEmpty {
                        Text(description)
                            .font(.body)
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if isLoadingBio {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Loading bio…")
                                .font(.body)
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        Text("No profile text for this artist.")
                            .font(.body)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }
            .navigationTitle("About")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
