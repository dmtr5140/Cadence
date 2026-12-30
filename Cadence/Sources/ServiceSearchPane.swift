//
// ServiceSearchPane.swift
//  Cadence
//
// The Search tab with YouTube Music switched off. There is no built-in
// catalogue to ask, so the tab searches the services themselves: the base one
// first under its own heading, the rest below it.
//

import SwiftUI

struct ServiceSearchPane: View {
    private let registry = SourceRegistry.shared
    private let router = AppRouter.shared

    @State private var query = ""
    @State private var sections: [SourceRegistry.SourceSection] = []
    @State private var failures: [SourceID: String] = [:]
    @State private var isSearching = false
    @State private var searchTask: Task<Void, Never>?
    @FocusState private var fieldFocused: Bool

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                field
                    .padding(.horizontal, DesignTokens.screenHPadding)
                    .padding(.top, 8)
                    .padding(.bottom, 6)

                ScrollView {
                    LazyVStack(spacing: 0) {
                        if isSearching && sections.isEmpty {
                            ProgressView().padding(.top, 40)
                        }

                        ForEach(sections) { section in
                            sectionHeader(section)
                            ForEach(section.tracks) { track in
                                Button {
                                    fieldFocused = false
                                    Task { await SourcePlayback.play(section.tracks, at: section.tracks.firstIndex(of: track) ?? 0) }
                                } label: {
                                    ServiceTrackRow(track: track)
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        if !failures.isEmpty {
                            failuresBlock
                        }

                        if sections.isEmpty && !isSearching && query.trimmingCharacters(in: .whitespacesAndNewlines).count >= 2, failures.isEmpty {
                            Text("Nothing found")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity)
                                .padding(.top, 40)
                        }

                        if sections.isEmpty && !isSearching && query.isEmpty {
                            emptyState
                        }
                    }
                    .padding(.bottom, 24)
                }
                .scrollDismissesKeyboard(.immediately)
            }
            .frame(maxHeight: .infinity, alignment: .top)
            .navigationTitle("Search")
            .navigationBarTitleDisplayMode(.large)
            .toolbar(.hidden, for: .navigationBar)
            .background(Color.clear)
        }
        .onChange(of: query) { _, value in schedule(value) }
        .onChange(of: registry.searchSourceIDs) { _, _ in schedule(query) }
        .onChange(of: router.pendingSearchQuery) { consumeRequests() }
        .onChange(of: router.focusSearchField) { consumeRequests() }
        .onAppear { consumeRequests() }
        .onDisappear { searchTask?.cancel() }
    }

    private func consumeRequests() {
        if let pending = router.pendingSearchQuery {
            router.pendingSearchQuery = nil
            if query == pending { schedule(pending) } else { query = pending }
        }
        if router.focusSearchField {
            router.focusSearchField = false
            fieldFocused = true
        }
    }

    // MARK: - Pieces

    private var field: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            TextField("Track, artist, album", text: $query)
                .focused($fieldFocused)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(.white.opacity(0.08))
        )
    }

    private func sectionHeader(_ section: SourceRegistry.SourceSection) -> some View {
        HStack(spacing: 6) {
            Text(section.id.title)
                .font(.title3.weight(.bold))
            if section.isBase {
                Text("Base")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(.white.opacity(0.08)))
            }
            Spacer()
        }
        .padding(.horizontal, DesignTokens.screenHPadding)
        .padding(.top, 18)
        .padding(.bottom, 6)
    }

    private var failuresBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("No response")
                .font(.subheadline.weight(.semibold))
            ForEach(Array(failures.keys), id: \.rawValue) { id in
                VStack(alignment: .leading, spacing: 2) {
                    Text(id.title).font(.caption.weight(.semibold))
                    Text(failures[id] ?? "").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, DesignTokens.screenHPadding)
        .padding(.top, 18)
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "dot.radiowaves.left.and.right")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(.secondary)
            Text("Search across sources")
                .font(.headline)
            Text("Search results are grouped by service, with the primary service first.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 32)
        .padding(.top, 60)
    }

    // MARK: - Search

    private func schedule(_ value: String) {
        searchTask?.cancel()
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else {
            sections = []
            failures = [:]
            isSearching = false
            return
        }
        sections = []
        failures = [:]
        isSearching = true
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            let result = await registry.searchGrouped(trimmed) { partial, errors in
                sections = partial
                failures = errors
            }
            guard !Task.isCancelled else { return }
            sections = result.sections
            failures = result.failures
            isSearching = false
        }
    }
}

private struct ServiceTrackRow: View {
    let track: SourceTrack

    var body: some View {
        HStack(spacing: DesignTokens.rowSpacing) {
            AsyncImage(url: track.artwork.flatMap(URL.init(string:))) { image in
                image.resizable().aspectRatio(contentMode: .fill)
            } placeholder: {
                Color.secondary.opacity(0.15)
            }
            .frame(width: DesignTokens.thumbSmall, height: DesignTokens.thumbSmall)
            .clipShape(RoundedRectangle(cornerRadius: DesignTokens.thumbRadius, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(track.title)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                SongSourceBadges(track: track)
                Text(track.artist)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            if track.duration > 0 {
                Text(Self.time(track.duration))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, DesignTokens.screenHPadding)
        .padding(.vertical, DesignTokens.rowVPadding)
        .contentShape(Rectangle())
    }

    static func time(_ seconds: Int) -> String {
        String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}
