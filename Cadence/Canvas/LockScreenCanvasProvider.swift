//
//  LockScreenCanvasProvider.swift
//  Cadence
//
//  Prepares local 3:4 and 1:1 looping MP4 files + matching preview frames for
//  iOS 26+ MPMediaItemAnimatedArtwork on the Lock Screen.
//

@preconcurrency import AVFoundation
import MediaPlayer
import UIKit
import ffmpegkit

@available(iOS 26.0, *)
@MainActor
final class LockScreenCanvasCoordinator {
    static let shared = LockScreenCanvasCoordinator()

    struct ArtworkBundle {
        let videoId: String
        let tall3x4: MPMediaItemAnimatedArtwork?
        let square1x1: MPMediaItemAnimatedArtwork?
    }

    private var activeTask: Task<Void, Never>?
    private var lastAttemptKey: String?
    private var notificationObserver: NSObjectProtocol?

    private init() {
        notificationObserver = NotificationCenter.default.addObserver(
            forName: .canvasStoreDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.invalidateAndRefresh()
            }
        }
    }

    func invalidateAndRefresh() {
        lastAttemptKey = nil
        refreshIfNeeded(force: true)
    }

    func cancel() {
        activeTask?.cancel()
        activeTask = nil
        lastAttemptKey = nil
    }

    func refreshIfNeeded(force: Bool = false) {
        let np = NowPlaying.shared
        let settings = SettingsStore.shared

        guard settings.showCanvas, settings.lockScreenCanvas,
              let videoId = np.videoId, !videoId.isEmpty,
              !LocalMusicStore.isLocal(videoId) else {
            cancel()
            PlayerController.shared.clearLockScreenAnimatedArtwork()
            return
        }

        let pickSig = pickSignature(for: videoId, autoCanvas: settings.autoCanvas)
        let key = "\(videoId)|\(settings.autoCanvas)|\(SpotifyCanvasSettings.isConfigured)|\(pickSig)"
        if !force, key == lastAttemptKey { return }

        activeTask?.cancel()
        lastAttemptKey = key

        let title = np.title
        let artist = np.displayArtist.isEmpty ? np.artist : np.displayArtist
        let album = np.albumTitle.isEmpty ? nil : np.albumTitle
        let fallbackImage = np.thumbnailUIImage

        activeTask = Task { [weak self] in
            let bundle = await Self.prepareBundle(
                videoId: videoId,
                title: title,
                artist: artist,
                album: album,
                pickSig: pickSig,
                fallbackImage: fallbackImage
            )
            guard self != nil, !Task.isCancelled else { return }
            guard NowPlaying.shared.videoId == videoId,
                  SettingsStore.shared.showCanvas,
                  SettingsStore.shared.lockScreenCanvas else { return }

            if let bundle {
                PlayerController.shared.applyLockScreenAnimatedArtwork(bundle)
            } else {
                PlayerController.shared.clearLockScreenAnimatedArtwork(for: videoId)
            }
        }
    }

    private func pickSignature(for videoId: String, autoCanvas: Bool) -> String {
        if let picked = CanvasStore.url(for: videoId) {
            return "pick:\(picked.absoluteString)"
        }
        if let yt = CanvasStore.youTubePick(for: videoId) {
            return "yt:\(yt.clipId):\(Int(yt.start)):\(Int(yt.length))"
        }
        if autoCanvas, let auto = CanvasStore.autoYouTubePick(for: videoId) {
            return "autoyt:\(auto.clipId):\(Int(auto.start)):\(Int(auto.length))"
        }
        return "auto"
    }

    // MARK: - Resolution & Preparation

    private struct PreparedVariant: Sendable {
        let artworkID: String
        let videoURL: URL
        let previewURL: URL
    }

    private enum VariantKind: String, Sendable {
        case tall3x4 = "3x4"
        case square1x1 = "1x1"

        var targetSize: CGSize {
            switch self {
            case .tall3x4: CGSize(width: 540, height: 720)
            case .square1x1: CGSize(width: 720, height: 720)
            }
        }

        var targetAspect: CGFloat {
            switch self {
            case .tall3x4: 0.75
            case .square1x1: 1
            }
        }
    }

    private static func prepareBundle(
        videoId: String,
        title: String,
        artist: String,
        album: String?,
        pickSig: String,
        fallbackImage: UIImage?
    ) async -> ArtworkBundle? {
        // 1. Hand-picked local or remote clip.
        if let picked = CanvasStore.url(for: videoId) {
            let tall = await prepareSingle(
                cacheKey: "pick-\(videoId)-\(abs(picked.absoluteString.hashValue))",
                sourceURL: picked,
                clipCacheKey: nil,
                trim: nil,
                kind: .tall3x4,
                fallbackImage: fallbackImage
            )
            return tall.map { ArtworkBundle(videoId: videoId, tall3x4: makeArtwork($0), square1x1: nil) }
        }

        // 2. Hand-picked YouTube moment.
        if let yt = CanvasStore.youTubePick(for: videoId) {
            guard SourceRegistry.shared.usesYouTube else { return nil }
            let tall = await prepareYouTubePick(yt, cachePrefix: "yt", fallbackImage: fallbackImage)
            return tall.map { ArtworkBundle(videoId: videoId, tall3x4: makeArtwork($0), square1x1: nil) }
        }

        // 3. Spotify Canvas (9:16 MP4) when configured.
        if SpotifyCanvasSettings.isConfigured,
           let spotifyURL = (try? await SpotifyCanvas().canvasURL(title: title, artist: artist, album: album)) ?? nil {
            guard !Task.isCancelled else { return nil }
            let tall = await prepareSingle(
                cacheKey: "sp-\(videoId)",
                sourceURL: spotifyURL,
                clipCacheKey: videoId,
                trim: nil,
                kind: .tall3x4,
                fallbackImage: fallbackImage
            )
            return tall.map { ArtworkBundle(videoId: videoId, tall3x4: makeArtwork($0), square1x1: nil) }
        }

        // 4. Apple Music Motion Artwork (native 3:4 and 1:1 HLS streams).
        if let variants = await CanvasService.shared.appleMotionVariants(
            videoId: videoId,
            title: title,
            artist: artist,
            album: album
        ) {
            guard !Task.isCancelled else { return nil }
            async let tallTask = prepareOptional(
                url: variants.tall3x4,
                cacheKey: "am-\(videoId)",
                kind: .tall3x4,
                fallbackImage: fallbackImage
            )
            async let squareTask = prepareOptional(
                url: variants.square1x1,
                cacheKey: "am-\(videoId)",
                kind: .square1x1,
                fallbackImage: fallbackImage
            )
            let tall = await tallTask
            let square = await squareTask
            if tall != nil || square != nil {
                return ArtworkBundle(
                    videoId: videoId,
                    tall3x4: tall.map(makeArtwork),
                    square1x1: square.map(makeArtwork)
                )
            }
        }

        // 5. Auto-YouTube fallback when enabled.
        if SettingsStore.shared.autoCanvas,
           SourceRegistry.shared.usesYouTube,
           let auto = CanvasStore.autoYouTubePick(for: videoId) {
            let tall = await prepareYouTubePick(auto, cachePrefix: "autoyt", fallbackImage: fallbackImage)
            return tall.map { ArtworkBundle(videoId: videoId, tall3x4: makeArtwork($0), square1x1: nil) }
        }

        return nil
    }

    private static func prepareOptional(
        url: URL?,
        cacheKey: String,
        kind: VariantKind,
        fallbackImage: UIImage?
    ) async -> PreparedVariant? {
        guard let url else { return nil }
        return await prepareSingle(
            cacheKey: cacheKey,
            sourceURL: url,
            clipCacheKey: nil,
            trim: nil,
            kind: kind,
            fallbackImage: fallbackImage
        )
    }

    private static func prepareYouTubePick(
        _ pick: CanvasStore.YouTubePick,
        cachePrefix: String,
        fallbackImage: UIImage?
    ) async -> PreparedVariant? {
        let clipKey = "yt-\(pick.clipId)"
        let sourceURL: URL? = if let cached = CanvasClipCache.existing(for: clipKey) {
            cached
        } else {
            await CanvasYouTube.streamURL(for: pick.clipId)
        }
        guard let sourceURL, !Task.isCancelled else { return nil }
        let start = max(0, pick.start)
        let length = min(max(pick.length, 4), 15)
        let key = "\(cachePrefix)-\(pick.clipId)-\(Int(start))-\(Int(length))"
        return await prepareSingle(
            cacheKey: key,
            sourceURL: sourceURL,
            clipCacheKey: clipKey,
            trim: (start, length),
            kind: .tall3x4,
            fallbackImage: fallbackImage
        )
    }

    private static func makeArtwork(_ variant: PreparedVariant) -> MPMediaItemAnimatedArtwork {
        MPMediaItemAnimatedArtwork(
            artworkID: variant.artworkID,
            previewImageRequestHandler: { _ in
                UIImage(contentsOfFile: variant.previewURL.path)
            },
            videoAssetFileURLRequestHandler: { _ in
                variant.videoURL
            }
        )
    }

    private static func prepareSingle(
        cacheKey: String,
        sourceURL: URL,
        clipCacheKey: String?,
        trim: (start: Double, duration: Double)?,
        kind: VariantKind,
        fallbackImage: UIImage?
    ) async -> PreparedVariant? {
        let safeKey = sanitizedKey(cacheKey)
        let paths = LockScreenCanvasStorage.paths(for: safeKey, kind: kind.rawValue)
        let artworkID = "lock-\(safeKey)-\(kind.rawValue)"

        if LockScreenCanvasStorage.hasValidPair(paths) {
            LockScreenCanvasStorage.touch(paths)
            return PreparedVariant(artworkID: artworkID, videoURL: paths.video, previewURL: paths.preview)
        }

        let workDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LockScreenCanvasWork-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workDir) }

        let tempInput: URL?
        var shouldDeleteInput = false

        if sourceURL.isFileURL {
            tempInput = sourceURL
        } else if let clipCacheKey, let cached = CanvasClipCache.existing(for: clipCacheKey) {
            tempInput = cached
        } else if sourceURL.pathExtension.lowercased() == "m3u8" || sourceURL.absoluteString.contains(".m3u8") {
            let localPlaylist = await downloadHLSPlaylist(from: sourceURL, into: workDir, maxSeconds: 25)
            if let localPlaylist {
                let remuxed = workDir.appendingPathComponent("remux.mp4")
                let ok = await remuxHLSToMP4(source: localPlaylist, destination: remuxed, maxSeconds: 25)
                tempInput = ok ? remuxed : nil
                shouldDeleteInput = true
            } else {
                tempInput = nil
            }
        } else {
            let downloaded = workDir.appendingPathComponent("download.mp4")
            let ok = await downloadClip(from: sourceURL, to: downloaded)
            tempInput = ok ? downloaded : nil
            shouldDeleteInput = true
        }

        guard let inputURL = tempInput, !Task.isCancelled else { return nil }
        defer {
            if shouldDeleteInput { try? FileManager.default.removeItem(at: inputURL) }
        }

        let stagedVideo = workDir.appendingPathComponent("final.mp4")
        let ready = await ensureCompliantMP4(
            input: inputURL,
            output: stagedVideo,
            trim: trim,
            kind: kind
        )
        guard ready, !Task.isCancelled else { return nil }

        let stagedPreview = workDir.appendingPathComponent("preview.jpg")
        let previewOK = await generatePreviewImage(
            from: stagedVideo,
            to: stagedPreview,
            targetSize: kind.targetSize,
            fallbackImage: fallbackImage
        )
        guard previewOK, !Task.isCancelled else { return nil }

        do {
            try LockScreenCanvasStorage.commit(
                videoSource: stagedVideo,
                previewSource: stagedPreview,
                to: paths,
                keepingPrefix: "lock-\(safeKey)-"
            )
            return PreparedVariant(artworkID: artworkID, videoURL: paths.video, previewURL: paths.preview)
        } catch {
            Log.player.debug("LockScreenCanvas save failed: \(error.localizedDescription)")
            return nil
        }
    }

    // MARK: - Media Processing

    private static func sanitizedKey(_ raw: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        return String(raw.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" })
    }

    private static func downloadClip(from url: URL, to destination: URL) async -> Bool {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.setValue(CanvasHTTP.userAgent, forHTTPHeaderField: "User-Agent")
        do {
            let (temp, response) = try await URLSession.shared.download(for: request)
            defer { try? FileManager.default.removeItem(at: temp) }
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                return false
            }
            if let size = try? temp.resourceValues(forKeys: [.fileSizeKey]).fileSize,
               size < 16 * 1024 || size > 160 * 1024 * 1024 {
                return false
            }
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: temp, to: destination)
            return true
        } catch {
            return false
        }
    }

    private static func downloadHLSPlaylist(from playlistURL: URL, into workDir: URL, maxSeconds: Double) async -> URL? {
        guard let (mediaURL, mediaText) = await fetchMediaPlaylist(from: playlistURL) else { return nil }

        let hlsDir = workDir.appendingPathComponent("hls", isDirectory: true)
        try? FileManager.default.createDirectory(at: hlsDir, withIntermediateDirectories: true)

        var outputLines: [String] = []
        var accumulated: Double = 0
        var segmentIndex = 0
        var pendingDuration: Double = 0
        var stopAfterCurrent = false

        let rawLines = mediaText.components(separatedBy: .newlines)
        for raw in rawLines {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }

            if line.hasPrefix("#EXT-X-MAP:") {
                if let uri = quotedAttribute("URI", in: line),
                   let remote = URL(string: uri, relativeTo: mediaURL)?.absoluteURL {
                    let ext = remote.pathExtension.isEmpty ? "mp4" : remote.pathExtension
                    let localName = "init.\(ext)"
                    let localURL = hlsDir.appendingPathComponent(localName)
                    if await fetchBytes(from: remote, to: localURL) {
                        let rewritten = replaceQuotedAttribute("URI", with: localName, in: line)
                        outputLines.append(rewritten)
                        continue
                    }
                }
                return nil
            }

            if line.hasPrefix("#EXTINF:") {
                let value = line.dropFirst("#EXTINF:".count).split(separator: ",").first
                pendingDuration = value.flatMap { Double($0.trimmingCharacters(in: .whitespaces)) } ?? 2
                outputLines.append(line)
                continue
            }

            if line.hasPrefix("#EXT-X-ENDLIST") {
                continue
            }

            if line.hasPrefix("#") {
                outputLines.append(line)
                continue
            }

            if stopAfterCurrent { continue }
            guard let remote = URL(string: line, relativeTo: mediaURL)?.absoluteURL else { continue }
            let ext = remote.pathExtension.isEmpty ? "m4s" : remote.pathExtension
            let localName = "seg_\(segmentIndex).\(ext)"
            segmentIndex += 1
            let localURL = hlsDir.appendingPathComponent(localName)
            guard await fetchBytes(from: remote, to: localURL) else { return nil }
            outputLines.append(localName)
            accumulated += pendingDuration
            pendingDuration = 0
            if accumulated >= maxSeconds + 1 {
                stopAfterCurrent = true
            }
        }

        guard segmentIndex > 0 else { return nil }
        outputLines.append("#EXT-X-ENDLIST")
        let localPlaylist = hlsDir.appendingPathComponent("local.m3u8")
        do {
            try outputLines.joined(separator: "\n").write(to: localPlaylist, atomically: true, encoding: .utf8)
            return localPlaylist
        } catch {
            return nil
        }
    }

    private static func fetchMediaPlaylist(from url: URL) async -> (URL, String)? {
        guard let text = await fetchText(from: url) else { return nil }
        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard lines.contains(where: { $0.hasPrefix("#EXT-X-STREAM-INF") }) else {
            return (url, text)
        }
        var bestBandwidth = -1
        var bestURI: String?
        var nextBandwidth = 0
        for line in lines {
            if line.hasPrefix("#EXT-X-STREAM-INF:") {
                if let bwRange = line.range(of: #"BANDWIDTH=(\d+)"#, options: .regularExpression) {
                    let digits = line[bwRange].dropFirst("BANDWIDTH=".count)
                    nextBandwidth = Int(digits) ?? 0
                } else {
                    nextBandwidth = 0
                }
            } else if !line.isEmpty, !line.hasPrefix("#") {
                if bestURI == nil || nextBandwidth > bestBandwidth {
                    bestBandwidth = nextBandwidth
                    bestURI = line
                }
            }
        }
        guard let bestURI,
              let resolved = URL(string: bestURI, relativeTo: url)?.absoluteURL,
              let mediaText = await fetchText(from: resolved) else {
            return nil
        }
        return (resolved, mediaText)
    }

    private static func fetchText(from url: URL) async -> String? {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue(CanvasHTTP.userAgent, forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    private static func fetchBytes(from url: URL, to destination: URL) async -> Bool {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue(CanvasHTTP.userAgent, forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              !data.isEmpty else {
            return false
        }
        do {
            try data.write(to: destination, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    private static func quotedAttribute(_ name: String, in line: String) -> String? {
        let pattern = "\(name)=\"([^\"]+)\""
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let range = Range(match.range(at: 1), in: line) else {
            return nil
        }
        return String(line[range])
    }

    private static func replaceQuotedAttribute(_ name: String, with value: String, in line: String) -> String {
        let pattern = "\(name)=\"[^\"]+\""
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return line }
        let range = NSRange(line.startIndex..., in: line)
        return regex.stringByReplacingMatches(in: line, range: range, withTemplate: "\(name)=\"\(value)\"")
    }

    private static func remuxHLSToMP4(source: URL, destination: URL, maxSeconds: Double) async -> Bool {
        let args = [
            "-y",
            "-allowed_extensions", "ALL",
            "-i", source.path,
            "-t", String(Int(maxSeconds)),
            "-c:v", "copy",
            "-an",
            "-movflags", "+faststart",
            destination.path
        ]
        final class SessionBox: @unchecked Sendable {
            private let lock = NSLock()
            private var session: FFmpegSession?
            private var cancelled = false

            func attach(_ session: FFmpegSession?) {
                lock.lock()
                let shouldCancel = cancelled
                self.session = session
                lock.unlock()
                if shouldCancel { session?.cancel() }
            }

            func cancel() {
                lock.lock()
                cancelled = true
                let current = session
                lock.unlock()
                current?.cancel()
            }
        }

        let box = SessionBox()
        let ok = await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                let session = FFmpegKit.execute(withArgumentsAsync: args) { completed in
                    continuation.resume(returning: ReturnCode.isSuccess(completed?.getReturnCode()))
                }
                box.attach(session)
            }
        } onCancel: {
            box.cancel()
        }
        guard ok,
              let size = try? FileManager.default.attributesOfItem(atPath: destination.path)[.size] as? Int,
              size > 16 * 1024 else {
            return false
        }
        return true
    }

    private static func ensureCompliantMP4(
        input: URL,
        output: URL,
        trim: (start: Double, duration: Double)?,
        kind: VariantKind
    ) async -> Bool {
        let asset = AVURLAsset(url: input)
        guard let videoTrack = try? await asset.loadTracks(withMediaType: .video).first else { return false }
        guard let naturalSize = try? await videoTrack.load(.naturalSize),
              let preferredTransform = try? await videoTrack.load(.preferredTransform),
              let assetDuration = try? await asset.load(.duration) else {
            return false
        }

        let totalSeconds = CMTimeGetSeconds(assetDuration)
        guard totalSeconds.isFinite, totalSeconds > 0 else { return false }

        let transformed = CGRect(origin: .zero, size: naturalSize).applying(preferredTransform)
        let orientedW = abs(transformed.width)
        let orientedH = abs(transformed.height)
        guard orientedW > 0, orientedH > 0 else { return false }

        let aspect = orientedW / orientedH
        let audioTracks = (try? await asset.loadTracks(withMediaType: .audio)) ?? []
        let nominalFPS = (try? await videoTrack.load(.nominalFrameRate)) ?? 30

        // Remuxed Apple Motion clips are already muted, <= 25s, and exact 3:4 or 1:1.
        if trim == nil,
           audioTracks.isEmpty,
           totalSeconds <= 30,
           nominalFPS <= 60,
           abs(aspect - kind.targetAspect) < 0.03,
           input.pathExtension.lowercased() == "mp4" {
            do {
                try? FileManager.default.removeItem(at: output)
                try FileManager.default.copyItem(at: input, to: output)
                return true
            } catch {
                return false
            }
        }

        let startSec = min(max(0, trim?.start ?? 0), max(0, totalSeconds - 1))
        let maxLen = trim?.duration ?? 20
        let clipLen = min(maxLen, totalSeconds - startSec)
        guard clipLen >= 0.5 else { return false }

        let composition = AVMutableComposition()
        guard let compTrack = composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else {
            return false
        }

        let range = CMTimeRange(
            start: CMTime(seconds: startSec, preferredTimescale: 600),
            duration: CMTime(seconds: clipLen, preferredTimescale: 600)
        )
        do {
            try compTrack.insertTimeRange(range, of: videoTrack, at: .zero)
        } catch {
            return false
        }

        let renderSize = kind.targetSize
        let scale = max(renderSize.width / orientedW, renderSize.height / orientedH)
        let tx = (renderSize.width - orientedW * scale) / 2
        let ty = (renderSize.height - orientedH * scale) / 2

        let normalize = CGAffineTransform(translationX: -transformed.origin.x, y: -transformed.origin.y)
        let finalTransform = preferredTransform
            .concatenating(normalize)
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: tx, y: ty))

        let layerInstruction = AVMutableVideoCompositionLayerInstruction(assetTrack: compTrack)
        layerInstruction.setTransform(finalTransform, at: .zero)

        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: range.duration)
        instruction.layerInstructions = [layerInstruction]

        let videoComposition = AVMutableVideoComposition()
        videoComposition.renderSize = renderSize
        videoComposition.frameDuration = CMTime(value: 1, timescale: 30)
        videoComposition.instructions = [instruction]

        guard let exporter = AVAssetExportSession(
            asset: composition,
            presetName: AVAssetExportPresetHighestQuality
        ) else {
            return false
        }
        exporter.videoComposition = videoComposition
        exporter.shouldOptimizeForNetworkUse = true
        try? FileManager.default.removeItem(at: output)

        do {
            try await exporter.export(to: output, as: .mp4)
            return FileManager.default.fileExists(atPath: output.path)
        } catch {
            return false
        }
    }

    private static func generatePreviewImage(
        from videoURL: URL,
        to previewURL: URL,
        targetSize: CGSize,
        fallbackImage: UIImage?
    ) async -> Bool {
        let asset = AVURLAsset(url: videoURL)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        generator.maximumSize = targetSize

        let image: UIImage?
        if let (cgImage, _) = try? await generator.image(at: .zero) {
            image = UIImage(cgImage: cgImage)
        } else {
            image = fallbackImage.map { centerCropImage($0, to: targetSize) }
        }
        guard let image, let data = image.jpegData(compressionQuality: 0.88) else { return false }
        do {
            try data.write(to: previewURL, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    private static func centerCropImage(_ source: UIImage, to size: CGSize) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            let scale = max(size.width / source.size.width, size.height / source.size.height)
            let drawW = source.size.width * scale
            let drawH = source.size.height * scale
            let rect = CGRect(
                x: (size.width - drawW) / 2,
                y: (size.height - drawH) / 2,
                width: drawW,
                height: drawH
            )
            source.draw(in: rect)
        }
    }
}

