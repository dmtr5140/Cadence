//
//  LyricsView.swift
//  Cadence
//
//  Created by 686udjie on 16/07/2026.
//

import SwiftUI
import Translation

struct LyricsView: View {
    /// Point size of a lyric line.
    static let lineFontSize: Double = 36
    private let np = NowPlaying.shared
    private let player = PlayerController.shared
    @Environment(SettingsStore.self) private var settings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @Binding var showLyrics: Bool
    /// Drawn inside the player, not as a sheet on top of it: then the
    /// player owns the header and this view is only the words.
    var embedded = false
    /// BitChord-style: tells the player to tuck/reveal transport controls
    /// while the user reads or taps lyrics.
    var onControlsVisibilityChange: ((Bool) -> Void)? = nil
    @AppStorage(LyricsState.karaokeEnabledKey) private var karaokeEnabled = true

    @State private var lines: [LyricLine] = []
    @State private var isLoading = true
    @State private var activeIndex: Int = 0
    @State private var instrumentalGaps: [InstrumentalGap] = []
    @State private var romanizedLines: [String?] = []
    /// On-device translations, per line, filled by the 文A button.
    @State private var aiTranslations: [UUID: String] = [:]
    @State private var appleTranslationTrigger = 0
    @State private var isTranslating = false
    @State private var translationFailed = false
    /// The search-for-lyrics sheet opened by the magnifier.
    @State private var searchSheet = false

    struct InstrumentalGap {
        let afterIndex: Int
        let start: TimeInterval
        let end: TimeInterval
    }

    // MARK: - Auto-scroll & Re-sync

    @State private var isAutoScrollEnabled = true
    @State private var userHasScrolled = false
    @State private var hasPositionedInitialLyrics = false
    @State private var scrollProxy: ScrollViewProxy?
    @State private var loadGeneration = 0

    /// Karaoke runs on every synced line whenever karaoke is enabled (exact
    /// syllables when available, smooth estimated sweep for line-synced LRC).
    private var isKaraoke: Bool { karaokeEnabled && lines.contains { $0.startTime != nil } }

    /// Bumped on each karaoke start; the lines cascade in from below.
    @State private var cascadeTrigger = 0
    /// Karaoke started before the lines loaded: they cascade when they arrive.
    @State private var cascadePending = false
    /// The long-pressed line the share card composer opens with.
    @State private var shareCardLine: LyricLine?
    /// 0 → 1 on every entrance: the visible lines blur in and rise, staggered.
    @State private var entranceProgress: Double = 0
    /// Fades the whole list out and back in when the track changes.
    @State private var trackFade: Double = 1

    var body: some View {
        VStack(spacing: 0) {
            if !embedded { headerBar }

            lyricsBody
                .layoutPriority(1)

            // Under the words, not floating on top of them: the row used to
            // cover the last visible lines.
            translationButtons
        }
        .background { LyricsTimeTracker(onTimeChange: updateActiveLine) }
        .onAppear {
            runEntrance()
        }
        .onChange(of: np.videoId) { _, _ in
            guard !reduceMotion else { return }
            withAnimation(.easeOut(duration: 0.16)) { trackFade = 0 }
            Task {
                try? await Task.sleep(for: .milliseconds(170))
                runEntrance()
                withAnimation(.smooth(duration: 0.42)) { trackFade = 1 }
            }
        }
        .onChange(of: karaokeEnabled) { _, _ in karaokeDidChange() }
        .onChange(of: lines.isEmpty) { _, isEmpty in
            guard !isEmpty, cascadePending else { return }
            cascadePending = false
            cascadeTrigger += 1
        }
        .task(id: np.videoId) { await loadLyrics() }
        .modifier(AppleTranslationSupport(
            trigger: appleTranslationTrigger,
            videoId: np.videoId ?? "",
            lines: lines,
            aiTranslations: $aiTranslations,
            isTranslating: $isTranslating,
            translationFailed: $translationFailed
        ))
        .onChange(of: lines.count) { _, _ in
            // A cached translation costs nothing, so show it without a tap.
            if aiTranslations.isEmpty,
               let cached = LyricsTranslation.cached(videoId: np.videoId ?? "", lines: lines) {
                aiTranslations = cached
            }
        }
        .onChange(of: LyricsOffset.effective(for: np.videoId)) { _, _ in updateActiveLine() }
        .onChange(of: settings.romanizeCurrentTrack) { _, _ in
            Task { await rebuildRomanization() }
        }
        .onChange(of: LyricsState.shared.refreshToken) { _, _ in
            Task { await loadLyrics() }
        }
        .sheet(isPresented: $searchSheet) {
            SearchLyricsSheet(
                videoId: np.videoId ?? "",
                defaultTitle: np.title,
                defaultArtist: np.displayArtist,
                duration: np.duration
            )
        }
        .sheet(item: $shareCardLine) { line in
            LyricShareComposer(videoId: np.videoId ?? "", lines: lines, initialLineID: line.id)
        }
    }

