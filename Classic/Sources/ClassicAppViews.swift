//
//  ClassicAppViews.swift
//  CadenceClassic
//

import Nuke
import SwiftUI

struct ClassicCoverImage: View {
    let url: URL?
    let cornerRadius: CGFloat

    @State private var image: UIImage?

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(Color(white: 0.16))
            .overlay(
                Group {
                    if let image {
                        Image(uiImage: image)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    } else {
                        Image(systemName: "music.note")
                            .font(.system(size: 20, weight: .medium))
                            .foregroundColor(.secondary)
                    }
                }
            )
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .task(id: url?.absoluteString ?? "") {
            image = nil
            guard let url else { return }
            let request = ImageRequest(url: url)
            if let cached = ImagePipeline.shared.cache.cachedImage(for: request, caches: .memory)?.image {
                image = cached
                return
            }
            if let loaded = try? await ImagePipeline.shared.image(for: request) {
                image = loaded
            }
        }
    }
}

struct ClassicSongRow: View {
    let song: ClassicSong
    let queue: [ClassicSong]
    let onPlay: () -> Void
    var onAddToPlaylist: (() -> Void)?

    @ObservedObject private var player = ClassicPlayerEngine.shared
    @ObservedObject private var library = ClassicLibraryStore.shared

    private var isCurrent: Bool {
        player.currentSong?.videoId == song.videoId
    }

