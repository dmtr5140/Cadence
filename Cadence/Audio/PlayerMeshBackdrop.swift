//
//  PlayerMeshBackdrop.swift
//  Cadence
//
//  BitChord-style 4-blob radial mesh gradient: samples up to four swatches
//  from the cover, smears them into a luminous backdrop, and drifts smoothly
//  whenever the track changes before settling at rest to save battery.
//

import SwiftUI

struct PlayerMeshBackdrop: View {
    let colors: [Color]
    let trackKey: String?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drift: CGFloat = 0

    private static let anchors: [CGPoint] = [
        CGPoint(x: 0.20, y: 0.25),
        CGPoint(x: 0.80, y: 0.20),
        CGPoint(x: 0.75, y: 0.80),
        CGPoint(x: 0.25, y: 0.75)
    ]
    private static let speeds: [CGFloat] = [1, -0.7, 0.85, -1.15]
    private static let fallbackColors: [Color] = [
        Color(red: 0.23, green: 0.11, blue: 0.44),
        Color(red: 0.84, green: 0.43, blue: 0.47),
        Color(red: 0.17, green: 0.35, blue: 0.46),
        Color(red: 0.95, green: 0.68, blue: 0.48)
    ]

    private var slots: [Color] {
        var result: [Color] = []
        let source = colors.isEmpty ? Self.fallbackColors : colors
        for index in 0..<4 {
            let color = source[index % source.count]
            result.append(color.darkened(toLuminance: 0.26))
        }
        return result
    }

    private var baseColor: Color {
        (slots.first ?? Self.fallbackColors[0]).darkened(toLuminance: 0.08)
    }

    var body: some View {
        let activeSlots = slots
        ZStack {
            baseColor
            MeshBlobsCanvas(slots: activeSlots, drift: drift)
                .scaleEffect(1.3)
                .clipped()
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 1.4), value: colors)
        .onAppear { triggerDrift() }
        .onChange(of: trackKey) { _, _ in triggerDrift() }
    }

    private func triggerDrift() {
        guard !reduceMotion else {
            drift = 0
            return
        }
        if #available(iOS 18, *) {
            withAnimation(.easeInOut(duration: 8)) {
                drift += 1.9
            }
        } else {
            withAnimation(.easeInOut(duration: 1.6)) {
                drift += 0.9
            }
        }
    }

    fileprivate static func blobCenter(index: Int, size: CGSize, drift: CGFloat) -> CGPoint {
        let anchor = anchors[index]
        let angle = drift * speeds[index] + CGFloat(index) * 1.7
        let phaseY = drift * speeds[index] * 0.9 + CGFloat(index) * 2.3
        return CGPoint(
            x: (anchor.x + 0.16 * cos(angle)) * size.width,
            y: (anchor.y + 0.16 * sin(phaseY)) * size.height
        )
    }
}

private struct MeshBlobsCanvas: View, Animatable {
    let slots: [Color]
    var drift: CGFloat

    var animatableData: CGFloat {
        get { drift }
        set { drift = newValue }
    }

    var body: some View {
        Canvas { context, size in
            let maxDim = max(size.width, size.height)
            let radius = maxDim * 0.62
            for index in 0..<min(4, slots.count) {
                let color = slots[index]
                let center = PlayerMeshBackdrop.blobCenter(index: index, size: size, drift: drift)
                let stops = stride(from: 0, through: 6, by: 1).map { step -> Gradient.Stop in
                    let t = CGFloat(step) / 6
                    let smooth = t * t * t * (t * (t * 6 - 15) + 10)
                    return Gradient.Stop(color: color.opacity(0.65 * (1 - smooth)), location: t)
                }
                let gradient = Gradient(stops: stops)
                context.fill(
                    Path(ellipseIn: CGRect(
                        x: center.x - radius,
                        y: center.y - radius,
                        width: radius * 2,
                        height: radius * 2
                    )),
                    with: .radialGradient(
                        gradient,
                        center: center,
                        startRadius: 0,
                        endRadius: radius
                    )
                )
            }
        }
    }
}