    /// Karaoke turned on (menu toggle, word-timed lyrics arriving, or the
    /// panel opening with it on) or off. Closing the panel removes this view,
    /// so closing from karaoke shows no goodbye.
    private func karaokeDidChange() {
        guard !reduceMotion else { return }
        LyricsState.shared.karaokeGreetingIsOn = isKaraoke
        LyricsState.shared.karaokeGreeting += 1
        if !isKaraoke {
            cascadePending = false
        } else if lines.isEmpty {
            cascadePending = true
        } else {
            cascadeTrigger += 1
        }
    }

    // MARK: - Translation

    /// Two round buttons, the way Apple Music puts them: a globe that shows or
    /// hides the translation, and 文A for translating the song on the phone.
    private var translationButtons: some View {
        HStack {
            // Left: look the words up elsewhere. The translation toggle moved
            // into the single button on the right.
            Button {
                searchSheet = true
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 44, height: 44)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Search the lyrics")

            Spacer()

            Button {
                if settings.showLyricsTranslation {
                    settings.showLyricsTranslation = false
                } else {
                    startTranslation()
                }
            } label: {
                Group {
                    if isTranslating {
                        ProgressView().tint(.white)
                    } else {
                        Text("文A").font(.system(size: 15, weight: .semibold))
                    }
                }
                .frame(width: 44, height: 44)
                .background(.ultraThinMaterial, in: Circle())
                .background(
                    Circle().fill(.white.opacity(settings.showLyricsTranslation ? 0.22 : 0))
                )
            }
            .buttonStyle(.plain)
            .accessibilityLabel(settings.showLyricsTranslation ? "Hide the translation" : "Translate the lyrics")
        }
        .foregroundStyle(translationFailed ? Color.orange : Color.white)
        .padding(.horizontal, 24)
        .padding(.bottom, 12)
    }

