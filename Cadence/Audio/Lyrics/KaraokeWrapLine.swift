//
// KaraokeWrapLine.swift
// Cadence
//
// The line being sung, filled word by word with syllable accuracy, a feathered
// wavefront, held-note glow, and subtle 2pt active lift (BitChord style).
//
// Consecutive TTML spans with no whitespace between them (like "e" + "nough")
// stay grouped into one visual word so wrapping never splits mid-word, while
// each inner syllable keeps its exact start/end timestamp.
//

import SwiftUI

struct KaraokeWrapLine: View {
    let words: [LyricWord]
    let offset: Double
    let fontSize: Double
    let alignment: LyricsAlignment

    private let np = NowPlaying.shared

    private var clusters: [WordCluster] {
        WordCluster.group(words)
    }

    var body: some View {
        let interval = Self.frameInterval
        TimelineView(.animation(minimumInterval: interval, paused: !np.isPlaying)) { _ in
            let time = playbackClock() + offset
            WrappingWordsLayout(
                spacing: fontSize * 0.26,
                lineSpacing: fontSize * 0.22,
                alignment: alignment.textAlignment.horizontal
            ) {
                ForEach(clusters) { cluster in
                    KaraokeWord(cluster: cluster, time: time, fontSize: fontSize)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    private static var frameInterval: TimeInterval {
        if #available(iOS 18, *) { return 1 / 60 }
        return 1 / 24
    }
}

/// One visual word made of one or more timed syllables/letters.
private struct WordCluster: Identifiable {
    let id: Int
    let text: String
    let pieces: [LyricWord]

    var startTime: TimeInterval { pieces.first?.startTime ?? 0 }
    var endTime: TimeInterval {
        pieces.last?.endTime ?? ((pieces.last?.startTime ?? 0) + 0.5)
    }

    static func group(_ words: [LyricWord]) -> [WordCluster] {
        var groups: [WordCluster] = []
        var currentText = ""
        var currentPieces: [LyricWord] = []

        func flush() {
            let trimmed = currentText.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, !currentPieces.isEmpty else {
                currentText = ""
                currentPieces = []
                return
            }
            let refined = currentPieces.count == 1
                ? LyricsSyllables.letters(currentPieces)
                : currentPieces
            groups.append(WordCluster(id: groups.count, text: trimmed, pieces: refined))
            currentText = ""
            currentPieces = []
        }

        for word in words {
            let raw = word.text
            let startsWithSpace = raw.first?.isWhitespace == true
            let endsWithSpace = raw.last?.isWhitespace == true
            let trimmed = raw.trimmingCharacters(in: .whitespaces)

            if startsWithSpace { flush() }
            if !trimmed.isEmpty {
                currentText += trimmed
                currentPieces.append(LyricWord(
                    text: trimmed,
                    startTime: word.startTime,
                    endTime: word.endTime
                ))
            }
            if endsWithSpace { flush() }
        }
        flush()
        return groups
    }
}

/// One word: dimmed underneath, bright copy masked by a feathered wavefront,
/// lifting 2pt as it is sung and blooming gently on sustained notes.
private struct KaraokeWord: View {
    let cluster: WordCluster
    let time: TimeInterval
    let fontSize: Double

    /// Progress 0...1 across the word's weighted syllable pieces.
    private var progress: Double {
        let start = cluster.startTime
        let end = cluster.endTime
        if time <= start { return 0 }
        if time >= end { return 1 }

        let pieces = cluster.pieces
        guard pieces.count > 1 else {
            return (time - start) / max(end - start, 0.01)
        }

        let totalChars = max(1, pieces.reduce(0) { $0 + max(1, $1.text.count) })
        var passedChars: Double = 0
        for piece in pieces {
            let count = Double(max(1, piece.text.count))
            let pStart = piece.startTime
            let pEnd = piece.endTime ?? (pStart + 0.35)
            if time >= pEnd {
                passedChars += count
            } else if time > pStart {
                let frac = (time - pStart) / max(pEnd - pStart, 0.01)
                passedChars += count * frac
                break
            } else {
                break
            }
        }
        return min(1, max(0, passedChars / Double(totalChars)))
    }

    private var liftY: CGFloat {
        guard progress > 0, progress < 1 else { return 0 }
        return -2 * CGFloat(sin(progress * .pi))
    }

    private var glowAlpha: Double {
        let duration = cluster.endTime - cluster.startTime
        guard duration >= 0.42, progress > 0.05 else { return 0.16 }
        let peak = progress < 1 ? sin(progress * .pi) : 0.35
        return 0.18 + 0.34 * peak
    }

    var body: some View {
        let p = progress
        let feather = 0.14
        let solidEnd = max(0, min(1, p))
        let fadeEnd = max(solidEnd, min(1, p + feather))

        Text(cluster.text)
            .font(.system(size: fontSize, weight: .bold))
            .foregroundStyle(Color.white.opacity(0.36))
            .overlay {
                if p > 0 {
                    Text(cluster.text)
                        .font(.system(size: fontSize, weight: .bold))
                        .foregroundStyle(.white)
                        .mask {
                            if p >= 1 {
                                Color.white
                            } else {
                                LinearGradient(
                                    stops: [
                                        .init(color: .white, location: 0),
                                        .init(color: .white, location: max(0, solidEnd - 0.02)),
                                        .init(color: .clear, location: fadeEnd),
                                        .init(color: .clear, location: 1)
                                    ],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            }
                        }
                }
            }
            .fixedSize()
            .offset(y: liftY)
            .shadow(color: .white.opacity(Self.usesGlowShadow ? glowAlpha : 0), radius: 7)
    }

    private static var usesGlowShadow: Bool {
        if #available(iOS 18, *) { return true }
        return false
    }
}

/// Words flow left to right, drop to a new row when the width runs out, and
/// each row is placed by the lyric alignment.
private struct WrappingWordsLayout: Layout {
    var spacing: CGFloat
    var lineSpacing: CGFloat
    var alignment: HorizontalAlignment

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func rows(of subviews: Subviews, maxWidth: CGFloat) -> [Row] {
        var rows: [Row] = []
        var current = Row()

        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let gap = current.indices.isEmpty ? 0 : spacing
            // A single word wider than the row still gets its own row rather
            // than an empty one above it.
            if current.width + gap + size.width > maxWidth, !current.indices.isEmpty {
                rows.append(current)
                current = Row(indices: [index], width: size.width, height: size.height)
            } else {
                current.indices.append(index)
                current.width += gap + size.width
                current.height = max(current.height, size.height)
            }
        }

        if !current.indices.isEmpty { rows.append(current) }
        return rows
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        let rows = rows(of: subviews, maxWidth: maxWidth)
        let height = rows.reduce(0) { $0 + $1.height }
            + lineSpacing * CGFloat(max(rows.count - 1, 0))
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = rows(of: subviews, maxWidth: bounds.width)
        var y = bounds.minY

        for row in rows {
            var x: CGFloat
            switch alignment {
            case .center:
                x = bounds.minX + (bounds.width - row.width) / 2
            case .trailing:
                x = bounds.maxX - row.width
            default:
                x = bounds.minX
            }

            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(
                    at: CGPoint(x: x, y: y + (row.height - size.height) / 2),
                    proposal: ProposedViewSize(size)
                )
                x += size.width + spacing
            }

            y += row.height + lineSpacing
        }
    }
}
