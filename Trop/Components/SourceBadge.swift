//
// SourceBadge.swift
// Cadence
//
// Where a row actually comes from: the two-letter chip that sits under the
// title, as in the reference screenshot. A YouTube row is left without one —
// the built-in catalogue is the default, and marking every row would say
// nothing. A row gets a chip when the sound is not YouTube's: a SoundCloud or
// Yandex track, a file on this iPhone, or a song playback had to rescue from
// another service because YouTube refused it.
//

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

    var body: some View {
        HStack(spacing: compact ? 3 : 4) {
            Circle()
                .fill(kind.tint.opacity(0.16))
                .frame(width: compact ? 12 : 14, height: compact ? 12 : 14)
                .overlay {
                    Image(systemName: kind == .local ? "folder.fill" : "play.fill")
                        .font(.system(size: compact ? 5 : 6, weight: .bold))
                        .foregroundStyle(kind.tint)
                }

            Text(kind.code)
                .font(.system(size: compact ? 9 : 10, weight: .bold))
                .kerning(0.3)
                .foregroundStyle(kind.tint)
        }
        .padding(.horizontal, compact ? 5 : 6)
        .padding(.vertical, compact ? 1.5 : 2)
        .background(
            Capsule(style: .continuous)
                .fill(.white.opacity(0.07))
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(kind.title))
    }
}

extension SourceBadge {
    /// The chip for a queue row, or nil when the sound is YouTube's own.
    ///
    /// The id prefix is the honest source for a service row. A plain YouTube id
    /// only earns a chip once playback has actually fallen back, which
    /// `Substitutions` records at the moment the stream is swapped.
    static func kind(for videoId: String) -> Kind? {
        if videoId.hasPrefix("soundcloud:") { return .service(.soundcloud) }
        if videoId.hasPrefix("yandex:") { return .service(.yandex) }
        if videoId.hasPrefix("spotify:") { return .service(.spotify) }
        if videoId.hasPrefix("vk:") { return .service(.vk) }
        if videoId.hasPrefix("local:") { return .local }
        if let source = Substitutions.shared.source(for: videoId) { return .service(source) }
        return nil
    }
}