    private func startTranslation() {
        guard !lines.isEmpty else { return }
        settings.showLyricsTranslation = true
        if let cached = LyricsTranslation.cached(videoId: np.videoId ?? "", lines: lines) {
            aiTranslations = cached
            return
        }
        // Apple's engine is driven by the Translation framework (iOS 18+), which
        // needs a configuration and a session; every other engine is one HTTP call.
        if TranslationSettings.engine == .apple {
            if #available(iOS 18, *) {
                appleTranslationTrigger += 1
            } else {
                translationFailed = true
            }
        } else {
            Task { await translateWithEngine() }
        }
    }

    /// Translates through the engine picked in Settings: OpenAI, OpenRouter,
    /// Gemini, Claude or an OpenAI-compatible host of the listener's own.
    @MainActor
    private func translateWithEngine() async {
        let videoId = np.videoId ?? ""
        let texts = lines.map { $0.text }
        guard texts.contains(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else { return }

        isTranslating = true
        translationFailed = false
        defer { isTranslating = false }

        do {
            let translated = try await AITranslator.translate(
                lines: texts,
                to: TranslationSettings.targetName
            )
            var map: [UUID: String] = [:]
            for (index, text) in translated.enumerated() where lines.indices.contains(index) {
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }
                map[lines[index].id] = trimmed
            }
            guard !map.isEmpty else {
                translationFailed = true
                return
            }
            aiTranslations = map
            LyricsTranslation.save(map, videoId: videoId, lines: lines)
        } catch {
            translationFailed = true
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 10) {
            if !isKaraoke {
                // Apple Music puts the sleeve and the track here, small and
                // quiet: the lyrics are the screen, not a titled panel.
                Group {
                    if let image = np.thumbnailImage {
                        image.resizable().scaledToFill()
                    } else {
                        Color.white.opacity(0.12)
                    }
                }
                .frame(width: 40, height: 40)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

                VStack(alignment: .leading, spacing: 1) {
                    Text(np.title)
                        .font(.system(size: 15, weight: .semibold))
                        .lineLimit(1)
                    Text(np.displayArtist)
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.6))
                        .lineLimit(1)
                }
                .frame(maxWidth: 190, alignment: .leading)
            }
            Spacer(minLength: 8)
            LyricsOptionsMenu {
                Image(systemName: "ellipsis")
                    .font(.body.weight(.semibold))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                    .accessibilityLabel("Lyrics options")
            }
            Button { showLyrics = false } label: {
                Image(systemName: "xmark")
                    .font(.body.weight(.semibold))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(IconPressStyle(disc: .white, motion: .deflate))
            .accessibilityLabel("Close lyrics")
        }
        .foregroundStyle(.white)
        .padding(.leading, 20)
        .padding(.trailing, 8)
        .padding(.top, 8)
    }

    // MARK: - Lyrics Body

    private var lyricsBody: some View {
        Group {
            if isLoading {
                ProgressView()
                    .tint(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if lines.isEmpty {
                ContentUnavailableView("No Lyrics", systemImage: "text.alignleft",
                                       description: Text("Lyrics are unavailable for this song."))
                    .foregroundStyle(.white)
            } else {
                lyricsContentView
                    .opacity(trackFade)
            }
        }
    }

    // MARK: - Lyrics Content

    private var lyricsContentView: some View {
        let fontSize = Self.lineFontSize
        return ZStack(alignment: .bottom) {
            GeometryReader { geo in
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: settings.lyricsAlignment.textAlignment.horizontal, spacing: 22) {
                            Spacer().frame(height: geo.size.height * 0.36)

                            if !isKaraoke, let provider = LyricsState.shared.providerName {
                                Text("Lyrics from \(provider)")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.white.opacity(0.6))
                                    .frame(maxWidth: .infinity, alignment: settings.lyricsAlignment.textAlignment)
                                    .padding(.horizontal, 24)
                            }

                            ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                                lyricsLineRow(index: index, line: line, fontSize: fontSize)
                                    .id(line.id)
                            }

                            Spacer().frame(height: geo.size.height * 0.42)
                        }
                        // The rows must take the scroll view's width, not
                        // their ideal one: a long line otherwise spills past
                        // the right edge instead of wrapping.
                        .frame(width: geo.size.width)
                        .padding(.vertical, 8)
                    }
                    .frame(width: geo.size.width)
                    .clipped()
                    .scrollIndicators(.hidden)
                    .mask {
                        VStack(spacing: 0) {
                            LinearGradient(colors: [.clear, .white], startPoint: .top, endPoint: .bottom)
                                .frame(height: 44)
                            Color.white
                            LinearGradient(colors: [.white, .clear], startPoint: .top, endPoint: .bottom)
                                .frame(height: 64)
                        }
                    }
                    .modifier(LyricsScrollDragTracker(onDrag: {
                        pauseAutoScroll()
                        onControlsVisibilityChange?(false)
                    }))
                    .onTapGesture {
                        onControlsVisibilityChange?(true)
                    }
                    .onAppear {
                        scrollProxy = proxy
                        positionInitialLyrics()
                    }
                    .onChange(of: activeIndex) { _, newIndex in
                        guard lines.indices.contains(newIndex) else { return }
                        if isAutoScrollEnabled && !userHasScrolled {
                            if hasPositionedInitialLyrics {
                                scrollToActive()
                            } else {
                                positionInitialLyrics()
                            }
                        }
                    }
                }
            }

            if userHasScrolled && !lines.isEmpty {
                resyncButton
            }
        }
    }

    // MARK: - Re-sync Button

    private var resyncButton: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.3)) {
                userHasScrolled = false
                isAutoScrollEnabled = true
            }
            scrollToActive()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.subheadline.weight(.semibold))
                Text("Re-sync")
                    .font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Capsule().fill(.white.opacity(0.15)))
        }
        .transition(.move(edge: .bottom).combined(with: .opacity))
        .padding(.horizontal, 24)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, alignment: .center)
    }

    // MARK: - Scrolling

    private func pauseAutoScroll() {
        withAnimation(.easeInOut(duration: 0.3)) {
            isAutoScrollEnabled = false
            userHasScrolled = true
        }
    }

    private func resumeAutoScroll() {
        isAutoScrollEnabled = true
        userHasScrolled = false
        onControlsVisibilityChange?(true)
        scrollToActive()
    }

    /// Centers the active line via the proxy only — writing the
    /// scrollPosition binding here would top-align the line and fight the
    /// center anchor.
    /// Jumps without animation to the current line the first time lyrics show.
    private func positionInitialLyrics() {
        guard lines.indices.contains(activeIndex) else { return }
        scrollProxy?.scrollTo(lines[activeIndex].id, anchor: .center)
        hasPositionedInitialLyrics = true
    }

    private func scrollToActive() {
        guard lines.indices.contains(activeIndex) else { return }
        let targetID = lines[activeIndex].id
        // A spring, not a linear curve: Apple Music lets the list settle with
        // a little weight instead of gliding at a constant speed.
        withAnimation(.spring(response: 0.55, dampingFraction: 0.9)) {
            scrollProxy?.scrollTo(targetID, anchor: .center)
        }
    }

    // MARK: - Distance-based Opacity & Scale (Metrolist-style)

    private func opacityForDistance(_ distance: Int) -> Double {
        switch distance {
        case 0: return 1
        case 1: return 0.4
        case 2: return 0.22
        default: return 0.11
        }
    }

    private func scaleForDistance(_ distance: Int) -> CGFloat {
        switch distance {
        case 0: return 1
        case 1: return 0.96
        default: return 0.92
        }
    }

    // MARK: - Entrance & track change

    /// Lines further than this from the active one never blur: they are off
    /// screen, and a blur layer per row is not free.
    private static let entranceRadius = 14

    /// Runs the blur-in: rows start out of focus and slightly low, then settle.
    private func runEntrance() {
        guard !reduceMotion else {
            entranceProgress = 1
            return
        }
        entranceProgress = 0
        withAnimation(.smooth(duration: 0.7)) { entranceProgress = 1 }
    }

    /// Staggered from the active line outwards, the way rows arrive on screen.
    private func entranceDelay(for index: Int) -> Double {
        Double(min(abs(index - activeIndex), Self.entranceRadius)) * 0.03
    }

    private func entranceBlur(for index: Int) -> CGFloat {
        guard abs(index - activeIndex) <= Self.entranceRadius else { return 0 }
        return CGFloat((1 - entranceProgress) * 9)
    }

    private func entranceRise(for index: Int) -> CGFloat {
        guard abs(index - activeIndex) <= Self.entranceRadius else { return 0 }
        return CGFloat((1 - entranceProgress) * 7)
    }

    // MARK: - Interval Indicator (instrumental gaps)

    private func effectiveAlignment(for line: LyricLine) -> LyricsAlignment {
        guard line.isOppositeVoice else { return settings.lyricsAlignment }
        switch settings.lyricsAlignment {
        case .left: return .right
        case .right: return .left
        case .center: return .center
        }
    }

    private func depthBlur(for distance: Int) -> CGFloat {
        guard distance > 0, distance <= 6 else { return 0 }
        return min(CGFloat(distance) * 0.85, 3.2)
    }

    /// A lyric line plus its interval ring, which only exists in the hierarchy
    /// while playback is actually inside the gap.
    private func lyricsLineRow(index: Int, line: LyricLine, fontSize: Double) -> some View {
        let distance = abs(index - activeIndex)
        let gap = settings.showIntervalIndicator ? instrumentalGaps.last(where: { $0.afterIndex == index }) : nil
        let romanized = romanization(for: index)
        let rowAlignment = effectiveAlignment(for: line)
        let activeWords: [LyricWord]? = {
            guard isKaraoke, index == activeIndex else { return nil }
            if let exact = line.words { return exact }
            guard let start = line.startTime else { return nil }
            let nextStart = index + 1 < lines.count ? lines[index + 1].startTime : nil
            let estimatedEnd = start + min(7, max(1.8, Double(line.text.count) * 0.085))
            let end = nextStart.map { min(max(start + 0.6, $0 - 0.12), estimatedEnd + 1.5) } ?? estimatedEnd
            return LyricsSyllables.fallbackWords(text: line.text, startTime: start, endTime: end)
        }()
        // From three lines above the current one down, about the visible window.
        let cascadeDelay = Double(min(max(index - activeIndex + 3, 0), 9)) * 0.08
        let wag: Double = index.isMultiple(of: 2) ? 3 : -3

        return VStack(spacing: 0) {
            LyricsLineView(
                text: line.text,
                isActive: index == activeIndex,
                alignment: rowAlignment,
                fontSize: fontSize,
                lineOpacity: index == activeIndex ? 1 : opacityForDistance(distance),
                lineScale: index == activeIndex ? 1 : scaleForDistance(distance),
                translatedText: settings.showLyricsTranslation ? (line.translation ?? aiTranslations[line.id]) : nil,
                romanizedText: romanized,
                background: line.background,
                karaokeWords: activeWords,
                isKaraoke: isKaraoke,
                lyricsOffset: LyricsOffset.effective(for: np.videoId),
                onTap: {
                    onControlsVisibilityChange?(true)
                    if let t = line.startTime {
                        player.seek(to: t)
                        resumeAutoScroll()
                    }
                }
            )
            // Depth of field only on nearby visible rows to keep GPU cost low.
            .animation(.smooth(duration: 0.48), value: index == activeIndex)
            .modifier(LegacySafeLyricsEffectsModifier(
                depthBlur: Self.supportsPerLineBlur ? depthBlur(for: distance) : 0,
                entranceBlur: Self.supportsPerLineBlur ? entranceBlur(for: index) : 0,
                entranceRise: entranceRise(for: index),
                entranceDelay: entranceDelay(for: index),
                entranceProgress: entranceProgress,
                activeIndex: activeIndex,
                cascadeTrigger: cascadeTrigger,
                cascadeDelay: cascadeDelay,
                wag: wag,
                supportsCascade: Self.supportsPerLineBlur
            ))
            .contextMenu {
                Button("Share Card", systemImage: "quote.bubble") { shareCardLine = line }
                Button("Copy Line", systemImage: "doc.on.doc") { UIPasteboard.general.string = line.text }
            } preview: {
                // The lyrics sit on the player's colours, so the lifted line brings its own background.
                Text(line.text)
                    .font(.title3.bold())
                    .fixedSize(horizontal: false, vertical: true)
                    .padding()
                    .frame(width: 320, alignment: .leading)
                    .background(Color(.systemBackground))
            }

            if let gap {
                InstrumentalGapRing(
                    gap: gap,
                    offset: LyricsOffset.effective(for: np.videoId),
                    color: intervalIndicatorColor
                )
            }
        }
    }

    private static var supportsPerLineBlur: Bool {
        if #available(iOS 18, *) { return true }
        return false
    }

    /// Metrolist's expressiveAccent: white on dynamic (album art) backgrounds,
    /// the accent color on solid ones.
    private var intervalIndicatorColor: Color {
        switch settings.playerBackgroundStyle {
        case .solid: return settings.accentColor
        case .dynamic: return .white
        }
    }

    /// The romanized variant for a line, when the toggle is on and one exists.
    private func romanization(for index: Int) -> String? {
        guard settings.romanizeCurrentTrack,
              romanizedLines.indices.contains(index) else { return nil }
        return romanizedLines[index]
    }

    /// Blank / ♪-only timestamped lines declare instrumental spans.
    private static func isInstrumentalMarker(_ line: LyricLine) -> Bool {
        line.text.trimmingCharacters(in: CharacterSet(charactersIn: "♪*· "))
            .isEmpty
    }

    /// Mirrors Metrolist's updateMergedList: an interval ring is created only
    /// from positive evidence — a blank interlude marker whose timestamp says
    /// the words already ended. Nothing is estimated, so the ring never shows
    /// over actual singing.
    private func detectGaps(in all: [LyricLine]) -> [InstrumentalGap] {
        var displayIndices = [Int?](repeating: nil, count: all.count)
        var displayCount = 0
        for (i, line) in all.enumerated() where !Self.isInstrumentalMarker(line) {
            displayIndices[i] = displayCount
            displayCount += 1
        }

        var gaps: [InstrumentalGap] = []
        for (i, marker) in all.enumerated() {
            guard Self.isInstrumentalMarker(marker), let gapStart = marker.startTime else { continue }

            // Attach to the nearest preceding vocal line; intro markers have none.
            var afterIndex: Int?
            var j = i - 1
            while j >= 0, afterIndex == nil {
                afterIndex = displayIndices[j]
                j -= 1
            }
            guard let afterIndex else { continue }

            // The break ends when the next lyrics start.
            var nextStart: TimeInterval?
            var k = i + 1
            while k < all.count, nextStart == nil {
                nextStart = all[k].startTime
                k += 1
            }
            guard let gapEnd = nextStart, gapEnd - gapStart > 4 else { continue }

            gaps.append(InstrumentalGap(afterIndex: afterIndex, start: gapStart, end: gapEnd))
        }

        // Second pass: no marker at all, the words simply stop. A break longer
        // than `autoGapThreshold` gets the same ring, so an ordinary rip with
        // bare silences reads as waiting instead of a stalled screen.
        var taken = Set(gaps.map(\.afterIndex))
        var previous: (index: Int, end: TimeInterval)?
        for (i, line) in all.enumerated() {
            guard !Self.isInstrumentalMarker(line), let start = line.startTime else { continue }
            if let previous, !taken.contains(previous.index), start - previous.end > Self.autoGapThreshold {
                gaps.append(InstrumentalGap(afterIndex: previous.index, start: previous.end, end: start))
                taken.insert(previous.index)
            }
            previous = (displayIndices[i] ?? 0, Self.endOfSinging(line))
        }
        return gaps.sorted { $0.afterIndex < $1.afterIndex }
    }

    /// A break long enough to be felt as waiting, not as one line's tail.
    private static let autoGapThreshold: TimeInterval = 5.5

    /// When the line stops being sung. Word timings are exact; without them
    /// the estimate leans long on purpose, so the ring never lands on a voice.
    private static func endOfSinging(_ line: LyricLine) -> TimeInterval {
        guard let start = line.startTime else { return 0 }
        if let last = line.words?.last?.endTime { return max(start, last) }
        let characters = Double(line.text.count)
        return start + min(7, max(1.6, characters * 0.09))
    }

    // MARK: - Romanization

    /// Transliterates lines off the main actor when the toggle is on.
    private func rebuildRomanization() async {
        guard settings.romanizeCurrentTrack, !lines.isEmpty else {
            romanizedLines = []
            return
        }
        let generation = loadGeneration
        let texts = lines.map(\.text)
        let romanized = await Task.detached(priority: .userInitiated) {
            texts.map { LyricsRomanizer.romanize($0) }
        }.value
        // A newer song may have loaded while this ran.
        guard generation == loadGeneration else { return }
        romanizedLines = romanized
    }

    // MARK: - Data

    private func loadLyrics() async {
        // Song changes and refreshes can overlap; only the newest load
        // may write results or clear the loading state.
        loadGeneration += 1
        let generation = loadGeneration
        isLoading = true
        defer { if generation == loadGeneration { isLoading = false } }
        guard let videoId = np.videoId else {
            lines = []
            LyricsState.shared.hasWordTiming = false
            return
        }
        lines = []
        instrumentalGaps = []
        romanizedLines = []
        aiTranslations = [:]
        translationFailed = false
        activeIndex = 0
        hasPositionedInitialLyrics = false
        isAutoScrollEnabled = true
        userHasScrolled = false
        LyricsState.shared.providerName = nil

        guard !Task.isCancelled else { return }
        do {
            let result = try await LyricsService.shared.fetchLyrics(videoId: videoId)
            guard generation == loadGeneration else { return }
            LyricsState.shared.hasWordTiming = result.contains { $0.words != nil }
            guard !result.isEmpty else { return }
            let withoutMarkers = result.filter { !Self.isInstrumentalMarker($0) }
            lines = withoutMarkers.isEmpty ? result : withoutMarkers
            instrumentalGaps = detectGaps(in: result)
            updateActiveLine()
            await rebuildRomanization()
        } catch {
            if generation == loadGeneration { LyricsState.shared.hasWordTiming = false }
        }
    }

    private func updateActiveLine() {
        guard !lines.isEmpty else { return }
        let t = playbackClock() + LyricsOffset.effective(for: np.videoId)
        var idx = 0
        for (i, line) in lines.enumerated() {
            guard let start = line.startTime else { continue }
            if start <= t {
                idx = i
            } else {
                break
            }
        }
        if idx != activeIndex {
            activeIndex = idx
        }
    }
}