    var body: some View {
        Button(action: onPlay) {
            HStack(spacing: 12) {
                ClassicCoverImage(url: song.effectiveThumbnailURL, cornerRadius: 8)
                    .frame(width: 48, height: 48)

                VStack(alignment: .leading, spacing: 3) {
                    Text(song.title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(isCurrent ? .accentColor : .primary)
                        .lineLimit(1)

                    HStack(spacing: 6) {
                        if library.isDownloaded(song.videoId) {
                            Image(systemName: "arrow.down.circle.fill")
                                .font(.caption2)
                                .foregroundColor(.accentColor)
                        }
                        Text(song.artist)
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer()

                if library.activeDownloads.contains(song.videoId) {
                    ProgressView()
                        .scaleEffect(0.8)
                } else if !song.formattedDuration.isEmpty {
                    Text(song.formattedDuration)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }

                Menu {
                    Button {
                        player.enqueueNext(song)
                    } label: {
                        Label("Play Next", systemImage: "text.insert")
                    }
                    Button {
                        player.appendToQueue(song)
                    } label: {
                        Label("Add to Queue", systemImage: "text.append")
                    }
                    Button {
                        library.toggleLike(song)
                    } label: {
                        Label(
                            library.isLiked(song) ? "Remove Like" : "Like Song",
                            systemImage: library.isLiked(song) ? "heart.slash" : "heart"
                        )
                    }
                    if let onAddToPlaylist {
                        Button(action: onAddToPlaylist) {
                            Label("Add to Playlist", systemImage: "text.badge.plus")
                        }
                    }
                    if library.isDownloaded(song.videoId) {
                        Button(role: .destructive) {
                            library.deleteDownload(song.videoId)
                        } label: {
                            Label("Remove Download", systemImage: "trash")
                        }
                    } else {
                        Button {
                            library.download(song)
                        } label: {
                            Label("Download Offline", systemImage: "arrow.down.circle")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .frame(width: 28, height: 28)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct ClassicRootView: View {
    @ObservedObject private var player = ClassicPlayerEngine.shared
    @State private var selectedTab = 0
    @State private var showFullPlayer = false
    @State private var playlistTargetSong: ClassicSong?

    var body: some View {
        ZStack(alignment: .bottom) {
            TabView(selection: $selectedTab) {
                ClassicHomeView(playlistTargetSong: $playlistTargetSong)
                    .tabItem {
                        Label("Home", systemImage: "house.fill")
                    }
                    .tag(0)

                ClassicSearchView(playlistTargetSong: $playlistTargetSong)
                    .tabItem {
                        Label("Search", systemImage: "magnifyingglass")
                    }
                    .tag(1)

                ClassicLibraryView(playlistTargetSong: $playlistTargetSong)
                    .tabItem {
                        Label("Library", systemImage: "music.note.list")
                    }
                    .tag(2)

                ClassicSettingsView()
                    .tabItem {
                        Label("Settings", systemImage: "gearshape.fill")
                    }
                    .tag(3)
            }

            if player.currentSong != nil {
                ClassicMiniPlayerBar {
                    showFullPlayer = true
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 54)
            }
        }
        .sheet(isPresented: $showFullPlayer) {
            ClassicFullPlayerView()
        }
        .sheet(item: $playlistTargetSong) { song in
            ClassicAddToPlaylistSheet(song: song)
        }
    }
}

private struct ClassicMiniPlayerBar: View {
    @ObservedObject private var player = ClassicPlayerEngine.shared
    let onOpen: () -> Void

    var body: some View {
        if let song = player.currentSong {
            Button(action: onOpen) {
                HStack(spacing: 10) {
                    ClassicCoverImage(url: song.effectiveThumbnailURL, cornerRadius: 7)
                        .frame(width: 40, height: 40)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(song.title)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(.primary)
                            .lineLimit(1)
                        Text(song.artist)
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }

                    Spacer()

                    if player.isLoading {
                        ProgressView()
                            .frame(width: 32, height: 32)
                    } else {
                        Button {
                            player.togglePlayPause()
                        } label: {
                            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundColor(.primary)
                                .frame(width: 34, height: 34)
                        }
                        .buttonStyle(.plain)
                    }

                    Button {
                        player.playNext(automatic: false)
                    } label: {
                        Image(systemName: "forward.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(.primary)
                            .frame(width: 32, height: 32)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(.ultraThinMaterial)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.white.opacity(0.12), lineWidth: 0.5)
                )
                .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
            }
            .buttonStyle(.plain)
        }
    }
}

struct ClassicHomeView: View {
    @Binding var playlistTargetSong: ClassicSong?

    @ObservedObject private var account = ClassicAccount.shared
    @ObservedObject private var library = ClassicLibraryStore.shared
    @State private var sections: [ClassicFeedSection] = []
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationView {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 22) {
                    if !library.history.isEmpty {
                        quickMixBar
                    }
                    if isLoading && sections.isEmpty {
                        ProgressView("Loading YouTube Music...")
                            .frame(maxWidth: .infinity)
                            .padding(.top, 80)
                    } else if let errorMessage, sections.isEmpty {
                        VStack(spacing: 12) {
                            Text(errorMessage)
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                                .multilineTextAlignment(.center)
                            Button("Retry") {
                                Task { await loadFeed() }
                            }
                            .buttonStyle(.borderedProminent)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 80)
                    } else {
                        ForEach(sections) { section in
                            sectionView(section)
                        }
                    }
                }
                .padding(.bottom, 82)
            }
            .refreshable {
                await loadFeed()
            }
            .navigationTitle("Listen Now")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        Task { await loadFeed() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
            .task {
                if sections.isEmpty { await loadFeed() }
            }
            .onChange(of: account.isSignedIn) { _ in
                Task { await loadFeed() }
            }
        }
        .navigationViewStyle(.stack)
    }

    private var quickMixBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Jump Back In")
                .font(.title3.bold())
                .padding(.horizontal, 16)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(Array(library.history.prefix(12))) { song in
                        Button {
                            ClassicPlayerEngine.shared.play(song, in: library.history)
                        } label: {
                            HStack(spacing: 10) {
                                ClassicCoverImage(url: song.effectiveThumbnailURL, cornerRadius: 6)
                                    .frame(width: 44, height: 44)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(song.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundColor(.primary)
                                        .lineLimit(1)
                                    Text(song.artist)
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            .padding(.trailing, 10)
                            .frame(width: 196, alignment: .leading)
                            .background(Color(white: 0.14))
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    @ViewBuilder
    private func sectionView(_ section: ClassicFeedSection) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(section.title)
                .font(.title3.bold())
                .padding(.horizontal, 16)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(section.items) { item in
                        feedCard(item, in: section)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    @ViewBuilder
    private func feedCard(_ item: ClassicFeedItem, in section: ClassicFeedSection) -> some View {
        if let song = item.song {
            let sectionSongs = section.items.compactMap(\.song)
            Button {
                ClassicPlayerEngine.shared.play(song, in: sectionSongs.isEmpty ? [song] : sectionSongs)
            } label: {
                cardBody(item)
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button {
                    playlistTargetSong = song
                } label: {
                    Label("Add to Playlist", systemImage: "text.badge.plus")
                }
                Button {
                    ClassicLibraryStore.shared.download(song)
                } label: {
                    Label("Download Offline", systemImage: "arrow.down.circle")
                }
            }
        } else if let browseId = item.browseId {
            NavigationLink {
                ClassicCollectionDetailView(
                    browseId: browseId,
                    title: item.title,
                    subtitle: item.subtitle,
                    thumbnailURL: item.thumbnailURL,
                    playlistTargetSong: $playlistTargetSong
                )
            } label: {
                cardBody(item)
            }
            .buttonStyle(.plain)
        }
    }

    private func cardBody(_ item: ClassicFeedItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ClassicCoverImage(url: item.thumbnailURL.flatMap(URL.init(string:)), cornerRadius: 10)
                .frame(width: 144, height: 144)

            Text(item.title)
                .font(.subheadline.weight(.semibold))
                .foregroundColor(.primary)
                .lineLimit(1)

            if !item.subtitle.isEmpty {
                Text(item.subtitle)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(width: 144, alignment: .leading)
    }

    private func loadFeed() async {
        isLoading = true
        errorMessage = nil
        do {
            let loaded = try await ClassicYouTubeService.shared.fetchHome()
            await MainActor.run {
                sections = loaded
                isLoading = false
            }
        } catch {
            await MainActor.run {
                errorMessage = error.localizedDescription
                isLoading = false
            }
        }
    }
}

struct ClassicSearchView: View {
    @Binding var playlistTargetSong: ClassicSong?

    @State private var query = ""
    @State private var sections: [ClassicFeedSection] = []
    @State private var isSearching = false

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundColor(.secondary)
                    TextField("Songs, artists, albums", text: $query, onCommit: runSearch)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                        .submitLabel(.search)
                    if !query.isEmpty {
                        Button {
                            query = ""
                            sections = []
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundColor(.secondary)
                        }
                    }
                }
                .padding(10)
                .background(Color(white: 0.14))
                .cornerRadius(10)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)

                if isSearching {
                    Spacer()
                    ProgressView("Searching...")
                    Spacer()
                } else if sections.isEmpty {
                    Spacer()
                    Text("Search YouTube Music catalog")
                        .foregroundColor(.secondary)
                    Spacer()
                } else {
                    List {
                        ForEach(sections) { section in
                            Section(header: Text(section.title)) {
                                ForEach(section.items) { item in
                                    if let song = item.song {
                                        let allSongs = section.items.compactMap(\.song)
                                        ClassicSongRow(
                                            song: song,
                                            queue: allSongs,
                                            onPlay: { ClassicPlayerEngine.shared.play(song, in: allSongs) },
                                            onAddToPlaylist: { playlistTargetSong = song }
                                        )
                                    } else if let browseId = item.browseId {
                                        NavigationLink {
                                            ClassicCollectionDetailView(
                                                browseId: browseId,
                                                title: item.title,
                                                subtitle: item.subtitle,
                                                thumbnailURL: item.thumbnailURL,
                                                playlistTargetSong: $playlistTargetSong
                                            )
                                        } label: {
                                            HStack(spacing: 12) {
                                                ClassicCoverImage(url: item.thumbnailURL.flatMap(URL.init(string:)), cornerRadius: 8)
                                                    .frame(width: 48, height: 48)
                                                VStack(alignment: .leading, spacing: 2) {
                                                    Text(item.title)
                                                        .font(.system(size: 15, weight: .semibold))
                                                        .lineLimit(1)
                                                    Text(item.subtitle)
                                                        .font(.subheadline)
                                                        .foregroundColor(.secondary)
                                                        .lineLimit(1)
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                        Color.clear.frame(height: 64).listRowBackground(Color.clear)
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .navigationTitle("Search")
        }
        .navigationViewStyle(.stack)
    }

    private func runSearch() {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isSearching = true
        Task {
            let found = (try? await ClassicYouTubeService.shared.search(query: trimmed)) ?? []
            await MainActor.run {
                sections = found
                isSearching = false
            }
        }
    }
}

struct ClassicLibraryView: View {
    @Binding var playlistTargetSong: ClassicSong?

    @ObservedObject private var library = ClassicLibraryStore.shared
    @ObservedObject private var account = ClassicAccount.shared
    @State private var remoteLikes: [ClassicSong] = []
    @State private var remotePlaylists: [ClassicFeedItem] = []
    @State private var showNewPlaylistSheet = false
    @State private var newPlaylistName = ""

    var body: some View {
        NavigationView {
            List {
                Section(header: Text("Local Library")) {
                    NavigationLink {
                        ClassicSongListView(title: "Downloaded Songs", songs: library.downloadedSongs, playlistTargetSong: $playlistTargetSong)
                    } label: {
                        Label("Downloads (\(library.downloadedSongs.count))", systemImage: "arrow.down.circle.fill")
                    }

                    NavigationLink {
                        ClassicSongListView(title: "Liked Songs", songs: library.likedSongs, playlistTargetSong: $playlistTargetSong)
                    } label: {
                        Label("Liked Songs (\(library.likedSongs.count))", systemImage: "heart.fill")
                    }

                    NavigationLink {
                        ClassicSongListView(title: "Recently Played", songs: library.history, playlistTargetSong: $playlistTargetSong)
                    } label: {
                        Label("Recently Played (\(library.history.count))", systemImage: "clock.fill")
                    }
                }

                Section(header: Text("Local Playlists")) {
                    Button {
                        newPlaylistName = ""
                        showNewPlaylistSheet = true
                    } label: {
                        Label("New Playlist", systemImage: "plus.circle.fill")
                    }

                    ForEach(library.playlists) { playlist in
                        NavigationLink {
                            ClassicLocalPlaylistDetailView(playlistId: playlist.id, playlistTargetSong: $playlistTargetSong)
                        } label: {
                            HStack {
                                Text(playlist.name)
                                Spacer()
                                Text("\(playlist.songs.count)")
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                    .onDelete { offsets in
                        for index in offsets {
                            library.deletePlaylist(library.playlists[index].id)
                        }
                    }
                }

                if account.isSignedIn {
                    Section(header: Text("YouTube Music Account")) {
                        if !remoteLikes.isEmpty {
                            NavigationLink {
                                ClassicSongListView(title: "YT Music Likes", songs: remoteLikes, playlistTargetSong: $playlistTargetSong)
                            } label: {
                                Label("YouTube Likes (\(remoteLikes.count))", systemImage: "hand.thumbsup.fill")
                            }
                        }
                        ForEach(remotePlaylists) { playlist in
                            if let browseId = playlist.browseId {
                                NavigationLink {
                                    ClassicCollectionDetailView(
                                        browseId: browseId,
                                        title: playlist.title,
                                        subtitle: playlist.subtitle,
                                        thumbnailURL: playlist.thumbnailURL,
                                        playlistTargetSong: $playlistTargetSong
                                    )
                                } label: {
                                    Text(playlist.title)
                                }
                            }
                        }
                    }
                }

                Color.clear.frame(height: 64).listRowBackground(Color.clear)
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Library")
            .task {
                await refreshRemote()
            }
            .onChange(of: account.isSignedIn) { _ in
                Task { await refreshRemote() }
            }
            .sheet(isPresented: $showNewPlaylistSheet) {
                NavigationView {
                    Form {
                        TextField("Playlist Name", text: $newPlaylistName)
                    }
                    .navigationTitle("New Playlist")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cancel") { showNewPlaylistSheet = false }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Create") {
                                library.createPlaylist(name: newPlaylistName)
                                showNewPlaylistSheet = false
                            }
                        }
                    }
                }
                .navigationViewStyle(.stack)
            }
        }
        .navigationViewStyle(.stack)
    }

    private func refreshRemote() async {
        guard account.isSignedIn else {
            remoteLikes = []
            remotePlaylists = []
            return
        }
        async let likesTask = ClassicYouTubeService.shared.fetchLikedSongs()
        async let listsTask = ClassicYouTubeService.shared.fetchLibraryPlaylists()
        let likes = (try? await likesTask) ?? []
        let lists = (try? await listsTask) ?? []
        await MainActor.run {
            remoteLikes = likes
            remotePlaylists = lists
        }
    }
}

struct ClassicSongListView: View {
    let title: String
    let songs: [ClassicSong]
    @Binding var playlistTargetSong: ClassicSong?

    var body: some View {
        List {
            if !songs.isEmpty {
                Button {
                    ClassicPlayerEngine.shared.play(songs[0], in: songs)
                } label: {
                    Label("Play All", systemImage: "play.fill")
                        .font(.headline)
                }
            }

            ForEach(songs) { song in
                ClassicSongRow(
                    song: song,
                    queue: songs,
                    onPlay: { ClassicPlayerEngine.shared.play(song, in: songs) },
                    onAddToPlaylist: { playlistTargetSong = song }
                )
            }
            Color.clear.frame(height: 64).listRowBackground(Color.clear)
        }
        .listStyle(.insetGrouped)
        .navigationTitle(title)
    }
}

struct ClassicLocalPlaylistDetailView: View {
    let playlistId: UUID
    @Binding var playlistTargetSong: ClassicSong?
    @ObservedObject private var library = ClassicLibraryStore.shared

    private var playlist: ClassicLocalPlaylist? {
        library.playlists.first(where: { $0.id == playlistId })
    }

    var body: some View {
        let songs = playlist?.songs ?? []
        List {
            if !songs.isEmpty {
                Button {
                    ClassicPlayerEngine.shared.play(songs[0], in: songs)
                } label: {
                    Label("Play All", systemImage: "play.fill")
                        .font(.headline)
                }
            }

            ForEach(songs) { song in
                ClassicSongRow(
                    song: song,
                    queue: songs,
                    onPlay: { ClassicPlayerEngine.shared.play(song, in: songs) },
                    onAddToPlaylist: { playlistTargetSong = song }
                )
            }
            .onDelete { offsets in
                for index in offsets {
                    library.removeSong(videoId: songs[index].videoId, from: playlistId)
                }
            }
            Color.clear.frame(height: 64).listRowBackground(Color.clear)
        }
        .listStyle(.insetGrouped)
        .navigationTitle(playlist?.name ?? "Playlist")
    }
}

struct ClassicCollectionDetailView: View {
    let browseId: String
    let title: String
    let subtitle: String
    let thumbnailURL: String?
    @Binding var playlistTargetSong: ClassicSong?

    @State private var detail: ClassicCollectionDetail?
    @State private var isLoading = true

    var body: some View {
        List {
            VStack(spacing: 10) {
                ClassicCoverImage(url: (detail?.thumbnailURL ?? thumbnailURL).flatMap(URL.init(string:)), cornerRadius: 14)
                    .frame(width: 180, height: 180)
                Text(detail?.title ?? title)
                    .font(.title3.bold())
                    .multilineTextAlignment(.center)
                if !(detail?.subtitle ?? subtitle).isEmpty {
                    Text(detail?.subtitle ?? subtitle)
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                }
                if let songs = detail?.songs, !songs.isEmpty {
                    Button {
                        ClassicPlayerEngine.shared.play(songs[0], in: songs)
                    } label: {
                        Label("Play", systemImage: "play.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .listRowBackground(Color.clear)

            if isLoading {
                ProgressView("Loading tracks...")
                    .frame(maxWidth: .infinity)
            } else if let songs = detail?.songs {
                ForEach(songs) { song in
                    ClassicSongRow(
                        song: song,
                        queue: songs,
                        onPlay: { ClassicPlayerEngine.shared.play(song, in: songs) },
                        onAddToPlaylist: { playlistTargetSong = song }
                    )
                }
            }
            Color.clear.frame(height: 64).listRowBackground(Color.clear)
        }
        .listStyle(.insetGrouped)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            let loaded = try? await ClassicYouTubeService.shared.fetchCollection(browseId: browseId)
            await MainActor.run {
                detail = loaded
                isLoading = false
            }
        }
    }
}
