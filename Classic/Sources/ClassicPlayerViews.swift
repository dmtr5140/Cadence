//
//  ClassicPlayerViews.swift
//  CadenceClassic
//

import AVFoundation
import AVKit
import MediaPlayer
import SwiftUI

struct ClassicFullPlayerView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var player = ClassicPlayerEngine.shared
    @ObservedObject private var settings = ClassicSettings.shared
    @ObservedObject private var library = ClassicLibraryStore.shared

    @State private var showLyrics = false
    @State private var showQueue = false
    @State private var showEqualizer = false
    @State private var showCanvasPicker = false
    @State private var showPlaylistPicker = false
    @State private var isScrubbing = false
    @State private var scrubValue: Double = 0
    @State private var canvasState: ClassicCanvasState?

    var body: some View {
        ZStack {
            backgroundLayer
                .ignoresSafeArea()

            VStack(spacing: 14) {
                topBar
                mainStage
                scrubberSection
                transportControls
                ClassicVolumeBar()
                    .frame(height: 28)
                bottomBar
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 18)
        }
        .preferredColorScheme(.dark)
        .task(id: canvasTaskKey) {
            await refreshCanvas()
        }
        .sheet(isPresented: $showQueue) {
            ClassicQueueSheet()
        }
        .sheet(isPresented: $showEqualizer) {
            ClassicEqualizerSheet(isSheet: true)
        }
        .sheet(isPresented: $showCanvasPicker) {
            if let song = player.currentSong {
                ClassicCanvasPickerSheet(song: song) {
                    Task { await refreshCanvas() }
                }
            }
        }
        .sheet(isPresented: $showPlaylistPicker) {
            if let song = player.currentSong {
                ClassicAddToPlaylistSheet(song: song)
            }
        }
    }

    private var canvasTaskKey: String {
        "\(player.currentSong?.videoId ?? "")_\(settings.showCanvas)_\(settings.autoCanvas)"
    }

    @ViewBuilder
    private var backgroundLayer: some View {
        ZStack {
            Color.black
            if let canvas = canvasState, settings.showCanvas {
                ClassicCanvasVideoView(
                    url: canvas.url,
                    startSeconds: canvas.startSeconds,
                    durationSeconds: canvas.durationSeconds,
                    isPlaying: player.isPlaying
                )
                LinearGradient(
                    colors: [Color.black.opacity(0.45), Color.black.opacity(0.25), Color.black.opacity(0.75)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            } else if let song = player.currentSong {
                ClassicCoverImage(url: song.effectiveThumbnailURL, cornerRadius: 0)
                    .blur(radius: 48)
                    .scaleEffect(1.25)
                    .overlay(Color.black.opacity(0.55))
            }
        }
    }

    private var topBar: some View {
        HStack {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 36, height: 36)
            }

            Spacer()

            VStack(spacing: 2) {
                Text("NOW PLAYING")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.white.opacity(0.65))
                if let album = player.currentSong?.album, !album.isEmpty {
                    Text(album)
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.85))
                        .lineLimit(1)
                }
            }

            Spacer()

            HStack(spacing: 8) {
                Button {
                    showCanvasPicker = true
                } label: {
                    Image(systemName: canvasState == nil ? "film" : "film.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(width: 32, height: 32)
                }

                if let song = player.currentSong {
                    Menu {
                        Button {
                            library.toggleLike(song)
                        } label: {
                            Label(library.isLiked(song) ? "Remove Like" : "Like", systemImage: "heart")
                        }
                        Button {
                            showPlaylistPicker = true
                        } label: {
                            Label("Add to Playlist", systemImage: "text.badge.plus")
                        }
                        Button {
                            library.download(song)
                        } label: {
                            Label(
                                library.isDownloaded(song.videoId) ? "Downloaded" : "Download Offline",
                                systemImage: "arrow.down.circle"
                            )
                        }
                        .disabled(library.isDownloaded(song.videoId))
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(width: 32, height: 32)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var mainStage: some View {
        if let song = player.currentSong {
            if showLyrics {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        ClassicCoverImage(url: song.effectiveThumbnailURL, cornerRadius: 8)
                            .frame(width: 46, height: 46)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(song.title)
                                .font(.headline)
                                .foregroundColor(.white)
                                .lineLimit(1)
                            Text(song.artist)
                                .font(.subheadline)
                                .foregroundColor(.white.opacity(0.75))
                                .lineLimit(1)
                        }
                        Spacer()
                    }
                    ClassicLyricsPane(song: song, currentTime: player.currentTime) { target in
                        player.seek(to: target)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Spacer(minLength: 4)
                ClassicCoverImage(url: song.effectiveThumbnailURL, cornerRadius: 16)
                    .aspectRatio(1, contentMode: .fit)
                    .frame(maxWidth: 310, maxHeight: 310)
                    .scaleEffect(player.isPlaying ? 1 : 0.92)
                    .animation(.spring(response: 0.35, dampingFraction: 0.78), value: player.isPlaying)
                    .shadow(color: .black.opacity(0.45), radius: 22, y: 12)
                    .opacity(canvasState != nil && settings.showCanvas ? 0.86 : 1)
                Spacer(minLength: 4)
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(song.title)
                            .font(.title3.bold())
                            .foregroundColor(.white)
                            .lineLimit(1)
                        Text(song.artist)
                            .font(.subheadline)
                            .foregroundColor(.white.opacity(0.78))
                            .lineLimit(1)
                    }
                    Spacer()
                    Button {
                        library.toggleLike(song)
                    } label: {
                        Image(systemName: library.isLiked(song) ? "heart.fill" : "heart")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundColor(library.isLiked(song) ? .red : .white.opacity(0.85))
                    }
                }
            }
        }
    }

    private var scrubberSection: some View {
        let total = max(player.duration, 1)
        let displayedTime = isScrubbing ? scrubValue : player.currentTime

        return VStack(spacing: 4) {
            Slider(
                value: Binding(
                    get: { isScrubbing ? scrubValue : min(player.currentTime, total) },
                    set: { newValue in
                        isScrubbing = true
                        scrubValue = newValue
                    }
                ),
                in: 0...total,
                onEditingChanged: { editing in
                    if !editing {
                        player.seek(to: scrubValue)
                        isScrubbing = false
                    }
                }
            )
            .accentColor(.white)

            HStack {
                Text(formatTime(displayedTime))
                    .font(.caption.monospacedDigit())
                    .foregroundColor(.white.opacity(0.75))
                Spacer()
                Text("-\(formatTime(max(0, total - displayedTime)))")
                    .font(.caption.monospacedDigit())
                    .foregroundColor(.white.opacity(0.75))
            }
        }
    }

    private var transportControls: some View {
        HStack(spacing: 24) {
            Button {
                player.toggleShuffle()
            } label: {
                Image(systemName: "shuffle")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(player.isShuffleOn ? .accentColor : .white.opacity(0.7))
            }

            Button {
                player.playPrevious()
            } label: {
                Image(systemName: "backward.fill")
                    .font(.system(size: 28))
                    .foregroundColor(.white)
            }

            Button {
                player.togglePlayPause()
            } label: {
                ZStack {
                    Circle()
                        .fill(Color.white)
                        .frame(width: 64, height: 64)
                    if player.isLoading {
                        ProgressView()
                            .tint(.black)
                    } else {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 26, weight: .bold))
                            .foregroundColor(.black)
                    }
                }
            }

            Button {
                player.playNext(automatic: false)
            } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 28))
                    .foregroundColor(.white)
            }

            Button {
                player.cycleRepeat()
            } label: {
                Image(systemName: player.repeatMode.iconName)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(player.repeatMode == .off ? .white.opacity(0.7) : .accentColor)
            }
        }
        .padding(.vertical, 4)
    }

    private var bottomBar: some View {
        HStack {
            Button {
                showLyrics.toggle()
            } label: {
                Image(systemName: showLyrics ? "quote.bubble.fill" : "quote.bubble")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(showLyrics ? .accentColor : .white.opacity(0.85))
                    .frame(width: 38, height: 38)
            }

            Spacer()

            Menu {
                ForEach([0.75, 1, 1.25, 1.5, 2], id: \.self) { speed in
                    Button {
                        settings.playbackSpeed = speed
                        player.applyPlaybackSettings()
                    } label: {
                        Text(String(format: "%.2gx", speed))
                    }
                }
            } label: {
                Text(String(format: "%.2gx", settings.playbackSpeed))
                    .font(.caption.weight(.bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.white.opacity(0.16))
                    .clipShape(Capsule())
            }

            Spacer()

            Button {
                showEqualizer = true
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(settings.equalizerEnabled ? .accentColor : .white.opacity(0.85))
                    .frame(width: 38, height: 38)
            }

            Spacer()

            ClassicAirPlayButton()
                .frame(width: 38, height: 38)

            Spacer()

            Button {
                showQueue = true
            } label: {
                Image(systemName: "list.bullet")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(.white.opacity(0.85))
                    .frame(width: 38, height: 38)
            }
        }
    }

    private func refreshCanvas() async {
        guard let song = player.currentSong else {
            canvasState = nil
            return
        }
        canvasState = nil
        let resolved = await ClassicCanvasResolver.shared.resolve(for: song)
        await MainActor.run {
            if player.currentSong?.videoId == song.videoId {
                canvasState = resolved
            }
        }
    }

    private func formatTime(_ seconds: Double) -> String {
        let total = max(0, Int(seconds))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

private struct ClassicLyricsPane: View {
    let song: ClassicSong
    let currentTime: Double
    let onSeek: (Double) -> Void

    @ObservedObject private var settings = ClassicSettings.shared
    @State private var result: ClassicLyricsResult?
    @State private var translations: [String] = []
    @State private var isLoading = true
    @State private var isTranslating = false

    private var activeIndex: Int? {
        guard let lines = result?.lines, result?.isSynced == true else { return nil }
        var found: Int?
        for (idx, line) in lines.enumerated() {
            if let start = line.startTime, start <= currentTime + 0.15 {
                found = idx
            }
        }
        return found
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                if let source = result?.source {
                    Text(source)
                        .font(.caption2)
                        .foregroundColor(.white.opacity(0.55))
                }
                Spacer()
                if let lines = result?.lines, !lines.isEmpty {
                    Button {
                        if !translations.isEmpty {
                            translations = []
                        } else {
                            translateLines(lines)
                        }
                    } label: {
                        HStack(spacing: 4) {
                            if isTranslating {
                                ProgressView().scaleEffect(0.7)
                            }
                            Text(translations.isEmpty ? "Translate" : "Hide Translation")
                                .font(.caption.weight(.semibold))
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Color.white.opacity(0.16))
                        .clipShape(Capsule())
                    }
                    .disabled(isTranslating)
                }
            }

            if isLoading {
                Spacer()
                ProgressView("Loading lyrics...")
                Spacer()
            } else if let lines = result?.lines, !lines.isEmpty {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 14) {
                            ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                                let isActive = index == activeIndex
                                Button {
                                    if let t = line.startTime { onSeek(t) }
                                } label: {
                                    VStack(alignment: .leading, spacing: 3) {
                                        lyricLineView(line: line, isActive: isActive)
                                        if index < translations.count, !translations[index].isEmpty {
                                            Text(translations[index])
                                                .font(.subheadline)
                                                .foregroundColor(.white.opacity(isActive ? 0.85 : 0.48))
                                                .multilineTextAlignment(.leading)
                                        }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .buttonStyle(.plain)
                                .id(line.id)
                            }
                        }
                        .padding(.vertical, 20)
                    }
                    .onChange(of: activeIndex) { newIndex in
                        guard let newIndex, newIndex < lines.count else { return }
                        withAnimation(.easeInOut(duration: 0.3)) {
                            proxy.scrollTo(lines[newIndex].id, anchor: .center)
                        }
                    }
                }
            } else {
                Spacer()
                Text("No lyrics available for this track.")
                    .foregroundColor(.white.opacity(0.6))
                Spacer()
            }
        }
        .task(id: song.videoId) {
            isLoading = true
            translations = []
            let fetched = await ClassicLyricsService.shared.fetchLyrics(for: song)
            await MainActor.run {
                result = fetched
                isLoading = false
            }
        }
    }

    @ViewBuilder
    private func lyricLineView(line: ClassicLyricLine, isActive: Bool) -> some View {
        if settings.lyricsKaraoke, isActive, let words = line.words, !words.isEmpty {
            wordsText(words)
                .font(.system(size: 22, weight: .bold))
                .multilineTextAlignment(.leading)
        } else {
            Text(line.text)
                .font(.system(size: isActive ? 22 : 19, weight: isActive ? .bold : .semibold))
                .foregroundColor(isActive ? .white : .white.opacity(result?.isSynced == true ? 0.42 : 0.88))
                .multilineTextAlignment(.leading)
        }
    }

    private func wordsText(_ words: [ClassicLyricWord]) -> Text {
        var combined = Text("")
        for word in words {
            let lit = currentTime >= word.startTime
            let piece = Text(word.text)
                .foregroundColor(lit ? .white : .white.opacity(0.45))
            combined = combined + piece
        }
        return combined
    }

    private func translateLines(_ lines: [ClassicLyricLine]) {
        let engine = settings.translationEngine
        let key = settings.translationKey(for: engine)
        let model = settings.translationModel(for: engine)
        let baseURL = settings.translationBaseURL(for: engine)
        let target = settings.translationTarget

        isTranslating = true
        Task {
            let translated = (try? await ClassicLyricsService.shared.translate(
                lines: lines,
                targetLanguage: target,
                engine: engine,
                apiKey: key,
                model: model,
                baseURL: baseURL
            )) ?? []
            await MainActor.run {
                translations = translated
                isTranslating = false
            }
        }
    }
}