/// Offsets of a lyric line during the karaoke start cascade; at rest, none.
private struct CascadeMotion {
    /// Degrees.
    var angle = 0.0
    /// Points down from the line's spot.
    var drop = 0.0
    var opacity = 1.0
}

// MARK: - Playback Tracking

/// The lyrics clock, shared by the active line and the karaoke fill so both
/// switch together. `np.currentTime` only moves every 0.25 s, so while playing
/// the clock counts forward from the last progress update (read up to 80
/// times a second, too often to ask mpv). An estimate off by a second or more
/// means a seek or song change set `currentTime` directly; then that is used.
@MainActor
func playbackClock() -> TimeInterval {
    let np = NowPlaying.shared
    guard np.isPlaying, let last = PlayerController.shared.lastProgress else { return np.currentTime }
    let live = last.position + Date().timeIntervalSince(last.at) * PlaybackSpeed.shared.rate
    return abs(live - np.currentTime) < 1 ? live : np.currentTime
}

/// Reads the clock so the lyrics list does not: the list redraws only when
/// the active line changes, not on every playback tick. While playing it
/// checks 20 times a second, so a line turns active when it starts instead
/// of up to 0.25 s later.
private struct LyricsTimeTracker: View {
    let onTimeChange: () -> Void

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.1, paused: !NowPlaying.shared.isPlaying)) { context in
            Color.clear
                .onChange(of: context.date) { _, _ in onTimeChange() }
        }
        .onChange(of: NowPlaying.shared.currentTime) { _, _ in onTimeChange() }
    }
}

