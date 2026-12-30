//
//  SwiftyTubeShared.swift
//  Cadence
//
//  Created by 686udjie on 03/10/2026.
//

@_exported import SwiftyTube

/// Shared InnerTube client for the music service (replaces `InnerTube.shared`).
extension InnerTubeClient {
    static let cadenceShared = InnerTubeClient(config: .music)
}

extension CookieStore: AuthStateProvider {}

/// Mirrors the old behavior of reading the region from settings per request.
extension InnerTubeClient {
    func syncCadenceLocale() {
        let country = SettingsStore.shared.contentCountry
        // `hl` used to be pinned to English, so everything YouTube itself sends
        // — the mood chips, shelf names, mood titles — came back English no
        // matter what the interface language was. It follows the app now; the
        // region stays whatever the listener picked in Content.
        updateLocale(YouTubeLocale(gl: country.isEmpty ? "US" : country, hl: AppLanguage.activeCode))
    }
}

/// Live cipher/PoToken/format-sink wiring for stream resolution.
extension StreamResolveProviders {
    static var cadenceLive: StreamResolveProviders {
        var providers = StreamResolveProviders.live
        providers.poTokenProvider = { videoId in
            try? await PoTokenGenerator.shared.generate(
                videoId: videoId,
                sessionId: PlaybackManager.sessionId
            )
        }
        providers.resolvedFormatHandler = { info in
            _ = try? await DatabaseService.shared.insertOrReplace(FormatEntity(
                id: info.videoId,
                itag: info.itag,
                mimeType: info.mimeType,
                codecs: info.codecs,
                bitrate: info.bitrate,
                sampleRate: 0,
                contentLength: info.contentLength,
                loudnessDb: info.loudnessDb,
                perceptualLoudnessDb: nil,
                playbackUrl: info.playbackUrl
            ))
        }
        return providers
    }
}