private struct ClassicCanvasVideoView: UIViewRepresentable {
    let url: URL
    let startSeconds: Double
    let durationSeconds: Double
    let isPlaying: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> CanvasContainerView {
        let view = CanvasContainerView()
        context.coordinator.configure(
            view: view,
            url: url,
            startSeconds: startSeconds,
            durationSeconds: durationSeconds,
            isPlaying: isPlaying
        )
        return view
    }

    func updateUIView(_ uiView: CanvasContainerView, context: Context) {
        context.coordinator.configure(
            view: uiView,
            url: url,
            startSeconds: startSeconds,
            durationSeconds: durationSeconds,
            isPlaying: isPlaying
        )
    }

    static func dismantleUIView(_ uiView: CanvasContainerView, coordinator: Coordinator) {
        coordinator.teardown()
    }

    final class CanvasContainerView: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer {
            // swiftlint:disable:next force_cast
            layer as! AVPlayerLayer
        }
    }

    final class Coordinator {
        private var queuePlayer: AVQueuePlayer?
        private var looper: AVPlayerLooper?
        private var currentURL: URL?

        func configure(
            view: CanvasContainerView,
            url: URL,
            startSeconds: Double,
            durationSeconds: Double,
            isPlaying: Bool
        ) {
            if currentURL != url {
                teardown()
                currentURL = url
                let item = AVPlayerItem(url: url)
                let start = CMTime(seconds: max(0, startSeconds), preferredTimescale: 600)
                let length = CMTime(seconds: max(4, durationSeconds), preferredTimescale: 600)
                let player = AVQueuePlayer()
                player.isMuted = true
                player.automaticallyWaitsToMinimizeStalling = false
                looper = AVPlayerLooper(player: player, templateItem: item, timeRange: CMTimeRange(start: start, duration: length))
                queuePlayer = player
                view.playerLayer.player = player
                view.playerLayer.videoGravity = .resizeAspectFill
            }
            if isPlaying {
                queuePlayer?.play()
            } else {
                queuePlayer?.pause()
            }
        }

        func teardown() {
            looper?.disableLooping()
            looper = nil
            queuePlayer?.pause()
            queuePlayer?.removeAllItems()
            queuePlayer = nil
            currentURL = nil
        }
    }
}

