//
//  YouTubeCanvasPicker.swift
//  Cadence
//
//  Search a music video, drag to the moment, loop it. The choice is stored as
//  the video id plus a window, so it outlives the expiring stream link and
//  works for tracks that have no Canvas anywhere else.
//

import AVFoundation
import AVKit
import SwiftUI

struct YouTubeCanvasPicker: View {
    let trackId: String
    var suggestedQuery: String = ""
    var onPicked: () -> Void = {}

    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var clips: [CanvasYouTube.Clip] = []
    @State private var searchRequest: UUID?
    @State private var searched = false
    @State private var isSearching = false
    @State private var searchFailed = false
    @State private var selected: CanvasYouTube.Clip?
    @State private var player: AVPlayer?
    @State private var observer: Any?
    @State private var start: Double = 0
    @State private var length: Double = 6
    @State private var previewRequest: UUID?
    @State private var mediaDuration: Double?
    @State private var isResolving = false
    @State private var previewFailed = false
    @State private var previewHasFrame = false
    @State private var tempPreviewFile: URL?

    var body: some View {
        List {
            Section {
                TextField("Song or artist", text: $query)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .onSubmit { submitSearch() }

                Button {
                    submitSearch()
                } label: {
                    HStack {
                        Text("Search YouTube")
                        Spacer()
                        if isSearching { ProgressView() }
                    }
                }
                .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).count < 2)
            } header: {
                Text("Search")
            } footer: {
                Text("The clip plays muted and loops in the player.")
            }

            if let selected {
                previewSection(for: selected)
            }

            if !clips.isEmpty {
                Section("Results") {
                    ForEach(clips) { clip in
                        Button { choose(clip) } label: { row(clip) }
                            .buttonStyle(.plain)
                    }
                }
            }

            if searched, !isSearching, clips.isEmpty {
                Section {
                    if searchFailed {
                        Text("YouTube search failed. Try again.")
                    } else {
                        Text("No videos found. Try a different search.")
                    }
                }
                .foregroundStyle(.secondary)
            }

