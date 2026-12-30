//
//  AppLanguage.swift
//  Cadence
//
//  The interface language, chosen inside the app.
//

import SwiftUI

/// iOS resolves the localization bundle once, at launch, from `AppleLanguages`.
/// Swapping the bundle under a running app is a hack that breaks SwiftUI's
/// string caching, so the picker stores the choice, writes `AppleLanguages`
/// for the next launch and says so plainly instead of pretending the screen
/// re-renders on the spot.
enum AppLanguage: String, CaseIterable, Identifiable {
    case system
    case english
    case russian

    var id: String { rawValue }

    /// The value written into `AppleLanguages`, or nil to follow the device.
    var code: String? {
        switch self {
        case .system: nil
        case .english: "en"
        case .russian: "ru"
        }
    }

    var title: LocalizedStringKey {
        switch self {
        case .system: "System"
        case .english: "English"
        case .russian: "Русский"
        }
    }

    /// The language on screen right now, as the bundle picked it.
    static var activeCode: String {
        let preferred = Locale.preferredLanguages.first ?? "en"
        return preferred.hasPrefix("ru") ? "ru" : "en"
    }

    static let key = "settings.appLanguage"

    static var stored: AppLanguage {
        guard let raw = UserDefaults.standard.string(forKey: key),
              let value = AppLanguage(rawValue: raw) else { return .system }
        return value
    }

    /// Call first thing at launch, before any view asks for a string.
    static func applyStored() {
        let defaults = UserDefaults.standard
        let stored = Self.stored
        guard let code = stored.code else {
            // Following the device: drop our override so iOS uses the system list.
            if defaults.object(forKey: key) != nil {
                defaults.removeObject(forKey: "AppleLanguages")
            }
            return
        }
        let current = defaults.stringArray(forKey: "AppleLanguages") ?? []
        if current.first != code {
            defaults.set([code], forKey: "AppleLanguages")
        }
    }

    static func select(_ language: AppLanguage) {
        let defaults = UserDefaults.standard
        defaults.set(language.rawValue, forKey: key)
        if let code = language.code {
            defaults.set([code], forKey: "AppleLanguages")
        } else {
            defaults.removeObject(forKey: "AppleLanguages")
        }
        SettingsStore.shared.appLanguage = language
    }
}

/// The picker: three rows, and a note that the choice lands on the next launch.
struct LanguageSection: View {
    @State private var selection: AppLanguage = .stored

    var body: some View {
        Section {
            Picker(selection: $selection) {
                ForEach(AppLanguage.allCases) { language in
                    Text(language.title).tag(language)
                }
            } label: {
                Label("Language", systemImage: "character.bubble")
            }
            .pickerStyle(.inline)
            .labelsHidden()
            .onChange(of: selection) { _, newValue in
                AppLanguage.select(newValue)
            }
        } header: {
            Text("Language")
        } footer: {
            Text("The lyrics, the player and every screen follow this choice. Reopen Cadence to apply it.")
        }
    }
}