private struct ClassicAirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.tintColor = .white
        picker.activeTintColor = .systemBlue
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

private struct ClassicVolumeBar: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView {
        let view = MPVolumeView(frame: .zero)
        view.showsRouteButton = false
        view.tintColor = .white
        return view
    }

    func updateUIView(_ uiView: MPVolumeView, context: Context) {}
}

struct ClassicEqualizerSheet: View {
    let isSheet: Bool
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var settings = ClassicSettings.shared
    @ObservedObject private var player = ClassicPlayerEngine.shared

    var body: some View {
        let content = Form {
            Section {
                Toggle("Enable Equalizer", isOn: $settings.equalizerEnabled)
                    .onChange(of: settings.equalizerEnabled) { _ in
                        player.applyPlaybackSettings()
                    }
            }

            Section(header: Text("Presets")) {
                Picker("Preset", selection: $settings.equalizerPresetID) {
                    ForEach(ClassicEqualizerPreset.all) { preset in
                        Text(preset.name).tag(preset.id)
                    }
                }
                .onChange(of: settings.equalizerPresetID) { presetID in
                    if let preset = ClassicEqualizerPreset.all.first(where: { $0.id == presetID }) {
                        settings.equalizerGains = preset.gains
                        player.applyPlaybackSettings()
                    }
                }
            }

            Section(header: Text("Bands (dB)")) {
                ForEach(0..<ClassicEqualizerPreset.frequencies.count, id: \.self) { index in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(freqLabel(ClassicEqualizerPreset.frequencies[index]))
                                .font(.caption.monospacedDigit())
                            Spacer()
                            Text(String(format: "%+.1f dB", settings.equalizerGains[index]))
                                .font(.caption.monospacedDigit())
                                .foregroundColor(.secondary)
                        }
                        Slider(
                            value: Binding(
                                get: { settings.equalizerGains[index] },
                                set: { val in
                                    settings.equalizerGains[index] = val
                                    player.applyPlaybackSettings()
                                }
                            ),
                            in: -12...12,
                            step: 0.5
                        )
                    }
                }
            }
        }
        .navigationTitle("Equalizer")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if isSheet {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }

        if isSheet {
            NavigationView { content }.navigationViewStyle(.stack)
        } else {
            content
        }
    }

    private func freqLabel(_ freq: Double) -> String {
        freq >= 1000 ? "\(Int(freq / 1000)) kHz" : "\(Int(freq)) Hz"
    }
}