private enum LockScreenCanvasStorage {
    struct Paths: Sendable {
        let video: URL
        let preview: URL
    }

    private static var cacheEnabled: Bool {
        SettingsStore.shared.cacheLimitMB > 0
    }

    private static var directory: URL {
        let url: URL
        if cacheEnabled {
            let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            url = base.appendingPathComponent("CanvasClips", isDirectory: true)
        } else {
            url = FileManager.default.temporaryDirectory
                .appendingPathComponent("LockScreenCanvasCurrent", isDirectory: true)
        }
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        return url
    }

    static func paths(for safeKey: String, kind: String) -> Paths {
        let dir = directory
        return Paths(
            video: dir.appendingPathComponent("lock-\(safeKey)-\(kind).mp4"),
            preview: dir.appendingPathComponent("lock-\(safeKey)-\(kind).jpg")
        )
    }

    static func hasValidPair(_ paths: Paths) -> Bool {
        guard let vSize = try? FileManager.default.attributesOfItem(atPath: paths.video.path)[.size] as? Int,
              let pSize = try? FileManager.default.attributesOfItem(atPath: paths.preview.path)[.size] as? Int else {
            return false
        }
        return vSize > 16 * 1024 && pSize > 1024
    }

    static func touch(_ paths: Paths) {
        let now = Date()
        try? FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: paths.video.path)
        try? FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: paths.preview.path)
    }

    static func commit(videoSource: URL, previewSource: URL, to paths: Paths, keepingPrefix: String) throws {
        if !cacheEnabled {
            if let existing = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
                for item in existing where !item.lastPathComponent.hasPrefix(keepingPrefix) {
                    try? FileManager.default.removeItem(at: item)
                }
            }
        }
        try? FileManager.default.removeItem(at: paths.video)
        try? FileManager.default.removeItem(at: paths.preview)
        try FileManager.default.moveItem(at: videoSource, to: paths.video)
        try FileManager.default.moveItem(at: previewSource, to: paths.preview)
    }
}