/// The interval ring under a line, present only while playback is inside the
/// gap. Reads `currentTime` itself so only this view follows playback.
private struct InstrumentalGapRing: View {
    let gap: LyricsView.InstrumentalGap
    let offset: Double
    let color: Color

    var body: some View {
        let now = NowPlaying.shared.currentTime + offset
        // The ring disappears slightly before vocals resume, like Metrolist's -650ms.
        let isVisible = now >= gap.start && now <= gap.end - 0.65

        VStack(spacing: 0) {
            if isVisible {
                IntervalIndicatorView(
                    start: gap.start,
                    end: gap.end - 0.65,
                    now: now,
                    color: color
                )
                .transition(.opacity.combined(with: .scale(scale: 0.6)))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: isVisible)
    }
}

// MARK: - Interval Indicator Ring

/// Circular progress ring shown during instrumental gaps — SwiftUI take on
/// Metrolist's wavy ring: colored stroke over a 20% track.
///
/// Instead of stepping with playback-position updates (which arrive in coarse
/// chunks), the sweep is one continuous linear animation timed to finish
/// exactly when the gap ends; playback seeks re-anchor it.
private struct IntervalIndicatorView: View {
    let start: TimeInterval
    let end: TimeInterval
    let now: TimeInterval
    let color: Color

