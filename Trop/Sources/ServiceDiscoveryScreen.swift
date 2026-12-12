import SwiftUI

/// An alternate catalogue, not a YouTube feed with renamed labels. Discovery
/// uses genre searches on the selected service; the library stays intact.
struct ServiceDiscoveryScreen: View {
    enum Surface { case home, explore }

    let source: SourceID
    let surface: Surface

    @Bindable private var router = AppRouter.shared
    @Environment(SettingsStore.self) private var settings
    private let account = AccountState.shared
    @State private var genre = Genre.pop
    @State private var tracks: [SourceTrack] = []
    @State private var loading = true
    @State private var error: String?
    @State private var revision = 0

    private enum Genre: String, CaseIterable, Identifiable {
        case pop, hipHop = "hip hop", indie, electronic, rock
        var id: String { rawValue }
        var title: LocalizedStringKey {
            switch self {
            case .pop: "Pop"
            case .hipHop: "Hip-Hop"
            case .indie: "Indie"
            case .electronic: "Electronic"
            case .rock: "Rock"
            }
        }
    }

    var body: some View {
        NavigationStack(path: surface == .home ? $router.homePath : $router.explorePath) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    genreBar
                    if loading {
                        ProgressView().frame(maxWidth: .infinity).padding(.top, 36)
                    } else if let error {
                        ContentUnavailableView {
                            Label("Couldn’t load tracks", systemImage: "exclamationmark.circle")
                        } description: {
                            Text(error)
                        } actions: {
                            Button("Try Again") { revision += 1 }
                        }
                    } else if visibleTracks.isEmpty {
                        ContentUnavailableView("Nothing found", systemImage: "music.note")
                    } else {
                        shelf(visibleTracks)
                    }
                }
                .padding(.top, 12)
                .padding(.bottom, 24)
            }
            .refreshable { await load(source, genre: genre) }
            .background { if surface == .home { HomeBackground() } }
            .tabHeader {
                if surface == .home {
                    TabHeaderView(title: HomeGreeting.text(name: account.isLoggedIn ? account.accountName : nil), path: $router.homePath)
                } else {
                    TabHeaderView(title: "Explore", path: $router.explorePath)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .detailRouteDestinations()
            .task(id: LoadID(source: source, genre: genre, revision: revision)) { await load(source, genre: genre) }
        }
    }

    private struct LoadID: Equatable {
        let source: SourceID
        let genre: Genre
        let revision: Int
    }

    private var visibleTracks: [SourceTrack] {
        settings.hideExplicit ? tracks.filter { !$0.isExplicit } : tracks
    }

    private var genreBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Genre.allCases) { item in
                    Button { genre = item } label: {
                        Text(item.title)
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 15)
                            .padding(.vertical, 8)
                            .background(genre == item ? Color.accentColor.opacity(0.25) : Color.primary.opacity(0.08), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(genre == item ? .isSelected : [])
                }
            }
            .padding(.horizontal, DesignTokens.screenHPadding)
        }
    }

    private func shelf(_ rows: [SourceTrack]) -> some View {
        HorizontalSection(title: source.title) {
            LazyHStack(alignment: .top, spacing: DesignTokens.cardSpacing) {
                ForEach(rows) { track in
                    Button {
                        guard let index = rows.firstIndex(of: track) else { return }
                        Task { await SourcePlayback.play(rows, at: index) }
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            AsyncImageView(url: track.artwork)
                                .aspectRatio(1, contentMode: .fill)
                                .frame(width: DesignTokens.artLarge, height: DesignTokens.artLarge)
                                .clipShape(.rect(cornerRadius: 10))
                            Text(track.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                            SongSourceBadges(track: track)
                            Text(track.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        .frame(width: DesignTokens.artLarge, alignment: .leading)
                    }
                    .buttonStyle(ZoomPressStyle())
                }
            }
        }
    }

    @MainActor private func load(_ requested: SourceID, genre requestedGenre: Genre) async {
        guard !Task.isCancelled, let provider = SourceRegistry.shared.provider(requested) else { return }
        loading = true
        error = nil
        do {
            let answer = try await provider.search(requestedGenre.rawValue, limit: 30)
            guard !Task.isCancelled, genre == requestedGenre, source == requested else { return }
            var seen = Set<String>()
            tracks = answer.filter { seen.insert($0.id).inserted }
            SourceAvailability.shared.record(tracks)
        } catch {
            guard !Task.isCancelled, genre == requestedGenre, source == requested else { return }
            tracks = []
            self.error = error.localizedDescription
        }
        loading = false
    }
}