            if let current = currentVideo, !clips.contains(where: { $0.id == current.id }) {
                Section("Current Music Video") {
                    Button { choose(current) } label: { row(current) }
                        .buttonStyle(.plain)
                }
            }
        }
        .navigationTitle("Clip from YouTube")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Close") { dismiss() }
            }
        }
        .onAppear {
            guard searchRequest == nil else { return }
            query = suggestedQuery
            submitSearch()
        }
        .task(id: searchRequest) {
            guard let request = searchRequest else { return }
            await search(query, request: request)
        }
        .task(id: previewRequest) {
            guard let request = previewRequest, let selected else { return }
            await attach(selected, request: request)
        }
        .onDisappear { detach() }
    }

    // MARK: - Rows

    @ViewBuilder
    private func previewSection(for clip: CanvasYouTube.Clip) -> some View {
        Section {
            Color.clear
                .frame(height: 180)
                .overlay {
                    ZStack {
                        Color.black
                        AsyncImage(url: clip.thumbnail) { image in
                            image.resizable().scaledToFill()
                        } placeholder: { Color.clear }
                        if let player {
                            CanvasVideoSurface(player: player) { ready in
                                guard self.player === player, ready else { return }
                                previewHasFrame = true
                                isResolving = false
                            }
                        }
                        if isResolving { ProgressView().tint(.white) }
                    }
                }
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .listRowInsets(EdgeInsets())

            VStack(alignment: .leading, spacing: 6) {
                Text("Start at \(timecode(clampedStart))").font(.subheadline)
                if let end = maxStart, end > 0 {
                    Slider(
                        value: $start,
                        in: 0...end,
                        onEditingChanged: { editing in
                            if !editing { restart() }
                        }
                    )
                } else if maxStart == nil {
                    TextField("Start in seconds", value: $start, format: .number)
                        .keyboardType(.numbersAndPunctuation)
                        .onSubmit { restart() }
                }
            }

            if previewFailed {
                Text("The video preview couldn’t load.").foregroundStyle(.secondary)
                Button("Retry Preview") { choose(clip, keepMoment: true) }
            }

            Picker("Loop length", selection: $length) {
                Text("4 s").tag(4.0)
                Text("6 s").tag(6.0)
                Text("8 s").tag(8.0)
                Text("12 s").tag(12.0)
            }
            .pickerStyle(.segmented)
            .onChange(of: length) { _, _ in
                start = clampedStart
                restart()
            }

            Button {
                apply(clip)
            } label: {
                Label("Use This Moment", systemImage: "checkmark.circle")
            }
        } header: {
            Text(clip.title)
        } footer: {
            Text("Choose the start and length while the preview loads.")
        }
    }

    private func row(_ clip: CanvasYouTube.Clip) -> some View {
        HStack(spacing: 12) {
            AsyncImage(url: clip.thumbnail) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Color.secondary.opacity(0.15)
            }
            .frame(width: 64, height: 48)
            .clipShape(RoundedRectangle(cornerRadius: 6))

            VStack(alignment: .leading, spacing: 2) {
                Text(clip.title).font(.body).lineLimit(2)
                HStack(spacing: 6) {
                    if !clip.channel.isEmpty {
                        Text(clip.channel).lineLimit(1)
                    }
                    if !clip.duration.isEmpty {
                        Text(clip.duration).monospacedDigit()
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)

            if selected?.id == clip.id {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            }
        }
    }

    // MARK: - Actions

    private var currentVideo: CanvasYouTube.Clip? {
        let np = NowPlaying.shared
        guard trackId.utf8.count == 11, trackId == np.videoId else { return nil }
        if let type = np.musicVideoType {
            guard type != "MUSIC_VIDEO_TYPE_ATV", type != "MUSIC_VIDEO_TYPE_PODCAST_EPISODE" else { return nil }
        } else if np.currentSong?.isMusicVideo != true { return nil }
        return CanvasYouTube.Clip(id: trackId, title: np.title, channel: np.displayArtist, duration: "",
                                  seconds: np.duration, thumbnail: URL(string: "https://i.ytimg.com/vi/\(trackId)/mqdefault.jpg"))
    }

    private var maxStart: Double? {
        mediaDuration.map { max(0, $0 - length) }
    }

    private var clampedStart: Double {
        let safe = start.isFinite ? max(0, start) : 0
        return min(safe, maxStart ?? 86_400)
    }

    private func submitSearch() {
        guard query.trimmingCharacters(in: .whitespacesAndNewlines).count >= 2 else { return }
        searchFailed = false
        isSearching = true
        searchRequest = UUID()
    }

    private func search(_ term: String, request: UUID) async {
        do {
            let found = try await CanvasYouTube.search(term)
            guard !Task.isCancelled, searchRequest == request else { return }
            clips = found
        } catch {
            guard !Task.isCancelled, searchRequest == request else { return }
            clips = []
            searchFailed = true
        }
        searched = true
        isSearching = false
    }

    private func choose(_ clip: CanvasYouTube.Clip, keepMoment: Bool = false) {
        detach()
        selected = clip
        if !keepMoment {
            mediaDuration = clip.seconds.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
            start = 0
        }
        previewFailed = false
        previewHasFrame = false
        isResolving = true
        previewRequest = UUID()
    }

    private func attach(_ clip: CanvasYouTube.Clip, request: UUID) async {
        if let cached = CanvasClipCache.existing(for: "yt-" + clip.id),
           await playPreview(url: cached, clip: clip, request: request) {
            return
        }
        guard !Task.isCancelled, previewRequest == request else { return }

        guard let url = await CanvasYouTube.streamURL(for: clip.id),
              !Task.isCancelled, previewRequest == request else {
            if !Task.isCancelled, previewRequest == request {
                Log.player.warning("Canvas preview failed: no stream URL for \(clip.id)")
            }
            finishPreview(failed: true)
            return
        }
        if await playPreview(url: url, clip: clip, request: request) {
            return
        }
        if url.scheme == "https", url.pathExtension.lowercased() != "m3u8",
           let local = await downloadPreviewFile(from: url, clipId: clip.id),
           !Task.isCancelled, previewRequest == request {
            tempPreviewFile = local
            if await playPreview(url: local, clip: clip, request: request) {
                return
            }
        }
        await CanvasYouTube.invalidateStream(for: clip.id)
        if !Task.isCancelled, previewRequest == request {
            finishPreview(failed: true)
        }
    }

    private func downloadPreviewFile(from url: URL, clipId: String) async -> URL? {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.setValue(CanvasHTTP.userAgent, forHTTPHeaderField: "User-Agent")
        do {
            let (temp, response) = try await URLSession.shared.download(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                try? FileManager.default.removeItem(at: temp)
                return nil
            }
            let target = FileManager.default.temporaryDirectory
                .appendingPathComponent("yt-preview-\(clipId)-\(UUID().uuidString).mp4")
            try? FileManager.default.removeItem(at: target)
            try FileManager.default.moveItem(at: temp, to: target)
            return target
        } catch {
            Log.player.warning("Canvas preview download failed for \(clipId): \(error.localizedDescription)")
            return nil
        }
    }

    private func playPreview(url: URL, clip: CanvasYouTube.Clip, request: UUID) async -> Bool {
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: false])
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = 1
        let player = AVPlayer(playerItem: item)
        player.automaticallyWaitsToMinimizeStalling = false
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false
        self.player = player
        restart()

        for _ in 0..<48 {
            guard !Task.isCancelled, previewRequest == request else { return false }
            if item.status == .failed {
                let nsError = item.error as NSError?
                let detail = nsError.map { "\($0.domain)(\($0.code)): \($0.localizedDescription)" } ?? "unknown"
                let comment = item.errorLog()?.events.last?.errorComment ?? ""
                Log.player.warning("Canvas preview failed for \(clip.id): \(detail) \(comment)")
                detach()
                return false
            }
            if item.status == .readyToPlay {
                let duration = item.duration.seconds
                if duration.isFinite, duration > 0, mediaDuration != duration {
                    let original = start
                    mediaDuration = duration
                    start = clampedStart
                    if original != start { restart() }
                }
            }
            if previewHasFrame { return true }
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return false }
        }
        if previewHasFrame { return true }
        Log.player.warning("Canvas preview timed out for \(clip.id) from \(url.host ?? "local")")
        detach()
        return false
    }

    private func finishPreview(failed: Bool) {
        isResolving = false
        previewFailed = failed
        if failed { detach() }
    }

    /// Seeks to the chosen moment and jumps back once the window ends, so the
    /// preview shows exactly what the player will loop.
    private func restart() {
        guard let player else { return }
        removeObserver()
        let begin = CMTime(seconds: clampedStart, preferredTimescale: 600)
        let finish = begin.seconds + length
        let tolerance = CMTime(seconds: 0.2, preferredTimescale: 600)
        player.currentItem?.cancelPendingSeeks()
        player.seek(to: begin, toleranceBefore: tolerance, toleranceAfter: tolerance)
        observer = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.15, preferredTimescale: 600),
            queue: .main
        ) { time in
            if time.seconds >= finish {
                player.seek(to: begin, toleranceBefore: tolerance, toleranceAfter: tolerance)
            }
        }
        player.play()
    }

    private func apply(_ clip: CanvasYouTube.Clip) {
        CanvasStore.setYouTube(
            CanvasStore.YouTubePick(
                clipId: clip.id,
                start: clampedStart,
                length: mediaDuration.map { min(length, $0) } ?? length
            ),
            for: trackId
        )
        CanvasService.shared.forget(videoId: trackId)
        onPicked()
        dismiss()
    }

    private func removeObserver() {
        if let observer, let player { player.removeTimeObserver(observer) }
        observer = nil
    }

    private func detach() {
        removeObserver()
        player?.currentItem?.cancelPendingSeeks()
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
        if let tempPreviewFile {
            try? FileManager.default.removeItem(at: tempPreviewFile)
            self.tempPreviewFile = nil
        }
    }

    private func timecode(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

// MARK: - Surface

/// Bare AVPlayerLayer, aspect-filled, no controls.
private struct CanvasVideoSurface: UIViewRepresentable {
    let player: AVPlayer
    let onReady: (Bool) -> Void

    func makeUIView(context: Context) -> PlayerView {
        let view = PlayerView()
        view.backgroundColor = .clear
        view.display(player, onReady: onReady)
        return view
    }

    func updateUIView(_ view: PlayerView, context: Context) {
        view.display(player, onReady: onReady)
    }

    final class PlayerView: UIView {
        private var readiness: NSKeyValueObservation?
        override static var layerClass: AnyClass { AVPlayerLayer.self }

        func display(_ player: AVPlayer, onReady: @escaping (Bool) -> Void) {
            guard playerLayer.player !== player else { return }
            playerLayer.opacity = 0
            playerLayer.videoGravity = .resizeAspectFill
            playerLayer.player = player
            readiness = playerLayer.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] layer, _ in
                DispatchQueue.main.async {
                    guard let self, self.playerLayer.player === player else { return }
                    let ready = layer.isReadyForDisplay
                    self.playerLayer.opacity = ready ? 1 : 0
                    onReady(ready)
                }
            }
        }

        var playerLayer: AVPlayerLayer {
            layer as! AVPlayerLayer
        }
    }
}