    @State private var displayedProgress: Double
    @State private var anchorNow: TimeInterval

    init(start: TimeInterval, end: TimeInterval, now: TimeInterval, color: Color) {
        self.start = start
        self.end = end
        self.now = now
        self.color = color
        _displayedProgress = State(initialValue: Self.fraction(at: now, start: start, end: end))
        _anchorNow = State(initialValue: now)
    }

    var body: some View {
        VStack(spacing: 9) {
            ZStack {
                Circle()
                    .stroke(color.opacity(0.2), lineWidth: 3.5)
                Circle()
                    .trim(from: 0, to: CGFloat(max(0.02, min(1, displayedProgress))))
                    .stroke(color, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 36, height: 36)
            WaitingDots(color: color)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 16)
        .padding(.bottom, 4)
        .onAppear { animateToCompletion() }
        .onChange(of: now) { _, newNow in
            // Position ticks are small; anything larger is a seek — re-anchor
            // the sweep so it still completes exactly on time.
            if abs(newNow - anchorNow) > 0.75 {
                anchorNow = newNow
                displayedProgress = Self.fraction(at: newNow, start: start, end: end)
                animateToCompletion(at: newNow)
            } else {
                anchorNow = newNow
            }
        }
    }

    private static func fraction(at t: TimeInterval, start: TimeInterval, end: TimeInterval) -> Double {
        guard end > start else { return 1 }
        return min(1, max(0, (t - start) / (end - start)))
    }

    private func animateToCompletion(at reference: TimeInterval? = nil) {
        let remaining = max(0.15, end - (reference ?? now))
        displayedProgress = min(displayedProgress, 0.999)
        withAnimation(.linear(duration: remaining).delay(0)) {
            displayedProgress = 1
        }
    }
}

/// Three breathing dots under the ring: the screen keeps saying the music is
/// still going between lines instead of looking frozen. Staggered by phase so
/// it reads as a wave rather than a blinking "loading".
private struct WaitingDots: View {
    let color: Color

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var breathing = false

