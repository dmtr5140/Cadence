//
// HomeBackground.swift
// Cadence
//
// What sits behind the Home feed. Apple Music keeps its home on a plain
// background, so this is off by default in everything but a very soft accent
// gradient; the listener can pick two colours or drop in a photo, which is
// blurred and dimmed until the cards still read.
//
// Only Home uses it. Other tabs keep the plain background, and the store keeps
// its own defaults so no other screen has to know about it.
//

import SwiftUI
import UIKit

@MainActor
@Observable
final class HomeBackgroundStore {
    static let shared = HomeBackgroundStore()

    enum Style: String, CaseIterable, Identifiable {
        case gradient
        case image
        var id: String { rawValue }
    }

    /// What the feed sits on.
    var style: Style = .gradient
    /// Custom gradient stops as `#RRGGBB`; empty means "follow the accent".
    var startHex: String = ""
    var endHex: String = ""
    /// The chosen photo, already decoded. Nil when none was picked.
    var image: UIImage?
    /// Bumped on every image change so the view refreshes.
    var imageToken: Int = 0

    private let defaults = UserDefaults.standard
    private let styleKey = "home.background.style"
    private let startKey = "home.background.start"
    private let endKey = "home.background.end"
    private let fileName = "wall.jpg"

    private init() {
        if let raw = defaults.string(forKey: styleKey), let saved = Style(rawValue: raw) {
            style = saved
        }
        startHex = defaults.string(forKey: startKey) ?? ""
        endHex = defaults.string(forKey: endKey) ?? ""
        image = Self.loadImage()
    }

    var hasImage: Bool { image != nil }

    /// Writes the three settings that live in the defaults.
    func save() {
        defaults.set(style.rawValue, forKey: styleKey)
        defaults.set(startHex, forKey: startKey)
        defaults.set(endHex, forKey: endKey)
    }

    func setImage(_ data: Data) {
        guard let decoded = UIImage(data: data) else { return }
        // Big photos are pointless behind a 40 pt blur and cost memory, so
        // they are scaled down once, here.
        let resized = Self.scaled(decoded, maxSide: 1600)
        let url = Self.directory.appendingPathComponent(fileName)
        try? FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
        if let jpeg = resized.jpegData(compressionQuality: 0.86) {
            try? jpeg.write(to: url, options: .atomic)
        }
        image = resized
        imageToken += 1
        style = .image
        save()
    }

    func clearImage() {
        try? FileManager.default.removeItem(at: Self.directory.appendingPathComponent(fileName))
        image = nil
        imageToken += 1
        if style == .image { style = .gradient; save() }
    }

    private static var directory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("HomeBackground", isDirectory: true)
    }

    private static func loadImage() -> UIImage? {
        let url = directory.appendingPathComponent("wall.jpg")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return UIImage(data: data)
    }

    private static func scaled(_ image: UIImage, maxSide: CGFloat) -> UIImage {
        let side = max(image.size.width, image.size.height)
        guard side > maxSide else { return image }
        let scale = maxSide / side
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        return UIGraphicsImageRenderer(size: size).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}

/// The gradient or the blurred photo behind the feed.
struct HomeBackground: View {
    @Environment(SettingsStore.self) private var settings
    private var store = HomeBackgroundStore.shared

    var body: some View {
        GeometryReader { geo in
            Group {
                if store.style == .image, let image = store.image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .blur(radius: 42, opaque: true)
                        .overlay(Color.black.opacity(0.42))
                        .clipped()
                } else {
                    LinearGradient(colors: stops, startPoint: .top, endPoint: .bottom)
                }
            }
            // Fades into the plain background at the bottom, so the last rows
            // of the feed are not sitting on a hard edge.
            .mask(
                LinearGradient(
                    stops: [
                        .init(color: .black, location: 0),
                        .init(color: .black, location: 0.62),
                        .init(color: .clear, location: 1)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
        }
        .allowsHitTesting(false)
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.35), value: store.imageToken)
    }

    /// Custom stops when the listener set them, otherwise a very quiet wash of
    /// the accent into the background.
    private var stops: [Color] {
        if let start = Color(hexString: store.startHex), let end = Color(hexString: store.endHex) {
            return [start, end]
        }
        return [settings.accentColor.opacity(0.34), Color.clear]
    }
}

extension Color {
    /// Parses `#RRGGBB`, `RRGGBB`, or an empty string as nil.
    init?(hexString: String) {
        var text = hexString.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6, let value = UInt32(text, radix: 16) else { return nil }
        self.init(hex: value)
    }

    /// `#RRGGBB` for the colour pickers, resolved against the current trait.
    func hexString() -> String {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        UIColor(self).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return String(
            format: "#%02X%02X%02X",
            Int((red * 255).rounded()),
            Int((green * 255).rounded()),
            Int((blue * 255).rounded())
        )
    }
}
