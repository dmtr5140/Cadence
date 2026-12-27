//
//  ClassicSettingsView.swift
//  CadenceClassic
//

import SwiftUI
import SwiftyTube
import UniformTypeIdentifiers

struct ClassicSettingsView: View {
    @ObservedObject private var account = ClassicAccount.shared
    @ObservedObject private var settings = ClassicSettings.shared
    @ObservedObject private var library = ClassicLibraryStore.shared
    @ObservedObject private var canvasStore = ClassicCanvasStore.shared

    @State private var showYouTubeLogin = false
    @State private var showCookieImporter = false
    @State private var showSpotifyLogin = false
    @State private var manualCookie = ""
    @State private var showManualCookieAlert = false
    @State private var apiKeyDraft = ""
    @State private var modelDraft = ""
    @State private var baseURLDraft = ""
    @State private var cacheRefresh = UUID()

    var body: some View {
        NavigationView {
            Form {
                integrationsSection
                playbackSection
                visualsSection
                translationSection
                storageSection
                aboutSection
            }
            .navigationTitle("Settings")
            .onAppear(perform: syncTranslationFields)
            .onChange(of: settings.translationEngine) { _ in
                syncTranslationFields()
            }
            .sheet(isPresented: $showYouTubeLogin) {
                ClassicYouTubeLoginSheet()
            }
            .sheet(isPresented: $showSpotifyLogin) {
                ClassicSpotifyLoginSheet()
            }
            .fileImporter(
                isPresented: $showCookieImporter,
                allowedContentTypes: [.plainText, .data],
                allowsMultipleSelection: false
            ) { result in
                guard case .success(let urls) = result, let url = urls.first else { return }
                let scoped = url.startAccessingSecurityScopedResource()
                Task {
                    _ = await account.importCookiesFile(url: url)
                    if scoped { url.stopAccessingSecurityScopedResource() }
                }
            }
            .sheet(isPresented: $showManualCookieAlert) {
                spotifyManualSheet
            }
        }
        .navigationViewStyle(.stack)
    }

    private var integrationsSection: some View {
        Section(header: Text("Integrations & Sources")) {
            if account.isSignedIn {
                HStack {
                    Label("YouTube Music", systemImage: "checkmark.circle.fill")
                        .foregroundColor(.green)
                    Spacer()
                    Text(account.accountName.isEmpty ? "Connected" : account.accountName)
                        .foregroundColor(.secondary)
                }
                Button("Sign Out of YouTube") {
                    Task { await account.signOut() }
                }
                .foregroundColor(.red)
            } else {
                Button {
                    showYouTubeLogin = true
                } label: {
                    Label("Sign In to YouTube Music", systemImage: "person.crop.circle.badge.plus")
                }
                Button {
                    showCookieImporter = true
                } label: {
                    Label("Import cookies.txt", systemImage: "doc.badge.plus")
                }
            }

            if settings.isSpotifyConnected {
                HStack {
                    Label("Spotify Canvas", systemImage: "checkmark.circle.fill")
                        .foregroundColor(.green)
                    Spacer()
                    Text("Connected")
                        .foregroundColor(.secondary)
                }
                Button("Disconnect Spotify") {
                    settings.setSpotifyCookie("")
                }
                .foregroundColor(.red)
            } else {
                Button {
                    showSpotifyLogin = true
                } label: {
                    Label("Sign In to Spotify (Canvas)", systemImage: "sparkles.tv")
                }
                Button {
                    manualCookie = ""
                    showManualCookieAlert = true
                } label: {
                    Label("Paste Spotify sp_dc Cookie", systemImage: "key")
                }
            }
        }
    }