    var body: some View {
        HStack(spacing: 5) {
            ForEach(0..<3, id: \.self) { index in
                Circle()
                    .fill(color.opacity(breathing ? 0.9 : 0.3))
                    .frame(width: 5, height: 5)
                    .scaleEffect(breathing ? 1 : 0.6)
                    .animation(
                        reduceMotion
                            ? nil
                            : .easeInOut(duration: 0.85)
                                .repeatForever(autoreverses: true)
                                .delay(Double(index) * 0.16),
                        value: breathing
                    )
            }
        }
        .onAppear { breathing = true }
    }
}

// MARK: - Lyrics Line View

private struct LyricsLineView: View {
    let text: String
    let isActive: Bool
    let alignment: LyricsAlignment
    let fontSize: Double
    var lineOpacity: Double = 1
    var lineScale: CGFloat = 1
    /// Translation rendered under the main line, when the source has one.
    var translatedText: String?
    /// Romanized variant rendered under the main line, Metrolist-style.
    var romanizedText: String?
    /// Backing vocals attached from TTML `ttm:role="x-bg"`.
    var background: LyricBackground? = nil
    /// Set only on the active line in karaoke mode.
    var karaokeWords: [LyricWord]?
    var isKaraoke = false
    var lyricsOffset: Double = 0
    let onTap: () -> Void

    var body: some View {
        let textToDisplay = text.isEmpty ? "\u{266A}" : text

        Button(action: onTap) {
            VStack(alignment: alignment.textAlignment.horizontal, spacing: 4) {
                Group {
                    if let karaokeWords {
                        KaraokeWrapLine(words: karaokeWords, offset: lyricsOffset,
                                        fontSize: fontSize, alignment: alignment)
                    } else {
                        Text(textToDisplay)
                    }
                }
                .font(.system(size: fontSize, weight: .bold))
                .foregroundStyle(.white)
                .lineSpacing(3)
                .multilineTextAlignment(alignment.multilineTextAlignment)

                if let background, !background.text.isEmpty {
                    let bgFont = max(16, fontSize * 0.64)
                    Group {
                        if isActive && isKaraoke, let bgWords = background.words {
                            KaraokeWrapLine(words: bgWords, offset: lyricsOffset,
                                            fontSize: bgFont, alignment: alignment)
                        } else {
                            Text(background.text)
                        }
                    }
                    .font(.system(size: bgFont, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.72))
                    .multilineTextAlignment(alignment.multilineTextAlignment)
                    .padding(.top, 2)
                }

                if let translatedText, !translatedText.isEmpty {
                    Text(translatedText)
                        .font(.system(size: max(12, fontSize * 0.56), weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.78))
                        .multilineTextAlignment(alignment.multilineTextAlignment)
                        // A language switch swaps the text, so it crossfades
                        // instead of blinking in place; showing or hiding the
                        // translation drops it in from just above.
                        .id(translatedText)
                        .transition(.opacity.combined(with: .offset(y: -4)))
                }

                if let romanizedText, !romanizedText.isEmpty {
                    Text(romanizedText)
                        .font(.system(size: max(12, fontSize * 0.54), weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.68))
                        .multilineTextAlignment(alignment.multilineTextAlignment)
                }
            }
            .frame(maxWidth: .infinity, alignment: alignment.textAlignment)
            .padding(.horizontal, 24)
            .contentShape(Rectangle())
            .animation(.easeInOut(duration: 0.3), value: translatedText)
        }
        .buttonStyle(.plain)
        .opacity(lineOpacity)
        .scaleEffect(
            lineScale,
            anchor: alignment.textAlignment == .leading ? .leading : alignment.textAlignment == .trailing ? .trailing : .center
        )
        .shadow(color: .white.opacity(isActive ? 0.2 : 0), radius: 12)
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: isActive)
    }
}

private struct AppleTranslationSupport: ViewModifier {
    let trigger: Int
    let videoId: String
    let lines: [LyricLine]
    @Binding var aiTranslations: [UUID: String]
    @Binding var isTranslating: Bool
    @Binding var translationFailed: Bool

