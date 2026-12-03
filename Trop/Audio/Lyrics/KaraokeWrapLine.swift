//
// KaraokeWrapLine.swift
// Cadence
//
// The line being sung, filled word by word.
//
// The first version handed SwiftUI one concatenated `Text` carrying a custom
// attribute per letter and let a `TextRenderer` paint it. The renderer is fast,
// but the concatenation loses the line's break opportunities: a long line then
// ran past the right edge instead of wrapping, and only looked right in
// landscape, where it fit. It also depended on the provider's word timing, so
// the bug came and went as the listener changed lyric sources.
//
// So the line is laid out here instead: one `Text` per word, in a wrapping
// layout of our own, each word filled by clipping a bright copy with a
// rectangle whose width follows the clock. Letters still light one after
// another — the clip runs across the word — and the line wraps like text.
//

import SwiftUI

struct KaraokeWrapLine: View {
    let words: [LyricWord]
    let offset: Double
    let fontSize: Double
    let alignment: LyricsAlignment

    private let np = NowPlaying.shared

    /// Timed words with something to show; a bare marker would leave a gap.
    private var shown: [LyricWord] {
        words.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: !np.isPlaying)) { _ in
            let time = playbackClock() + offset
            WrappingWordsLayout(
                spacing: fontSize * 0.26,
                lineSpacing: fontSize * 0.22,
                alignment: alignment.textAlignment.horizontal
            ) {
                ForEach(Array(shown.enumerated()), id: \.offset) { _, word in
                    KaraokeWord(word: word, time: time, fontSize: fontSize)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }
}

/// One word: dim underneath, bright on top, the bright copy clipped to the
/// sung share of the word.
private struct KaraokeWord: View {
    let word: LyricWord
    let time: TimeInterval
    let fontSize: Double

    /// 0 before the word, 1 after it, the share of it in between.
    private var progress: Double {
        let start = word.startTime
        // A last word with no closing tag fills over half a second, matching
        // how the plain karaoke line treated it.
        let end = word.endTime ?? (start + 0.5)
        guard end > start else { return time >= start ? 1 : 0 }
        if time <= start { return 0 }
        if time >= end { return 1 }
        return (time - start) / (end - start)
    }

    private var text: String {
        word.text.trimmingCharacters(in: .whitespaces)
    }

    var body: some View {
        let progress = self.progress
        Text(text)
            .font(.system(size: fontSize, weight: .bold))
            .foregroundStyle(Color.white.opacity(0.34))
            .overlay(alignment: .leading) {
                if progress > 0 {
                    GeometryReader { geo in
                        Text(text)
                            .font(.system(size: fontSize, weight: .bold))
                            .foregroundStyle(.white)
                            .fixedSize()
                            .frame(width: geo.size.width, height: geo.size.height, alignment: .leading)
                            .mask(alignment: .leading) {
                                Rectangle()
                                    .frame(width: geo.size.width * min(max(progress, 0), 1))
                            }
                    }
                }
            }
            .fixedSize()
            .shadow(color: .white.opacity(0.18), radius: 8)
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
