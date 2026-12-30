//
//  CadenceApp.swift
//  Cadence
//

import Nuke
import SwiftUI
import WebKit

@main
struct CadenceApp: App {
    @UIApplicationDelegateAdaptor(QuickActionAppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase
    @State private var settings = SettingsStore.shared
    /// The Cadence Stats widget opens this month's recap.
    @State private var showsRecap = false

    init() {
        UserDefaults.standard.register(defaults: [LyricsState.karaokeEnabledKey: true])
        // Before anything reads a string: the in-app language choice.
        AppLanguage.applyStored()
        #if DEBUG
        GlyphScript.selfCheck()
        #endif
        SwiftyTubeLog.handler = { message, level in
            // Strip signed query parameters while keeping client/status diagnostics.
            let clean = message.replacingOccurrences(
                of: #"(https?://[^?\s]+)\?[^\s]+"#,
                with: "$1?...",
                options: .regularExpression
            )
            switch level {
            case .debug:
                if clean.contains("Selected") || clean.contains("validation") || clean.contains("Not playable") {
                    Log.player.debug("[SwiftyTube] \(clean)")
                }
            case .info: Log.player.info("[SwiftyTube] \(clean)")
            case .notice: Log.player.notice("[SwiftyTube] \(clean)")
            case .error: Log.player.error("[SwiftyTube] \(clean)")
            }
        }
        configureNuke()
        ensureDirectories()
        PlayerController.registerRemoteControlSupport()
        observePlaybackSettings()
        Task { await InnerTubeClient.cadenceShared.syncCadenceLocale() }
        Task { @MainActor in DiscordIntegration.shared.start() }
        Task { @MainActor in LastFMIntegration.shared.start() }
        Task { @MainActor in WidgetSync.shared.syncAll() }
        Self.removeRetiredServiceSignIn()
    }

    /// A new migration also covers sign-ins added after the old Spotify cleanup.
    private static func removeRetiredServiceSignIn() {
        let defaults = UserDefaults.standard
        let flag = "cleanup.retiredMusicServices.v1"
        guard !defaults.bool(forKey: flag), ServiceSessionStore.removeRetiredCredentials() else { return }

        let store = WKWebsiteDataStore.default()
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        let domains = ["vk.com", "vk.ru", "vkontakte.ru"]
        store.fetchDataRecords(ofTypes: types) { records in
            let retired = records.filter { record in
                let host = record.displayName.lowercased()
                return domains.contains { host == $0 || host.hasSuffix("." + $0) }
            }
            store.removeData(ofTypes: types, for: retired) {
                defaults.set(true, forKey: flag)
            }
        }
    }

    /// Re-applies mpv playback settings whenever the user changes the
    /// equalizer or the audio filters from any screen.
    private func observePlaybackSettings() {
        func register() {
            withObservationTracking {
                let settings = SettingsStore.shared
                _ = settings.equalizerEnabled
                _ = settings.equalizerGains
                _ = settings.audioNormalization
                _ = settings.gaplessPlayback
            } onChange: {
                Task { @MainActor in
                    PlayerController.shared.applyPlaybackSettings()
                    // onChange fires once; observe again for the next change.
                    register()
                }
            }
        }
        register()
    }

    var body: some Scene {
        WindowGroup {
            ProfileRoot()
                .preferredColorScheme(settings.preferredColorScheme)
                .tint(settings.accentColor)
                .environment(settings)
                .environment(SourceRegistry.shared)
                .environment(\.locale, settings.resolvedLocale)
                .environment(\.downloadManager, DownloadManager.shared)
                .recapStory(isPresented: $showsRecap, interval: RecapService.monthToDate())
                .onOpenURL(perform: openWidgetLink)
                .fullScreenCover(isPresented: Binding(
                    get: { !settings.hasCompletedOnboarding },
                    set: { isPresented in
                        if !isPresented {
                            settings.hasCompletedOnboarding = true
                        }
                    }
                )) {
                    WelcomeOnboardingView()
                        .environment(settings)
                        .environment(SourceRegistry.shared)
                }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                QuickAction.updateResumeItem()
                WidgetSync.shared.syncAll()
            }
        }
    }

    /// Links from the widgets: cadence://player, home or recap.
    /// cadence://open?url=<encoded link> comes from the share extension.
    private func openWidgetLink(_ url: URL) {
        guard url.scheme == WidgetLink.scheme || url.scheme == "woofmusic" else { return }
        switch url.host() {
        case "player": AppRouter.shared.expandPlayer()
        case "home":
            AppRouter.shared.collapsePlayer()
            AppRouter.shared.selectedTabIndex = 0
        case "recap": showsRecap = true
        case "open": MusicLinkOpener.openShowingProblem(MusicLink(openURL: url))
        default: break
        }
    }

    private func configureNuke() {
        let dataCache = try? DataCache(name: "com.trop.nuke")
        dataCache?.sizeLimit = 2 * 1024 * 1024 * 1024

        var config = ImagePipeline.Configuration()
        config.dataCache = dataCache
        config.imageCache = ImageCache(costLimit: 100 * 1024 * 1024)

        ImagePipeline.shared = ImagePipeline(configuration: config)
        CacheManager.applyLimits()
    }

    private func ensureDirectories() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        try? FileManager.default.createDirectory(at: docs.appendingPathComponent("Downloads"), withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: docs.appendingPathComponent("Player"), withIntermediateDirectories: true)
    }
}

/// Starts every tab over when another profile takes over.
private struct ProfileRoot: View {
    @State private var libraryFailedToOpen = false

    var body: some View {
        ContentView()
            .id(AccountState.shared.generation)
            .task(id: AccountState.shared.generation) {
                _ = DatabaseService.shared
                libraryFailedToOpen = DatabaseService.usesTemporaryStorage
            }
            .alert("Your library couldn't open", isPresented: $libraryFailedToOpen) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Changes you make now won't be saved. Close and reopen Cadence to try again.")
            }
    }
}
