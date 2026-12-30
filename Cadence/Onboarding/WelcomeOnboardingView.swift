//
//  WelcomeOnboardingView.swift
//  Cadence
//
//  First-launch setup wizard for language, primary music source, theme,
//  accent color, and Home backdrop gradient. Can be re-opened from Settings.
//

import SwiftUI

struct WelcomeOnboardingView: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(SourceRegistry.self) private var registry
    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.dismiss) private var dismiss

    var onFinish: (() -> Void)?

    private enum Step: Int, CaseIterable {
        case language = 0
        case source = 1
        case appearance = 2
        case ready = 3
    }

    private struct BackdropPreset: Identifiable {
        let id: String
        let title: LocalizedStringKey
        let startHex: String
        let endHex: String
    }

    private static let backdropPresets: [BackdropPreset] = [
        BackdropPreset(id: "accent", title: "Accent Glow", startHex: "", endHex: ""),
        BackdropPreset(id: "midnight", title: "Midnight", startHex: "#1A2B5C", endHex: "#05070D"),
        BackdropPreset(id: "emerald", title: "Emerald", startHex: "#0F5132", endHex: "#040A06"),
        BackdropPreset(id: "crimson", title: "Crimson", startHex: "#6E1423", endHex: "#0A0405"),
        BackdropPreset(id: "violet", title: "Violet", startHex: "#4B1D70", endHex: "#08040E")
    ]

    @State private var step: Step = .language
    @State private var selectedSource: SourceID
    @State private var mixOtherSources: Bool
    @State private var selectedBackdropID: String
    @State private var isCustomGradient: Bool
    @State private var customStartColor: Color
    @State private var customEndColor: Color

    @State private var activeLoginAccount: ServiceAccount?
    @State private var showsYouTubeLogin = false
    @State private var authMessage: String?
    @State private var authRefreshToken = 0

    private let backgroundStore = HomeBackgroundStore.shared

    init(onFinish: (() -> Void)? = nil) {
        self.onFinish = onFinish
        let reg = SourceRegistry.shared
        let store = HomeBackgroundStore.shared
        let currentStart = store.startHex.uppercased()
        let currentEnd = store.endHex.uppercased()

        _selectedSource = State(initialValue: reg.primary)
        _mixOtherSources = State(initialValue: reg.mode == .mixed)

        if currentStart.isEmpty && currentEnd.isEmpty {
            _selectedBackdropID = State(initialValue: "accent")
            _isCustomGradient = State(initialValue: false)
        } else if let match = Self.backdropPresets.first(where: {
            $0.startHex.uppercased() == currentStart && $0.endHex.uppercased() == currentEnd
        }) {
            _selectedBackdropID = State(initialValue: match.id)
            _isCustomGradient = State(initialValue: false)
        } else {
            _selectedBackdropID = State(initialValue: "custom")
            _isCustomGradient = State(initialValue: true)
        }

        _customStartColor = State(initialValue: Color(hexString: currentStart) ?? SettingsStore.shared.accentColor)
        _customEndColor = State(initialValue: Color(hexString: currentEnd) ?? Color(hex: 0x05070D))
    }

    var body: some View {
        ZStack {
            ambientBackdrop
                .ignoresSafeArea()

            VStack(spacing: 0) {
                headerBar
                    .padding(.horizontal, 20)
                    .padding(.top, 12)
                    .padding(.bottom, 8)

                ScrollView(showsIndicators: false) {
                    VStack(spacing: 24) {
                        stepContent
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 16)
                    .padding(.bottom, 32)
                }

                footerBar
                    .padding(.horizontal, 20)
                    .padding(.top, 12)
                    .padding(.bottom, 16)
            }
        }
        .preferredColorScheme(settings.preferredColorScheme)
        .tint(settings.accentColor)
        .environment(\.locale, settings.resolvedLocale)
        .sheet(item: $activeLoginAccount, onDismiss: { authRefreshToken += 1 }) { account in
            ServiceLoginView(request: account.loginRequest) { outcome in
                let result = account.saveLoginOutcome(outcome)
                authMessage = result.message
                authRefreshToken += 1
            }
        }
        .sheet(isPresented: $showsYouTubeLogin, onDismiss: { authRefreshToken += 1 }) {
            NavigationStack {
                LoginWebView(model: AccountState.shared.loginModel)
                    .ignoresSafeArea()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Close") { showsYouTubeLogin = false }
                        }
                    }
            }
            .onChange(of: AccountState.shared.isLoggedIn) { _, loggedIn in
                if loggedIn {
                    showsYouTubeLogin = false
                    authRefreshToken += 1
                }
            }
        }
    }

    // MARK: - Ambient Backdrop

    private var ambientBackdrop: some View {
        ZStack {
            Color(.systemBackground)

            LinearGradient(
                colors: effectiveBackdropColors,
                startPoint: .top,
                endPoint: .bottom
            )
            .opacity(effectiveColorScheme == .dark ? 0.92 : 0.30)

            RadialGradient(
                colors: [
                    settings.accentColor.opacity(effectiveColorScheme == .dark ? 0.32 : 0.20),
                    .clear
                ],
                center: .top,
                startRadius: 20,
                endRadius: 420
            )
        }
        .animation(.easeInOut(duration: 0.35), value: settings.accentName)
        .animation(.easeInOut(duration: 0.35), value: selectedBackdropID)
        .animation(.easeInOut(duration: 0.35), value: settings.themeMode)
    }

    private var effectiveColorScheme: ColorScheme {
        settings.preferredColorScheme ?? systemScheme
    }

    private var effectiveBackdropColors: [Color] {
        if let start = Color(hexString: backgroundStore.startHex),
           let end = Color(hexString: backgroundStore.endHex) {
            return [start, end]
        }
        return [settings.accentColor.opacity(0.45), .clear]
    }

    // MARK: - Header & Footer

    private var headerBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                ForEach(Step.allCases, id: \.rawValue) { item in
                    Capsule()
                        .fill(item.rawValue <= step.rawValue ? settings.accentColor : Color.secondary.opacity(0.25))
                        .frame(height: 4)
                        .animation(.spring(response: 0.32, dampingFraction: 0.85), value: step)
                }
            }

            Button {
                finishOnboarding()
            } label: {
                Text("Skip")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.plain)
        }
    }

    private var footerBar: some View {
        HStack(spacing: 12) {
            if step != .language {
                Button {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.88)) {
                        if let previous = Step(rawValue: step.rawValue - 1) {
                            step = previous
                        }
                    }
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.headline.weight(.semibold))
                        .frame(width: 52, height: 52)
                        .background(.ultraThinMaterial, in: Circle())
                        .overlay(Circle().strokeBorder(.primary.opacity(0.1), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back")
            }

            Button {
                advanceStep()
            } label: {
                HStack(spacing: 8) {
                    Text(step == .ready ? LocalizedStringKey("Start Listening") : LocalizedStringKey("Continue"))
                        .font(.headline.weight(.semibold))
                    Image(systemName: step == .ready ? "play.fill" : "arrow.right")
                        .font(.subheadline.weight(.bold))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 52)
                .background(settings.accentColor.gradient, in: Capsule())
                .shadow(color: settings.accentColor.opacity(0.35), radius: 14, y: 6)
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private var stepContent: some View {
        switch step {
        case .language:
            languageStep
                .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity))
        case .source:
            sourceStep
                .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity))
        case .appearance:
            appearanceStep
                .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity))
        case .ready:
            readyStep
                .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity))
        }
    }

    // MARK: - Step 1: Welcome & Language

    private var languageStep: some View {
        VStack(spacing: 26) {
            ZStack {
                Circle()
                    .fill(settings.accentColor.opacity(0.16))
                    .frame(width: 118, height: 118)
                Circle()
                    .strokeBorder(settings.accentColor.opacity(0.35), lineWidth: 1.5)
                    .frame(width: 118, height: 118)
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(settings.accentColor.gradient)
                    .frame(width: 82, height: 82)
                    .shadow(color: settings.accentColor.opacity(0.42), radius: 18, y: 8)
                    .overlay {
                        Image(systemName: "waveform")
                            .font(.system(size: 36, weight: .bold))
                            .foregroundStyle(.white)
                    }
            }
            .padding(.top, 8)

            VStack(spacing: 10) {
                Text("Welcome to Cadence")
                    .font(.largeTitle.bold())
                    .multilineTextAlignment(.center)

                Text("Your music, your design. Choose your language, primary music catalogue, and theme in a few quick steps.")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("Interface Language")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                    .padding(.horizontal, 4)

                ForEach(AppLanguage.allCases) { language in
                    languageCard(for: language)
                }
            }
        }
    }

    private func languageCard(for language: AppLanguage) -> some View {
        let isSelected = settings.appLanguage == language

        return Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                AppLanguage.select(language)
            }
        } label: {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(isSelected ? settings.accentColor.opacity(0.18) : Color.secondary.opacity(0.12))
                        .frame(width: 42, height: 42)
                    Image(systemName: languageIcon(for: language))
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(isSelected ? settings.accentColor : .primary)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(language.title)
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Text(languageSubtitle(for: language))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isSelected ? settings.accentColor : .secondary.opacity(0.45))
            }
            .padding(14)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(isSelected ? settings.accentColor : Color.primary.opacity(0.08), lineWidth: isSelected ? 1.8 : 1)
            )
        }
        .buttonStyle(.plain)
    }

    private func languageIcon(for language: AppLanguage) -> String {
        switch language {
        case .system: return "iphone"
        case .english: return "character.book.closed"
        case .russian: return "character.bubble"
        }
    }

    private func languageSubtitle(for language: AppLanguage) -> LocalizedStringKey {
        switch language {
        case .system: return "Follows your iPhone language automatically"
        case .english: return "English interface across all tabs and player"
        case .russian: return "Русский интерфейс на всех экранах и в плеере"
        }
    }

    // MARK: - Step 2: Primary Source

    private var sourceStep: some View {
        VStack(spacing: 22) {
            VStack(spacing: 8) {
                Text("Choose Your Main Source")
                    .font(.title.bold())
                    .multilineTextAlignment(.center)

                Text("Determines your Home feed, Explore and top search results. You can also connect your account right here.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(spacing: 12) {
                ForEach(SourceID.allCases) { source in
                    sourceCard(for: source)
                }
            }
            .id(authRefreshToken)

            Toggle(isOn: $mixOtherSources) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Keep fallback sources in Search")
                        .font(.subheadline.weight(.medium))
                    Text("Searches YouTube Music alongside your main catalogue when a track is unavailable.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(14)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            )
            .onChange(of: mixOtherSources) { _, _ in
                applySourceSelection()
            }

            if let authMessage {
                Text(authMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
    }

    private func sourceCard(for source: SourceID) -> some View {
        let isSelected = selectedSource == source
        let badgeColor = sourceBrandColor(for: source)
        let isConnected = isSourceConnected(source)

        return HStack(spacing: 14) {
            Button {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                    selectedSource = source
                    applySourceSelection()
                }
            } label: {
                HStack(spacing: 14) {
                    Text(source.shortCode)
                        .font(.subheadline.bold())
                        .foregroundStyle(source == .yandex ? Color.black : Color.white)
                        .frame(width: 44, height: 44)
                        .background(badgeColor, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(source.title)
                                .font(.headline)
                                .foregroundStyle(.primary)
                            if isSelected {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.subheadline)
                                    .foregroundStyle(settings.accentColor)
                            }
                        }

                        Text(sourceDescription(for: source))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                openLogin(for: source)
            } label: {
                Text(isConnected ? LocalizedStringKey("Connected") : LocalizedStringKey("Sign In"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(isConnected ? Color.green : .white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(
                        isConnected ? Color.green.opacity(0.16) : settings.accentColor,
                        in: Capsule()
                    )
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(isSelected ? settings.accentColor : Color.primary.opacity(0.08), lineWidth: isSelected ? 2 : 1)
        )
    }

    private func sourceBrandColor(for source: SourceID) -> Color {
        switch source {
        case .youtube: return Color(hex: 0xFF0033)
        case .soundcloud: return Color(hex: 0xFF5500)
        case .yandex: return Color(hex: 0xFFCC00)
        }
    }

    private func sourceDescription(for source: SourceID) -> LocalizedStringKey {
        switch source {
        case .youtube: return "Full catalogue, mixes, Home & Explore right out of the box"
        case .yandex: return "My Wave, recommendations & library (audio requires Plus)"
        case .soundcloud: return "Indie releases, remixes, DJ sets & underground tracks"
        }
    }

    private func isSourceConnected(_ source: SourceID) -> Bool {
        switch source {
        case .youtube: return AccountState.shared.isLoggedIn
        case .soundcloud: return ServiceSessionStore.session(.soundcloud)?.isConnected == true
        case .yandex: return ServiceSessionStore.session(.yandex)?.isConnected == true
        }
    }

    private func openLogin(for source: SourceID) {
        authMessage = nil
        switch source {
        case .youtube:
            AccountState.shared.loginModel.isAddingAccount = AccountState.shared.isLoggedIn
            showsYouTubeLogin = true
        case .soundcloud:
            activeLoginAccount = .soundcloud
        case .yandex:
            activeLoginAccount = .yandex
        }
    }

    private func applySourceSelection() {
        registry.setEnabled(selectedSource, true)
        registry.setBase(selectedSource)
        if mixOtherSources {
            registry.setEnabled(.youtube, true)
            registry.mode = .mixed
        } else {
            registry.only = selectedSource
            registry.mode = .only
        }
    }

    // MARK: - Step 3: Theme, Accent & Home Gradient

    private var appearanceStep: some View {
        VStack(spacing: 20) {
            VStack(spacing: 8) {
                Text("Make It Yours")
                    .font(.title.bold())
                    .multilineTextAlignment(.center)

                Text("Pick your theme, accent color, and Home screen gradient with a live preview.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            homeMiniPreview

            VStack(alignment: .leading, spacing: 10) {
                Text("Theme")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)

                Picker("Theme Mode", selection: Bindable(settings).themeMode) {
                    ForEach(ThemeMode.allCases) { mode in
                        Text(LocalizedStringKey(mode.displayName)).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("Accent Color")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)

                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 6), spacing: 12) {
                    ForEach(AccentPreset.all) { preset in
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                settings.applyAccent(preset)
                            }
                        } label: {
                            ZStack {
                                Circle()
                                    .fill(preset.color)
                                    .frame(width: 36, height: 36)
                                if settings.accentName == preset.name {
                                    Circle()
                                        .strokeBorder(.white, lineWidth: 2.5)
                                        .frame(width: 36, height: 36)
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundStyle(.white)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(preset.name)
                    }
                }
                .padding(14)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("Home Gradient")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(Self.backdropPresets) { preset in
                            gradientPresetChip(preset)
                        }
                        customGradientChip
                    }
                    .padding(.vertical, 2)
                }

                if isCustomGradient {
                    VStack(spacing: 10) {
                        ColorPicker("Top", selection: $customStartColor, supportsOpacity: false)
                            .onChange(of: customStartColor) { _, newColor in
                                backgroundStore.style = .gradient
                                backgroundStore.startHex = newColor.hexString()
                                backgroundStore.save()
                            }
                        ColorPicker("Bottom", selection: $customEndColor, supportsOpacity: false)
                            .onChange(of: customEndColor) { _, newColor in
                                backgroundStore.style = .gradient
                                backgroundStore.endHex = newColor.hexString()
                                backgroundStore.save()
                            }
                    }
                    .padding(14)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            }
        }
    }

    private var homeMiniPreview: some View {
        let previewDark = effectiveColorScheme == .dark
        let baseSurface = previewDark ? Color(hex: 0x0C0D12) : Color(hex: 0xF5F6FA)
        let gradColors: [Color] = {
            if let s = Color(hexString: backgroundStore.startHex),
               let e = Color(hexString: backgroundStore.endHex) {
                return [s.opacity(previewDark ? 0.92 : 0.42), e.opacity(previewDark ? 0.92 : 0.20)]
            }
            return [settings.accentColor.opacity(previewDark ? 0.42 : 0.25), .clear]
        }()

        return ZStack(alignment: .bottom) {
            baseSurface
            LinearGradient(colors: gradColors, startPoint: .top, endPoint: .bottom)

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Cadence")
                            .font(.headline.bold())
                            .foregroundStyle(previewDark ? .white : .black)
                        Text(selectedSource.title)
                            .font(.caption2)
                            .foregroundStyle(previewDark ? .white.opacity(0.65) : .black.opacity(0.6))
                    }
                    Spacer()
                    Circle()
                        .fill(settings.accentColor)
                        .frame(width: 24, height: 24)
                        .overlay {
                            Image(systemName: "waveform")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.white)
                        }
                }

                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(settings.accentColor.opacity(0.24))
                        .frame(height: 52)
                        .overlay(alignment: .leading) {
                            HStack(spacing: 6) {
                                Image(systemName: "waveform.path")
                                    .font(.caption.bold())
                                    .foregroundStyle(settings.accentColor)
                                Text("Your Wave")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(previewDark ? .white : .black)
                            }
                            .padding(.horizontal, 10)
                        }

                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill((previewDark ? Color.white : Color.black).opacity(0.08))
                        .frame(width: 90, height: 52)
                }

                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(settings.accentColor.gradient)
                        .frame(width: 26, height: 26)
                        .overlay {
                            Image(systemName: "music.note")
                                .font(.caption2.bold())
                                .foregroundStyle(.white)
                        }
                    VStack(alignment: .leading, spacing: 2) {
                        Capsule()
                            .fill((previewDark ? Color.white : Color.black).opacity(0.75))
                            .frame(width: 86, height: 6)
                        Capsule()
                            .fill((previewDark ? Color.white : Color.black).opacity(0.35))
                            .frame(width: 54, height: 5)
                    }
                    Spacer()
                    Image(systemName: "play.fill")
                        .font(.caption)
                        .foregroundStyle(settings.accentColor)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(
                    (previewDark ? Color.white.opacity(0.10) : Color.white.opacity(0.78)),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
            }
            .padding(14)
        }
        .frame(height: 172)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
        )
    }

    private func gradientPresetChip(_ preset: BackdropPreset) -> some View {
        let isSelected = !isCustomGradient && selectedBackdropID == preset.id
        let topColor = Color(hexString: preset.startHex) ?? settings.accentColor.opacity(0.75)
        let bottomColor = Color(hexString: preset.endHex) ?? Color(hex: 0x0A0B10)

        return Button {
            withAnimation(.easeInOut(duration: 0.25)) {
                isCustomGradient = false
                selectedBackdropID = preset.id
                backgroundStore.style = .gradient
                backgroundStore.startHex = preset.startHex
                backgroundStore.endHex = preset.endHex
                backgroundStore.save()
            }
        } label: {
            VStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(LinearGradient(colors: [topColor, bottomColor], startPoint: .top, endPoint: .bottom))
                    .frame(width: 72, height: 48)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(isSelected ? settings.accentColor : Color.primary.opacity(0.15), lineWidth: isSelected ? 2.5 : 1)
                    )
                    .overlay {
                        if isSelected {
                            Image(systemName: "checkmark")
                                .font(.caption.bold())
                                .foregroundStyle(.white)
                                .shadow(radius: 2)
                        }
                    }

                Text(preset.title)
                    .font(.caption2.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? .primary : .secondary)
            }
        }
        .buttonStyle(.plain)
    }

    private var customGradientChip: some View {
        let isSelected = isCustomGradient

        return Button {
            withAnimation(.easeInOut(duration: 0.25)) {
                isCustomGradient = true
                selectedBackdropID = "custom"
                backgroundStore.style = .gradient
                backgroundStore.startHex = customStartColor.hexString()
                backgroundStore.endHex = customEndColor.hexString()
                backgroundStore.save()
            }
        } label: {
            VStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(LinearGradient(colors: [customStartColor, customEndColor], startPoint: .top, endPoint: .bottom))
                    .frame(width: 72, height: 48)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(isSelected ? settings.accentColor : Color.primary.opacity(0.15), lineWidth: isSelected ? 2.5 : 1)
                    )
                    .overlay {
                        Image(systemName: isSelected ? "checkmark" : "paintpalette.fill")
                            .font(.caption.bold())
                            .foregroundStyle(.white)
                            .shadow(radius: 2)
                    }

                Text("Custom")
                    .font(.caption2.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? .primary : .secondary)
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: - Step 4: Ready

    private var readyStep: some View {
        VStack(spacing: 24) {
            ZStack {
                Circle()
                    .fill(settings.accentColor.opacity(0.16))
                    .frame(width: 96, height: 96)
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 52))
                    .foregroundStyle(settings.accentColor.gradient)
            }
            .padding(.top, 8)

            VStack(spacing: 8) {
                Text("You’re All Set")
                    .font(.largeTitle.bold())
                    .multilineTextAlignment(.center)

                Text("Cadence is ready with your preferences. You can fine-tune everything anytime in Settings.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(spacing: 10) {
                summaryRow(icon: "character.bubble", title: "Language", value: settings.appLanguage.title)
                summaryRow(icon: "music.note.list", title: "Main Source", value: LocalizedStringKey(selectedSource.title))
                summaryRow(icon: "paintpalette", title: "Theme", value: LocalizedStringKey(settings.themeMode.displayName))
            }
            .padding(14)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            )

            VStack(alignment: .leading, spacing: 12) {
                featureHighlight(
                    icon: "quote.bubble.fill",
                    title: "Syllable Karaoke & Translations",
                    subtitle: "Live time-synced lyrics with instant translation right behind the player."
                )
                featureHighlight(
                    icon: "play.rectangle.on.rectangle.fill",
                    title: "Spotify & Apple Canvas",
                    subtitle: "Looping artwork visuals behind controls and lyrics, with Auto Canvas."
                )
                featureHighlight(
                    icon: "arrow.down.circle.fill",
                    title: "Ad-Free mpv Audio & Downloads",
                    subtitle: "Gapless playback, 10-band equalizer, and offline library support."
                )
            }
            .padding(16)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }

    private func summaryRow(icon: String, title: LocalizedStringKey, value: LocalizedStringKey) -> some View {
        HStack {
            Label(title, systemImage: icon)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
        }
    }

    private func featureHighlight(icon: String, title: LocalizedStringKey, subtitle: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(settings.accentColor)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Navigation

    private func advanceStep() {
        if step == .source {
            applySourceSelection()
        }
        if let next = Step(rawValue: step.rawValue + 1) {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.88)) {
                step = next
            }
        } else {
            finishOnboarding()
        }
    }

    private func finishOnboarding() {
        settings.hasCompletedOnboarding = true
        if let onFinish {
            onFinish()
        } else {
            dismiss()
        }
    }
}