    func body(content: Content) -> some View {
        if #available(iOS 18, *) {
            content.modifier(AppleTranslationSessionModifier(
                trigger: trigger,
                videoId: videoId,
                lines: lines,
                aiTranslations: $aiTranslations,
                isTranslating: $isTranslating,
                translationFailed: $translationFailed
            ))
        } else {
            content
        }
    }
}

@available(iOS 18, *)
private struct AppleTranslationSessionModifier: ViewModifier {
    let trigger: Int
    let videoId: String
    let lines: [LyricLine]
    @Binding var aiTranslations: [UUID: String]
    @Binding var isTranslating: Bool
    @Binding var translationFailed: Bool

    @State private var config: TranslationSession.Configuration?

    func body(content: Content) -> some View {
        content
            .onChange(of: videoId) { _, _ in
                config = nil
            }
            .onChange(of: trigger) { _, _ in
                config = TranslationSession.Configuration(
                    source: nil,
                    target: LyricsTranslation.targetLanguage
                )
            }
            .translationTask(config) { session in
                await translateAll(with: session)
            }
    }

    @MainActor
    private func translateAll(with session: TranslationSession) async {
        let pairs = lines.enumerated().compactMap { index, line -> (Int, String)? in
            let text = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            return (index, text)
        }
        guard !pairs.isEmpty else { return }

        if let cached = LyricsTranslation.cached(videoId: videoId, lines: lines) {
            aiTranslations = cached
            return
        }

        isTranslating = true
        translationFailed = false
        defer { isTranslating = false }

        let requests = pairs.map {
            TranslationSession.Request(sourceText: $0.1, clientIdentifier: String($0.0))
        }

        do {
            let responses = try await session.translations(from: requests)
            var map: [UUID: String] = [:]
            for response in responses {
                guard let identifier = response.clientIdentifier,
                      let index = Int(identifier),
                      lines.indices.contains(index) else { continue }
                let text = response.targetText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { continue }
                map[lines[index].id] = text
            }
            aiTranslations = map
            LyricsTranslation.save(map, videoId: videoId, lines: lines)
        } catch {
            translationFailed = true
        }
    }
}

private struct LyricsScrollDragTracker: ViewModifier {
    let onDrag: () -> Void

    func body(content: Content) -> some View {
        if #available(iOS 18, *) {
            content.onScrollPhaseChange { _, newPhase in
                if newPhase == .tracking || newPhase == .interacting {
                    onDrag()
                }
            }
        } else {
            content.simultaneousGesture(
                DragGesture(minimumDistance: 10).onChanged { _ in onDrag() }
            )
        }
    }
}

private struct LegacySafeLyricsEffectsModifier: ViewModifier {
    let depthBlur: CGFloat
    let entranceBlur: CGFloat
    let entranceRise: CGFloat
    let entranceDelay: Double
    let entranceProgress: Double
    let activeIndex: Int
    let cascadeTrigger: Int
    let cascadeDelay: Double
    let wag: Double
    let supportsCascade: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if supportsCascade {
            content
                .blur(radius: depthBlur)
                .animation(.smooth(duration: 0.48), value: activeIndex)
                .keyframeAnimator(initialValue: CascadeMotion(), trigger: cascadeTrigger) { view, motion in
                    view
                        .rotationEffect(.degrees(motion.angle))
                        .offset(y: motion.drop)
                        .opacity(motion.opacity)
                } keyframes: { _ in
                    KeyframeTrack(\.drop) {
                        MoveKeyframe(40)
                        LinearKeyframe(40, duration: max(cascadeDelay, 0.01))
                        SpringKeyframe(0, duration: 0.55, spring: .bouncy)
                    }
                    KeyframeTrack(\.angle) {
                        MoveKeyframe(wag)
                        LinearKeyframe(wag, duration: max(cascadeDelay, 0.01))
                        CubicKeyframe(wag * -0.6, duration: 0.18)
                        SpringKeyframe(0, duration: 0.4, spring: .bouncy)
                    }
                    KeyframeTrack(\.opacity) {
                        MoveKeyframe(0)
                        LinearKeyframe(0, duration: max(cascadeDelay, 0.01))
                        LinearKeyframe(1, duration: 0.2)
                    }
                }
                .blur(radius: entranceBlur)
                .offset(y: entranceRise)
                .animation(.spring(response: 0.7, dampingFraction: 0.82).delay(entranceDelay), value: entranceProgress)
        } else {
            content
                .offset(y: entranceRise)
                .animation(.easeOut(duration: 0.35).delay(entranceDelay), value: entranceProgress)
        }
    }
}