private struct ClassicQueueSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var player = ClassicPlayerEngine.shared

    var body: some View {
        NavigationView {
            List {
                ForEach(Array(player.queue.enumerated()), id: \.offset) { index, song in
                    Button {
                        player.playIndex(index)
                        dismiss()
                    } label: {
                        HStack(spacing: 10) {
                            ClassicCoverImage(url: song.effectiveThumbnailURL, cornerRadius: 6)
                                .frame(width: 42, height: 42)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(song.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundColor(index == player.queueIndex ? .accentColor : .primary)
                                    .lineLimit(1)
                                Text(song.artist)
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            if index == player.queueIndex {
                                Image(systemName: "speaker.wave.2.fill")
                                    .foregroundColor(.accentColor)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
                .onDelete { offsets in
                    player.removeFromQueue(at: offsets)
                }
            }
            .navigationTitle("Queue (\(player.queue.count))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .navigationViewStyle(.stack)
    }
}

private struct ClassicCanvasPickerSheet: View {
    let song: ClassicSong
    let onSaved: () -> Void

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var canvasStore = ClassicCanvasStore.shared
    @State private var query = ""
    @State private var clips: [ClassicCanvasClip] = []
    @State private var isLoading = false

    var body: some View {
        NavigationView {
            List {
                Section {
                    HStack(spacing: 10) {
                        TextField("Search YouTube clips", text: $query, onCommit: searchClips)
                            .autocapitalization(.none)
                            .disableAutocorrection(true)
                        Button("Search", action: searchClips)
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                    }
                    Button("Reset Canvas Choice", role: .destructive) {
                        canvasStore.setPick(nil, for: song.videoId)
                        canvasStore.setDisabled(false, for: song.videoId)
                        onSaved()
                        dismiss()
                    }
                    Button("Hide Canvas for This Song") {
                        canvasStore.setDisabled(true, for: song.videoId)
                        onSaved()
                        dismiss()
                    }
                }

                if isLoading {
                    ProgressView("Searching videos...")
                } else {
                    Section(header: Text("YouTube Clips")) {
                        ForEach(clips) { clip in
                            Button {
                                let pick = ClassicYouTubePick(clipId: clip.id, start: 15, length: 8)
                                canvasStore.setPick(pick, for: song.videoId)
                                onSaved()
                                dismiss()
                            } label: {
                                HStack(spacing: 10) {
                                    ClassicCoverImage(url: clip.thumbnail, cornerRadius: 6)
                                        .frame(width: 64, height: 42)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(clip.title)
                                            .font(.subheadline.weight(.semibold))
                                            .lineLimit(2)
                                        Text("\(clip.channel) • \(clip.duration)")
                                            .font(.caption)
                                            .foregroundColor(.secondary)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .navigationTitle("Choose Canvas")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .onAppear {
                query = "\(song.artist) \(song.title)"
                searchClips()
            }
        }
        .navigationViewStyle(.stack)
    }

    private func searchClips() {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isLoading = true
        Task {
            let found = (try? await ClassicYouTubeService.shared.searchCanvasClips(query: trimmed)) ?? []
            await MainActor.run {
                clips = found
                isLoading = false
            }
        }
    }
}

struct ClassicAddToPlaylistSheet: View {
    let song: ClassicSong
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var library = ClassicLibraryStore.shared
    @State private var newName = ""

    var body: some View {
        NavigationView {
            List {
                Section(header: Text("Create New")) {
                    HStack {
                        TextField("Playlist name", text: $newName)
                        Button("Add") {
                            library.createPlaylist(name: newName)
                            if let created = library.playlists.first {
                                library.add(song, to: created.id)
                            }
                            dismiss()
                        }
                        .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }

                if !library.playlists.isEmpty {
                    Section(header: Text("Existing Playlists")) {
                        ForEach(library.playlists) { playlist in
                            Button {
                                library.add(song, to: playlist.id)
                                dismiss()
                            } label: {
                                HStack {
                                    Text(playlist.name)
                                    Spacer()
                                    Text("\(playlist.songs.count)")
                                        .foregroundColor(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Add to Playlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .navigationViewStyle(.stack)
    }
}
