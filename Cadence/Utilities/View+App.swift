//
//  View+App.swift
//  Cadence
//
//  Created by 686udjie on 13/09/2026.
//

import Combine
import SwiftUI

extension View {
    /// Keeps the mini player's inline layout in sync with this scroll container:
    /// collapsing when scrolled down and restoring when back at the top.
    func miniPlayerTracksScroll() -> some View {
        modifier(MiniPlayerInlineOnScrollModifier())
    }

    /// Tapping `tab` again at its root page runs `clearFilter` and scrolls
    /// back to the top. Apply to the root view inside the tab's main ScrollView.
    func scrollsToTopOnTabReselect(_ tab: Int, clearFilter: @escaping () -> Void = {}) -> some View {
        modifier(TabReselectModifier(tab: tab, clearFilter: clearFilter))
    }

    /// Registers standard DetailRoute navigation. Playlist, album and Library
    /// shortcut pages zoom out of their cover when one was marked with `coverZoomSource`.
    func detailRouteDestinations() -> some View {
        self.navigationDestination(for: DetailRoute.self) { route in
            DetailRouteDestinationView(route: route)
                .modifier(CoverZoomDestination(route: route))
        }
    }

    /// Set on a tab's NavigationStack: its covers and the pages it pushes share
    /// this namespace for the zoom transition.
    func coverZoomNamespace(_ namespace: Namespace.ID) -> some View {
        environment(\.coverZoomNamespace, namespace)
    }

    /// Marks this cover as the place `route`'s page zooms out of. Only
    /// playlists, albums and the Library shortcuts zoom; other routes leave the view unchanged.
    func coverZoomSource(_ route: DetailRoute?) -> some View {
        modifier(CoverZoomSource(route: route))
    }

    /// Standard sheet presentation: detents plus a visible drag indicator.
    func appSheetChrome(_ detents: Set<PresentationDetent> = [.medium, .large]) -> some View {
        presentationDetents(detents)
            .presentationDragIndicator(.visible)
    }

    /// Uses Liquid Glass on iOS 26+ and falls back to frosted material on iOS 17-25.
    @ViewBuilder
    func appGlass<S: InsettableShape>(in shape: S, interactive: Bool = false) -> some View {
        if #available(iOS 26, *) {
            glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
        } else {
            background(.ultraThinMaterial, in: shape)
                .overlay {
                    shape.strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75)
                }
        }
    }

    /// Tracks geometry values via `onGeometryChange` on iOS 18+ and `GeometryReader` on iOS 17.
    func trackGeometry<Value: Equatable>(
        for type: Value.Type,
        of transform: @escaping @Sendable (GeometryProxy) -> Value,
        action: @escaping (Value) -> Void
    ) -> some View {
        modifier(GeometryTrackerModifier(transform: transform, action: action))
    }
}

extension EnvironmentValues {
    @Entry var coverZoomNamespace: Namespace.ID?
}

extension DetailRoute {
    /// Pages that open with the native zoom from their cover.
    var zoomsFromCover: Bool {
        switch self {
        case .playlist, .album, .autoPlaylist, .downloads: true
        default: false
        }
    }
}

private struct TabReselectModifier: ViewModifier {
    let tab: Int
    let clearFilter: () -> Void

    func body(content: Content) -> some View {
        ScrollViewReader { proxy in
            content
                .id("tabTop")
                .onReceive(AppRouter.shared.tabReselected.filter { $0 == tab }) { _ in
                    clearFilter()
                    withAnimation(.smooth) { proxy.scrollTo("tabTop", anchor: .top) }
                }
        }
    }
}

private struct CoverZoomSource: ViewModifier {
    let route: DetailRoute?
    @Environment(\.coverZoomNamespace) private var namespace

    func body(content: Content) -> some View {
        if #available(iOS 18, *), let namespace, let route, route.zoomsFromCover {
            content.matchedTransitionSource(id: route, in: namespace)
        } else {
            content
        }
    }
}

private struct CoverZoomDestination: ViewModifier {
    let route: DetailRoute
    @Environment(\.coverZoomNamespace) private var namespace

    func body(content: Content) -> some View {
        if #available(iOS 18, *), let namespace, route.zoomsFromCover {
            content.navigationTransition(.zoom(sourceID: route, in: namespace))
        } else {
            content
        }
    }
}

private struct GeometryTrackerModifier<Value: Equatable>: ViewModifier {
    let transform: @Sendable (GeometryProxy) -> Value
    let action: (Value) -> Void
    @State private var lastDispatched: Value?

    func body(content: Content) -> some View {
        if #available(iOS 18, *) {
            content.onGeometryChange(for: Value.self, of: transform) { _, newValue in
                action(newValue)
            }
        } else {
            content.background {
                GeometryReader { proxy in
                    let value = transform(proxy)
                    Color.clear
                        .onAppear { schedule(value) }
                        .onChange(of: value) { _, newValue in schedule(newValue) }
                }
            }
        }
    }

    private func schedule(_ value: Value) {
        guard lastDispatched != value else { return }
        DispatchQueue.main.async {
            guard lastDispatched != value else { return }
            lastDispatched = value
            action(value)
        }
    }
}
