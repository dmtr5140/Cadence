//
//  SearchView.swift
//  Cadence
//
//  Created by 686udjie on 03/07/2026.
//

import SwiftUI

/// The Search tab's root page: the system search field (in the tab bar,
/// because ContentView gives this tab the search role), then recent
/// searches or results underneath.
struct SearchView: View {
    @State private var searchModel = SearchViewModel()
    @Bindable private var router = AppRouter.shared
    @Bindable private var settings = SettingsStore.shared

    /// The native search field's presentation: true while search is active,
    /// even with the keyboard down. The system sets it back on Cancel.
    @State private var isSearching = false
    /// Keyboard focus of the native field, so a tap on the results can lower
    /// the keyboard without leaving search.
    @FocusState private var fieldFocused: Bool
    /// Shared by this tab's covers and the pages they open, for the zoom transition.
    @Namespace private var coverZoom

    /// Keep rich catalogue search for a YouTube Music base. With a native
    /// service first, show that service's results before secondary services.
    private var registry = SourceRegistry.shared

    var body: some View {
        if registry.primary == .youtube {
            youTubeSearch
        } else {
            ServiceSearchPane()
        }
    }

    private var youTubeSearch: some View {
        NavigationStack(path: $router.searchPath) {
            VStack(spacing: 0) {
                TabHeaderView(
                    title: "Search",
                    path: $router.searchPath,
                    incognito: $settings.isIncognito
                )

                if #available(iOS 26.1, *) {
                    SearchResultsView(viewModel: searchModel, fieldFocused: $fieldFocused)
                } else {
                    legacySearchField
                    SearchResultsView(viewModel: searchModel, fieldFocused: $fieldFocused)
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
            .toolbar(.hidden, for: .navigationBar)
            .detailRouteDestinations()
            .onChange(of: router.focusSearchField) { _, requested in
                if requested { consumeFocusRequest() }
            }
            .onChange(of: router.pendingSearchQuery) { _, query in
                if query != nil { consumeSearchRequest() }
            }
            .onAppear {
                consumeFocusRequest()
                consumeSearchRequest()
            }
        }
        .modifier(LegacySearchableModifier(
            text: $searchModel.fieldText,
            isPresented: $isSearching,
            fieldFocused: $fieldFocused,
            onSubmit: { searchModel.submit() },
            onCancel: { searchModel.cancel() }
        ))
        .coverZoomNamespace(coverZoom)
    }

    private var legacySearchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            TextField(SearchViewModel.placeholder, text: $searchModel.fieldText)
                .focused($fieldFocused)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .onSubmit {
                    isSearching = true
                    searchModel.submit()
                }
            if !searchModel.fieldText.isEmpty || fieldFocused {
                Button {
                    searchModel.cancel()
                    fieldFocused = false
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Color(.secondarySystemFill), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.horizontal, DesignTokens.screenHPadding)
        .padding(.bottom, 8)
    }

    /// The full player's cover takes about 0.4 s to close.
    private static let activationDelay: Duration = .milliseconds(450)

    /// Home Screen "Search" quick action: open the field with the keyboard up.
    private func consumeFocusRequest() {
        guard router.focusSearchField else { return }
        router.focusSearchField = false
        Task {
            // The tab switch, and the full player closing over it, must land
            // before search can activate and raise the keyboard.
            try? await Task.sleep(for: Self.activationDelay)
            // Presenting search focuses the field; if search is already
            // presented with the keyboard down, only the focus change raises it.
            isSearching = true
            fieldFocused = true
        }
    }

    /// Siri's search: show the results with the keyboard down.
    private func consumeSearchRequest() {
        guard let query = router.pendingSearchQuery else { return }
        router.pendingSearchQuery = nil
        Task {
            // The tab switch, and the full player closing over it, must land
            // before search can activate and raise the keyboard.
            try? await Task.sleep(for: Self.activationDelay)
            isSearching = true
            searchModel.submit(query)
        }
    }
}

private struct LegacySearchableModifier: ViewModifier {
    @Binding var text: String
    @Binding var isPresented: Bool
    var fieldFocused: FocusState<Bool>.Binding
    let onSubmit: () -> Void
    let onCancel: () -> Void

    func body(content: Content) -> some View {
        if #available(iOS 26.1, *) {
            content
                .searchable(text: $text, isPresented: $isPresented, prompt: SearchViewModel.placeholder)
                .modifier(SearchFocusedModifier(isFocused: fieldFocused))
                .autocorrectionDisabled()
                .onSubmit(of: .search, onSubmit)
                .onChange(of: isPresented) { _, searching in
                    if !searching { onCancel() }
                }
        } else {
            content
        }
    }
}

private struct SearchFocusedModifier: ViewModifier {
    var isFocused: FocusState<Bool>.Binding

    func body(content: Content) -> some View {
        if #available(iOS 18, *) {
            content.searchFocused(isFocused)
        } else {
            content
        }
    }
}
