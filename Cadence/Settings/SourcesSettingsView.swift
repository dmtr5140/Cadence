//
// SourcesSettingsView.swift
//  Cadence
//
// Which catalogues are enabled and how to configure them.
//

import SwiftUI
import WebKit

struct SourcesSettingsView: View {
    @Environment(SourceRegistry.self) private var registry

    @State private var soundCloudID = SoundCloudSource.storedClientID ?? ""
    @State private var yandexToken = YandexSource.token ?? ""
    @State private var yandexStatus: String?
    @State private var isChecking = false
    @State private var spotifyCookie = SpotifyCanvasSettings.sessionCookie ?? ""
    @State private var spotifyConnected = SpotifyCanvasSettings.isConfigured
    @State private var spotifyCookieError = false
    @State private var showsSpotifyLogin = false

    var body: some View {
        @Bindable var registry = registry

        List {
            Section {
                NavigationLink {
                    SourcesSearchView()
                } label: {
                    Label("Search across sources", systemImage: "magnifyingglass")
                }

                NavigationLink {
                    ServiceAccountsView()
                } label: {
                    Label("Service Accounts", systemImage: "person.badge.key")
                }

                Picker("Mode", selection: $registry.mode) {
                    ForEach(SourceRegistry.Mode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }

                if registry.mode == .only {
                    Picker("Service", selection: $registry.only) {
                        ForEach(SourceID.allCases) { id in
                            Text(id.title).tag(id)
                        }
                    }
                }
            } header: {
                Text("Search")
            } footer: {
                Text("Mixed keeps the other enabled services in search. Only One uses just the selected catalogue.")
            }

            Section {
                if registry.mode == .mixed {
                    Picker("Base service", selection: Binding(
                        get: { registry.base },
                        set: { registry.setBase($0) }
                    )) {
                        ForEach(SourceID.allCases) { id in
                            Text(id.title).tag(id)
                        }
                    }
                } else {
                    LabeledContent("Base service", value: registry.primary.title)
                }
            } header: {
                Text("Base service")
            } footer: {
                Text("The base service supplies Home and Explore. If you pick SoundCloud or Yandex Music, YouTube Music can still appear below it in search.")
            }

            Section {
                Toggle(isOn: Binding(
                    get: { registry.isEnabled(.youtube) },
                    set: { registry.setEnabled(.youtube, $0) }
                )) {
                    Text("YouTube Music")
                }
                .disabled(!registry.canDisable(.youtube))
            } header: {
                Text("Built in")
            } footer: {
                Text("Turning off YouTube Music does not delete your library or downloads. Its online tracks won’t play while it is off.")
            }

            Section {
                Toggle(isOn: Binding(
                    get: { registry.isEnabled(.soundcloud) },
                    set: { registry.setEnabled(.soundcloud, $0) }
                )) {
                    Text("SoundCloud")
                }
                .disabled(!registry.canDisable(.soundcloud))

                if registry.isEnabled(.soundcloud) {
                    TextField("client_id (optional)", text: $soundCloudID)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onSubmit { SoundCloudSource.setClientID(soundCloudID) }

                    Button("Save and find client_id") {
                        Task {
                            SoundCloudSource.setClientID(soundCloudID)
                            if let id = try? await SoundCloudSource.clientID() {
                                await MainActor.run { soundCloudID = id }
                            }
                        }
                    }
                    .font(.footnote)
                }
            } header: {
                Text("SoundCloud")
            } footer: {
                Text("Public search and public tracks play directly. Go+ and rights-restricted tracks return an error — that is the service's limit, not the app's.")
            }

            Section {
                Toggle(isOn: Binding(
                    get: { registry.isEnabled(.yandex) },
                    set: { registry.setEnabled(.yandex, $0) }
                )) {
                    Text("Yandex Music")
                }
                .disabled(!registry.canDisable(.yandex))

                if registry.isEnabled(.yandex) {
                    SecureField("OAuth token", text: $yandexToken)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    HStack {
                        Button("Save token") {
                            yandexStatus = YandexSource.setToken(yandexToken)
                                ? nil : String(localized: "Could not save the session to Keychain.")
                        }
                        Spacer()
                        Button(isChecking ? "Checking…" : "Check") {
                            guard YandexSource.setToken(yandexToken) else {
                                yandexStatus = String(localized: "Could not save the session to Keychain.")
                                return
                            }
                            isChecking = true
                            Task {
                                defer { Task { @MainActor in isChecking = false } }
                                do {
                                    let status = try await YandexSource.accountStatus()
                                    await MainActor.run {
                                        yandexStatus = status.hasPlus
                                            ? String(localized: "\(status.name) · Plus active")
                                            : String(localized: "\(status.name) · no Plus, catalogue only")
                                    }
                                } catch {
                                    await MainActor.run { yandexStatus = error.localizedDescription }
                                }
                            }
                        }
                        .disabled(isChecking)
                    }
                    .font(.footnote)

                    if let yandexStatus {
                        Text(yandexStatus).font(.caption).foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Yandex Music")
            } footer: {
                Text("Yandex Plus is required. Without a subscription the service returns the catalogue and 30-second previews; the full stream is for subscribers only. The token stays on the device.")
            }

            Section {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Spotify")
                            .font(.body.weight(.medium))
                        Text(spotifyConnected ? "Connected" : "Not connected")
                            .font(.footnote)
                            .foregroundStyle(spotifyConnected ? Color.green : Color.gray)
                    }
                    Spacer()
                    if spotifyConnected {
                        Button("Sign Out", role: .destructive) { signOutSpotify() }
                            .buttonStyle(.bordered)
                    } else {
                        Button("Sign In to Spotify") {
                            spotifyCookieError = false
                            showsSpotifyLogin = true
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }

                DisclosureGroup("Paste cookie manually") {
                    SecureField("sp_dc cookie", text: $spotifyCookie)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("Save") {
                        let saved = SpotifyCanvasSettings.setSessionCookie(spotifyCookie)
                        spotifyCookieError = !saved
                        spotifyConnected = SpotifyCanvasSettings.isConfigured
                        if saved {
                            spotifyCookie = SpotifyCanvasSettings.sessionCookie ?? ""
                        }
                    }
                }

                if spotifyCookieError {
                    Text("Could not save the Spotify Canvas cookie.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Spotify Canvas")
            } footer: {
                Text("Optional. Sign in to Spotify or paste the sp_dc cookie from open.spotify.com, and Canvas plays Spotify's own clip for the track; tracks without one fall back to Apple's motion artwork.")
            }
        }
        .navigationTitle("Sources")
        .sheet(isPresented: $showsSpotifyLogin) {
            ServiceLoginView(request: spotifyLoginRequest) { outcome in
                guard let spDc = outcome.cookies["sp_dc"],
                      SpotifyCanvasSettings.setSessionCookie(spDc) else {
                    spotifyCookieError = true
                    return
                }
                spotifyCookie = spDc
                spotifyConnected = true
                spotifyCookieError = false
            }
        }
    }

    private var spotifyLoginRequest: ServiceLoginRequest {
        ServiceLoginRequest(
            title: String(localized: "Spotify"),
            startURL: URL(string: "https://accounts.spotify.com/en/login?continue=https%3A%2F%2Fopen.spotify.com%2F")!,
            finishHosts: ["open.spotify.com"],
            cookieHosts: ["spotify.com"],
            requiredCookie: "sp_dc",
            userAgent: ServiceUserAgents.desktop
        )
    }

    private func signOutSpotify() {
        _ = SpotifyCanvasSettings.setSessionCookie("")
        spotifyCookie = ""
        spotifyConnected = false
        spotifyCookieError = false
        let store = WKWebsiteDataStore.default().httpCookieStore
        store.getAllCookies { cookies in
            for cookie in cookies where cookie.domain.contains("spotify.com") {
                store.delete(cookie)
            }
        }
    }
}