    private var playbackSection: some View {
        Section(header: Text("Playback & Audio")) {
            Picker("Audio Quality", selection: $settings.audioQuality) {
                ForEach(AudioQuality.allCases, id: \.self) { quality in
                    Text(qualityTitle(quality)).tag(quality)
                }
            }

            NavigationLink {
                ClassicEqualizerSheet(isSheet: false)
            } label: {
                HStack {
                    Text("Equalizer")
                    Spacer()
                    Text(settings.equalizerEnabled ? settings.equalizerPresetID.capitalized : "Off")
                        .foregroundColor(.secondary)
                }
            }
        }
    }

    private var visualsSection: some View {
        Section(header: Text("Player & Lyrics")) {
            Toggle("Canvas Background Video", isOn: $settings.showCanvas)
            Toggle("Auto Canvas Search", isOn: $settings.autoCanvas)
                .disabled(!settings.showCanvas)
            Toggle("Karaoke Word Highlight", isOn: $settings.lyricsKaraoke)
        }
    }

    private var translationSection: some View {
        Section(header: Text("Lyrics Translation")) {
            Picker("Provider", selection: $settings.translationEngine) {
                ForEach(ClassicTranslationEngine.allCases) { engine in
                    Text(engine.title).tag(engine)
                }
            }

            TextField("Target Language", text: $settings.translationTarget)
                .disableAutocorrection(true)

            TextField("Model", text: $modelDraft)
                .autocapitalization(.none)
                .disableAutocorrection(true)
                .onChange(of: modelDraft) { val in
                    settings.setTranslationModel(val, for: settings.translationEngine)
                }

            if settings.translationEngine == .openAI
                || settings.translationEngine == .openRouter
                || settings.translationEngine == .custom {
                TextField("Base URL", text: $baseURLDraft)
                    .autocapitalization(.none)
                    .disableAutocorrection(true)
                    .keyboardType(.URL)
                    .onChange(of: baseURLDraft) { val in
                        settings.setTranslationBaseURL(val, for: settings.translationEngine)
                    }
            }

            SecureField("API Key", text: $apiKeyDraft)
                .autocapitalization(.none)
                .disableAutocorrection(true)
                .onChange(of: apiKeyDraft) { val in
                    settings.setTranslationKey(val, for: settings.translationEngine)
                }
        }
    }

    private var storageSection: some View {
        Section(header: Text("Storage & Cache")) {
            HStack {
                Text("Offline Downloads")
                Spacer()
                Text(library.downloadedSizeText())
                    .foregroundColor(.secondary)
            }
            if !library.downloadedSongs.isEmpty {
                Button("Delete All Downloads") {
                    library.clearAllDownloads()
                    cacheRefresh = UUID()
                }
                .foregroundColor(.red)
            }

            HStack {
                Text("Canvas Video Cache")
                Spacer()
                Text(canvasStore.cacheSizeText())
                    .id(cacheRefresh)
                    .foregroundColor(.secondary)
            }
            Button("Clear Canvas Cache") {
                canvasStore.clearCache()
                cacheRefresh = UUID()
            }
        }
    }

    private var aboutSection: some View {
        Section(header: Text("About")) {
            HStack {
                Text("Version")
                Spacer()
                Text("Cadence Classic (iOS 15+)")
                    .foregroundColor(.secondary)
            }
        }
    }

    private var spotifyManualSheet: some View {
        NavigationView {
            Form {
                Section(footer: Text("Paste only the sp_dc cookie value from open.spotify.com.")) {
                    TextField("sp_dc value", text: $manualCookie)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                }
            }
            .navigationTitle("Spotify sp_dc")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { showManualCookieAlert = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        _ = settings.setSpotifyCookie(manualCookie)
                        showManualCookieAlert = false
                    }
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private func syncTranslationFields() {
        let engine = settings.translationEngine
        apiKeyDraft = settings.translationKey(for: engine)
        modelDraft = settings.translationModel(for: engine)
        baseURLDraft = settings.translationBaseURL(for: engine)
    }

    private func qualityTitle(_ quality: AudioQuality) -> String {
        switch quality {
        case .auto: return "Auto"
        case .low: return "Low"
        case .medium: return "Medium"
        case .high: return "High"
        }
    }
}
