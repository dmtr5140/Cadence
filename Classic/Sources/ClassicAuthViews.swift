//
//  ClassicAuthViews.swift
//  CadenceClassic
//

import SwiftUI
import SwiftyTube
import WebKit

struct ClassicYouTubeLoginSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var statusText = "Sign in to YouTube Music"
    @State private var isCapturing = false

    var body: some View {
        NavigationView {
            ClassicYouTubeWebView { cookies, sapisid in
                guard !isCapturing else { return }
                isCapturing = true
                statusText = "Saving session..."
                Task {
                    await ClassicAccount.shared.applySession(cookies: cookies, sapisid: sapisid)
                    await MainActor.run {
                        dismiss()
                    }
                }
            }
            .navigationTitle(statusText)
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

private struct ClassicYouTubeWebView: UIViewRepresentable {
    let onSession: ([String: String], String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onSession: onSession)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.customUserAgent = LoginWebviewHarvest.userAgent
        webView.navigationDelegate = context.coordinator
        context.coordinator.startPolling(webView: webView)
        if let url = URL(string: "https://accounts.google.com/ServiceLogin?continue=https%3A%2F%2Fmusic.youtube.com%2F") {
            webView.load(URLRequest(url: url))
        }
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        coordinator.stopPolling()
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        let onSession: ([String: String], String) -> Void
        private var task: Task<Void, Never>?
        private var done = false

        init(onSession: @escaping ([String: String], String) -> Void) {
            self.onSession = onSession
        }

        func startPolling(webView: WKWebView) {
            task?.cancel()
            task = Task { @MainActor in
                if let result = await LoginWebviewHarvest.collectSession(
                    from: webView,
                    maxAttempts: 90,
                    shouldContinue: { [weak self] in !(self?.done ?? true) }
                ) {
                    self.done = true
                    self.onSession(result.cookies, result.sapisid)
                }
            }
        }

        func stopPolling() {
            done = true
            task?.cancel()
            task = nil
        }
    }
}

struct ClassicSpotifyLoginSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var captured = false

    var body: some View {
        NavigationView {
            ClassicSpotifyWebView { cookieValue in
                guard !captured else { return }
                captured = true
                if ClassicSettings.shared.setSpotifyCookie(cookieValue) {
                    dismiss()
                }
            }
            .navigationTitle("Spotify Sign In")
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

private struct ClassicSpotifyWebView: UIViewRepresentable {
    let onCookie: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onCookie: onCookie)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        config.websiteDataStore.httpCookieStore.add(context.coordinator)
        if let url = URL(string: "https://accounts.spotify.com/en/login?continue=https%3A%2F%2Fopen.spotify.com%2F") {
            webView.load(URLRequest(url: url))
        }
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        uiView.configuration.websiteDataStore.httpCookieStore.remove(coordinator)
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKHTTPCookieStoreObserver {
        let onCookie: (String) -> Void
        private var finished = false

        init(onCookie: @escaping (String) -> Void) {
            self.onCookie = onCookie
        }

        func cookiesDidChange(in cookieStore: WKHTTPCookieStore) {
            checkCookies(in: cookieStore)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            checkCookies(in: webView.configuration.websiteDataStore.httpCookieStore)
        }

        private func checkCookies(in store: WKHTTPCookieStore) {
            guard !finished else { return }
            store.getAllCookies { [weak self] cookies in
                guard let self, !self.finished else { return }
                for cookie in cookies where cookie.domain.contains("spotify.com") && cookie.name == "sp_dc" {
                    let val = cookie.value.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !val.isEmpty {
                        self.finished = true
                        DispatchQueue.main.async {
                            self.onCookie(val)
                        }
                        break
                    }
                }
            }
        }
    }
}
