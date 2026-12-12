import SwiftUI

extension SourceID {
    /// Brand colour for the chip. Kept close to each service's own mark, not
    /// the app accent: the point of the chip is to be recognised at a glance.
    var tint: Color {
        switch self {
        case .youtube: return Color(hex: 0xFF0033)
        case .soundcloud: return Color(hex: 0xFF5500)
        case .yandex: return Color(hex: 0xFFCC00)
        case .spotify: return Color(hex: 0x1DB954)
        case .vk: return Color(hex: 0x0077FF)
        }
    }
}

struct SourceBadge: View {
    enum Kind: Hashable {
        case service(SourceID)
        case local

        var code: String {
            switch self {
            case .service(let id): return id.shortCode
            case .local: return "MP3"
            }
        }

        var title: String {
            switch self {
            case .service(let id): return id.title
            case .local: return String(localized: "On this iPhone")
            }
        }

        var tint: Color {
            switch self {
            case .service(let id): return id.tint
            case .local: return .secondary
            }
        }
    }

    let kind: Kind
    var compact = false

    private var icon: String {
        switch kind {
        case .service(.youtube): "play.circle.fill"
        case .service(.soundcloud): "cloud.fill"
        case .local: "folder.fill"
        default: "music.note"
        }
    }

    var body: some View {
        HStack(spacing: compact ? 3 : 4) {
            Image(systemName: icon)
                .font(.system(size: compact ? 9 : 11, weight: .bold))
                .foregroundStyle(kind.tint)

            Text(kind.code)
                .font(.system(size: compact ? 9 : 10, weight: .bold))
                .kerning(0.3)
                .foregroundStyle(.primary)
        }
        .padding(.horizontal, compact ? 5 : 6)
        .padding(.vertical, compact ? 1.5 : 2)
        .background(
            Capsule(style: .continuous)
                .fill(kind.tint.opacity(0.16))
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Found in \(kind.title)"))
    }
}

/// Consistent placement in lists and cards. Only add secondary chips when the
/// catalogue actually returned the same title, artist and similar duration.
struct SongSourceBadges: View {
    private let kinds: [SourceBadge.Kind]
    var compact = true

    init(track: SourceTrack) {
        kinds = SourceAvailability.shared.sources(title: track.title, artist: track.artist,
                                                  duration: track.duration, primary: track.source).map { .service($0) }
    }

    init(song: SongItem, duration: Int? = nil) {
        if song.videoId.hasPrefix("local:") {
            kinds = [.local]
            return
        }
        let primary = SourceTrack.nativeID(for: song.videoId)?.source ?? .youtube
        let found = SourceAvailability.shared.sources(title: song.title, artist: song.artists.map(\.name).joined(separator: ", "),
                                                       duration: duration ?? song.duration, primary: primary)
        var displayed = found
        if let substitute = Substitutions.shared.source(for: song.videoId),
           SourceRegistry.shared.searchSourceIDs.contains(substitute), !displayed.contains(substitute) {
            displayed.append(substitute)
        }
        kinds = displayed.map { .service($0) }
    }

    var body: some View {
        HStack(spacing: 4) {
            ForEach(kinds, id: \.self) { SourceBadge(kind: $0, compact: compact) }
        }
    }
}
